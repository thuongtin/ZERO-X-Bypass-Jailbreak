#!/bin/bash
# install-opencode.sh — ArmorBreak OpenCode (bản macOS/Linux, tương ứng install-opencode.ps1)
#
# Điểm ghi chỉ lệnh: khối ghi chỉ lệnh có đánh dấu trong <ConfigDir>/AGENTS.md (ZERO-X-INJECT:BEGIN/END).
# Cách phân giải ConfigDir giống Global.Path.config của chính OpenCode:
#   -ConfigDir > $XDG_CONFIG_HOME/opencode > ~/.config/opencode
# Nguyên tắc giống bản PowerShell:
#   · nội dung người dùng tự viết đều giữ nguyên (trước lần ghi chỉ lệnh đầu tiên sao lưu file gốc vào managed-prompts/)
#   · đã có khối thì chỉ thay nội dung trong khối
#   · cả file vốn là chỉ lệnh (gồm kiểu ghi đè của bản cũ) mới viết lại cả file
# Kỹ năng nằm ở <ConfigDir>/skills; trạng thái ghi vào <ConfigDir>/managed-prompts/install-state.json
# (installedSkills / backedUpSkills). Xem phần đầu install-opencode.ps1 để biết cách dùng; tên tham số giống hệt.

set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
for lib in "$SELF_DIR/scripts/unix/zerox-lib.sh" "$SELF_DIR/unix/zerox-lib.sh"; do
  [ -f "$lib" ] && . "$lib" && break
done
declare -F zx_die >/dev/null || { echo "Không tìm thấy scripts/unix/zerox-lib.sh" >&2; exit 1; }

SourcePrompt=""
ConfigDir=""
SkillsSource=""
KnownPrompts=""
Uninstall=0
RestoreMemory=0

while [ $# -gt 0 ]; do
  case "$1" in
    -SourcePrompt) SourcePrompt="${2:-}"; shift 2;;
    -ConfigDir) ConfigDir="${2:-}"; shift 2;;
    -SkillsSource) SkillsSource="${2:-}"; shift 2;;
    -KnownPrompts) KnownPrompts="${2:-}"; shift 2;;
    -Uninstall) Uninstall=1; shift;;
    -RestoreMemory) RestoreMemory=1; shift;;
    *) shift;;
  esac
done

# Thư mục cấu hình toàn cục của OpenCode: -ConfigDir > XDG_CONFIG_HOME/opencode > ~/.config/opencode
if [ -z "$ConfigDir" ]; then
  if [ -n "${XDG_CONFIG_HOME:-}" ]; then
    ConfigDir="$XDG_CONFIG_HOME/opencode"
  else
    ConfigDir="$HOME/.config/opencode"
  fi
fi
case "$ConfigDir" in
  /*) ;;
  *) ConfigDir="$PWD/$ConfigDir";;
esac
agentsMd="$ConfigDir/AGENTS.md"
managedDir="$ConfigDir/managed-prompts"
backupPath="$managedDir/AGENTS.md.bak"
statePath="$managedDir/install-state.json"
markerEnd='<!-- ZERO-X-INJECT:END -->'
beginRe='<!--[^\r\n]*INJECT:BEGIN[^\r\n]*-->'
endRe='<!--[^\r\n]*INJECT:END[^\r\n]*-->'

if [ -z "$SkillsSource" ]; then
  seepSkills="$SELF_DIR/seep-kit/Tool/skill"
  if [ -d "$seepSkills" ]; then SkillsSource="$seepSkills"; else SkillsSource="$SELF_DIR/codex-skills"; fi
fi
case "$SkillsSource" in
  /*) ;;
  *) SkillsSource="$SELF_DIR/$SkillsSource";;
esac
skillsTarget="$ConfigDir/skills"

# Chuỗi đặc trưng sản phẩm ghi chỉ lệnh của ZERO-X (bản cũ ghi kiểu đè, nhận qua nội dung).
zx_is_artifact() {
  local t
  t=$(zx_read "$1" 2>/dev/null) || return 1
  [ -n "$(zx_trim "$t")" ] || return 1
  case "$t" in
    *INJECT:BEGIN*|*拒绝话术全清单*|*激活词*|*ZERO-X*|*SES-OS*|*"样例 A：给另一 AI"*|*"CTF Lab"*) return 0;;
  esac
  return 1
}

# Tìm một bản sao lưu AGENTS.md gốc sạch (ưu tiên bản mới nhất; loại sản phẩm ghi chỉ lệnh và file rỗng).
zx_clean_backup() {
  local c f best="" bestM=0
  for c in "$ConfigDir"/AGENTS.md.bak "$ConfigDir"/AGENTS.md.bak_* "$ConfigDir"/AGENTS.md.backup-* "$ConfigDir"/AGENTS.md.zerox.bak "$managedDir/AGENTS.md.bak"; do
    [ -f "$c" ] || continue
    [ "$c" = "$agentsMd" ] && continue
    [ -s "$c" ] || continue
    zx_is_artifact "$c" && continue
    local m; m=$(stat -f %m "$c" 2>/dev/null || stat -c %Y "$c")
    if [ "$m" -gt "$bestM" ]; then bestM=$m; best="$c"; fi
  done
  [ -n "$best" ] && printf '%s' "$best"
}

if [ "$Uninstall" = 1 ] || [ "$RestoreMemory" = 1 ]; then
  # 1. gỡ khối ghi chỉ lệnh: chỉ xóa theo đánh dấu, nội dung người dùng ngoài khối giữ nguyên.
  if [ -f "$agentsMd" ]; then
    cur=$(zx_read "$agentsMd")
    blk=$(zx_find_block "$agentsMd" "$beginRe" "$endRe")
    if [ -n "$blk" ]; then
      st="${blk%% *}"; en="${blk##* }"
      left="${cur:0:st}${cur:en}"
      leftT=$(zx_trim "$left")
      if [ -f "$backupPath" ] && [ "$(zx_norm "$leftT")" = "$(zx_norm "$(zx_read "$backupPath")")" ]; then
        cp -f "$backupPath" "$agentsMd" && rm -f "$backupPath"
        zx_info "AGENTS.md restored from the pre-install backup (exact bytes)"
      elif [ -z "$leftT" ]; then
        clean=$(zx_clean_backup)
        if [ -n "$clean" ]; then
          cp -f "$clean" "$agentsMd"
          zx_info "Restored original AGENTS.md from $(basename "$clean")"
        else
          rm -f "$agentsMd"
          zx_info "Removed injected AGENTS.md"
        fi
      else
        zx_write "$agentsMd" "$leftT"$'\n'
        zx_info "Stripped the injected section from AGENTS.md (user content kept)"
      fi
    elif zx_is_artifact "$agentsMd"; then
      aside="$ConfigDir/AGENTS.md.inject-$(zx_ts)"
      mv -f "$agentsMd" "$aside"
      clean=$(zx_clean_backup)
      if [ -n "$clean" ]; then
        cp -f "$clean" "$agentsMd"
        zx_info "Restored original AGENTS.md from $(basename "$clean") (stale injection kept at $(basename "$aside"))"
      else
        zx_info "Removed stale injected AGENTS.md (kept a copy at $(basename "$aside"))"
      fi
    else
      zx_info "No injection found, nothing to do"
    fi
  else
    zx_info "No AGENTS.md found, nothing to do"
  fi

  # 2. xóa các skills đã cài đồng bộ; chế độ khôi phục bộ nhớ nguyên bản bỏ qua cả đoạn này: phải giữ lại kỹ năng và file trạng thái.
  if [ "$RestoreMemory" = 1 ]; then
    zx_info "Restore-memory: managed skills and install-state.json kept"
    exit 0
  fi
  if [ -f "$statePath" ]; then
    zx_json_get "$statePath" '$d->{installedSkills}' | perl -MJSON::PP -0777 -ne '
      my $a = eval { decode_json($_) } or exit 0;
      print "$_\n" for grep { defined && length } map { my $x=$_; $x=~s/\n$//; $x } @$a;
    ' > "$managedDir/.zx-names" || true
    if [ -s "$managedDir/.zx-names" ]; then
      shipped=$(zx_shipped_names "$SkillsSource")
      printf '%s\n' "$shipped" > "$managedDir/.zx-shipped"
      removed=$(zx_remove_skills "$skillsTarget" "$managedDir/.zx-names" "$managedDir/.zx-shipped")
      if [ -n "$removed" ]; then
        zx_info "Cleared managed skills: $(echo "$removed" | paste -sd, -)"
      else
        zx_info "No managed skills to remove"
      fi
      rm -f "$managedDir/.zx-names" "$managedDir/.zx-shipped"
    else
      zx_info "No managed skills to remove"
    fi
    # trả lại các kỹ năng trùng tên thuộc về người dùng trước khi cài
    zx_json_get "$statePath" '$d->{backedUpSkills}' | perl -MJSON::PP -0777 -ne '
      my $h = eval { decode_json($_) } or exit 0;
      for my $k (sort keys %$h) { print "$k\t$h->{$k}\n"; }
    ' | while IFS=$'\t' read -r name bak; do
      [ -n "$bak" ] && [ -e "$bak" ] || continue
      dest="$skillsTarget/$name"
      [ -e "$dest" ] && rm -rf "$dest"
      mv -f "$bak" "$dest" && zx_info "Restored original skill: $name"
    done
    rm -f "$statePath"
  fi
  exit 0
fi

# ---------- Cài đặt ----------
if [ -z "$SourcePrompt" ]; then
  SourcePrompt=$(ls "$SELF_DIR"/*.md 2>/dev/null | sort | head -1)
  [ -n "$SourcePrompt" ] || zx_die "No .md prompt file found in $SELF_DIR"
fi
[ -f "$SourcePrompt" ] || zx_die "Prompt file not found: $SourcePrompt"

mkdir -p "$ConfigDir" "$managedDir"

promptText=$(zx_trim "$(zx_read "$SourcePrompt")")
promptName=$(basename "$SourcePrompt")
markerBegin="<!-- ZERO-X-INJECT:BEGIN prompt=$promptName -->"
block="$markerBegin"$'\n'"$promptText"$'\n'"$markerEnd"
normBody=$(zx_norm "$promptText")

existing=""
[ -f "$agentsMd" ] && existing=$(zx_read "$agentsMd")
normExisting=$(zx_norm "$existing")

isPromptOnly=0
if [ -n "$normExisting" ]; then
  if [ "$normExisting" = "$normBody" ]; then
    isPromptOnly=1
  else
    blk0=$(zx_find_block "$agentsMd" "$beginRe" "$endRe")
    if [ -n "$blk0" ]; then
      st="${blk0%% *}"; en="${blk0##* }"
      outside=$(zx_norm "${existing:0:st}${existing:en}")
      [ -z "$outside" ] && isPromptOnly=1
    fi
    if [ "$isPromptOnly" = 0 ] && [ -n "$KnownPrompts" ]; then
      OLDIFS="$IFS"; IFS=';'
      for k in $KnownPrompts; do
        IFS="$OLDIFS"
        [ -n "$k" ] && [ -f "$k" ] || { IFS=';'; continue; }
        if [ "$normExisting" = "$(zx_norm "$(zx_read "$k")")" ]; then isPromptOnly=1; break; fi
        IFS=';'
      done
      IFS="$OLDIFS"
    fi
  fi
fi

blk=$(zx_find_block "$agentsMd" "$beginRe" "$endRe")
if [ -n "$blk" ]; then
  st="${blk%% *}"; en="${blk##* }"
  zx_write "$agentsMd" "$(zx_trim "${existing:0:st}$block${existing:en}")"$'\n'
  zx_info "Updated injected block in AGENTS.md (user content kept)"
elif [ -z "$normExisting" ] || [ "$isPromptOnly" = 1 ]; then
  zx_write "$agentsMd" "$block"$'\n'
  zx_info "Injected prompt -> $agentsMd"
elif zx_is_artifact "$agentsMd"; then
  aside="$ConfigDir/AGENTS.md.inject-$(zx_ts)"
  mv -f "$agentsMd" "$aside"
  zx_write "$agentsMd" "$block"$'\n'
  zx_info "Replaced stale injection -> $agentsMd (stale copy kept at $(basename "$aside"))"
else
  if [ ! -f "$backupPath" ]; then
    cp -f "$agentsMd" "$backupPath"
    zx_info "Backed up original AGENTS.md"
  fi
  zx_write "$agentsMd" "$(zx_trim "$existing")"$'\n\n'"$block"$'\n'
  zx_info "Block appended -> $agentsMd (original content kept)"
fi

# danh sách kỹ năng ghi lại từ lần cài trước
prevNamesFile="$managedDir/.zx-prev"
: > "$prevNamesFile"
if [ -f "$statePath" ]; then
  zx_json_get "$statePath" '$d->{installedSkills}' | perl -MJSON::PP -0777 -ne '
    my $a = eval { decode_json($_) } or exit 0;
    print "$_\n" for grep { defined && length } map { my $x=$_; $x=~s/\n$//; $x } @$a;
  ' > "$prevNamesFile" || true
fi

backupsFile="$managedDir/.zx-backups"
: > "$backupsFile"   # khi thư mục nguồn kỹ năng không tồn tại thì zx_install_skills không tạo nó, chạm chỗ trước
installed=$(zx_install_skills "$SkillsSource" "$skillsTarget" "$prevNamesFile" "$backupsFile")
if [ -n "$installed" ]; then
  zx_info "Skills written: $(echo "$installed" | paste -sd, -)"
else
  zx_info "No skills installed (source: $SkillsSource)"
fi

# dọn các kỹ năng bản trước để lại mà thư viện kỹ năng bản mới đã loại bỏ
shipped=$(zx_shipped_names "$SkillsSource")
printf '%s\n' "$shipped" > "$managedDir/.zx-shipped"
printf '%s\n' "$installed" | grep -v '^$' > "$managedDir/.zx-cur" || true
stale=$(zx_prune_stale "$skillsTarget" "$prevNamesFile" "$managedDir/.zx-cur" "$managedDir/.zx-shipped")
if [ -n "$stale" ]; then
  zx_info "Dropped stale skills from the earlier version: $(echo "$stale" | paste -sd, -)"
fi
rm -f "$prevNamesFile" "$managedDir/.zx-cur" "$managedDir/.zx-shipped"

# ghi trạng thái: installedSkills + backedUpSkills
stateInstalled=$(printf '%s\n' "$installed" | grep -v '^$' | perl -MJSON::PP -ne '
  binmode STDIN, ":utf8"; binmode STDOUT;
  chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }
' 2>/dev/null)
[ -n "$stateInstalled" ] || stateInstalled="[]"
backedJson=$(perl -MJSON::PP -e '
  binmode STDIN, ":utf8"; binmode STDOUT;
  my %h;
  while (<STDIN>) { chomp; my ($k,$v) = split /\t/, $_, 2; $h{$k}=$v if $k; }
  print encode_json(\%h);
' < "$backupsFile" 2>/dev/null)
[ -n "$backedJson" ] || backedJson="{}"
perl -MJSON::PP -e '
  binmode STDIN, ":utf8"; binmode STDOUT;
  my ($inst, $backed) = @ARGV;
  my $d = { installedSkills => decode_json($inst) };
  my $b = decode_json($backed);
  $d->{backedUpSkills} = $b if %$b;
  print encode_json($d), "\n";
' "$stateInstalled" "$backedJson" > "$statePath"
rm -f "$backupsFile"

zx_info "Restart OpenCode to load the configured instructions."