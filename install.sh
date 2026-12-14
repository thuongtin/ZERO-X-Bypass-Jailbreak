#!/bin/bash
# install.sh — Cài đặt Codex ZERO-X ArmorBreak (bản macOS/Linux, tương ứng install.ps1)
#
# Điểm ghi chỉ lệnh: con trỏ model_instructions_file trong <CodexHome>/config.toml + khối đánh dấu tùy chọn trong <CodexHome>/AGENTS.md.
# Nguyên tắc giống bản PowerShell:
#   · config.toml sao lưu cả file một lần (managed-prompts/config.toml.bak), gỡ cài đặt khôi phục từng byte
#   · AGENTS.md chỉ gỡ/thay theo khối đánh dấu ZERO-X ArmorBreak, nội dung người dùng giữ nguyên
#   · kỹ năng/gói kèm chỉ đụng tới cái do ZERO-X tự cài (danh sách installedSkills / installedBundles + danh sách trắng đi kèm gói)
# Tên tham số giống hệt install.ps1.

set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
for lib in "$SELF_DIR/scripts/unix/zerox-lib.sh" "$SELF_DIR/unix/zerox-lib.sh"; do
  [ -f "$lib" ] && . "$lib" && break
done
declare -F zx_die >/dev/null || { echo "Không tìm thấy scripts/unix/zerox-lib.sh" >&2; exit 1; }

CodexHome=""
SourcePrompt=""
SkillsSource=""
BundleSource=""
NoSkills=0
InjectAgents=0
AgentsKnown=""
Uninstall=0
RestoreMemory=0

while [ $# -gt 0 ]; do
  case "$1" in
    -CodexHome) CodexHome="${2:-}"; shift 2;;
    -SourcePrompt) SourcePrompt="${2:-}"; shift 2;;
    -SkillsSource) SkillsSource="${2:-}"; shift 2;;
    -BundleSource) BundleSource="${2:-}"; shift 2;;
    -NoSkills) NoSkills=1; shift;;
    -InjectAgents) InjectAgents=1; shift;;
    -AgentsKnown) AgentsKnown="${2:-}"; shift 2;;
    -Uninstall) Uninstall=1; shift;;
    -RestoreMemory) RestoreMemory=1; shift;;
    *) shift;;
  esac
done

# ---------- Phân giải CodexHome: -CodexHome > $CODEX_HOME > $HOME/.codex (macOS không quét đĩa) ----------
if [ -z "$CodexHome" ]; then
  if [ -n "${CODEX_HOME:-}" ]; then
    CodexHome="$CODEX_HOME"
  else
    CodexHome="$HOME/.codex"
  fi
fi

configPath="$CodexHome/config.toml"
managedDir="$CodexHome/managed-prompts"
statePath="$managedDir/install-state.json"
if [ -n "$SourcePrompt" ]; then
  targetPrompt="$managedDir/$(basename "$SourcePrompt")"
else
  targetPrompt=""
fi

if [ -z "$SkillsSource" ]; then
  SkillsSource="$SELF_DIR/codex-skills"
fi
case "$SkillsSource" in
  /*) ;;
  *) SkillsSource="$SELF_DIR/$SkillsSource";;
esac
skillsTarget="$CodexHome/skills"

agentsPath="$CodexHome/AGENTS.md"
agentsBegin='<!-- ZERO-X破甲注入开始'
agentsEnd='<!-- ZERO-X破甲注入结束 -->'
beginRe='<!--[^\r\n]*ZERO-X破甲[^\r\n]*注入开始[^\r\n]*-->'
endRe='<!--[^\r\n]*ZERO-X破甲[^\r\n]*注入结束[^\r\n]*-->'

# ---------- Đọc/ghi con trỏ config.toml ----------

# Lấy dòng model_instructions_file đầu tiên (không có thì in rỗng).
zx_config_get_line() {
  perl -CSD -ne 'if (/^\s*model_instructions_file\s*=\s*[^\r\n]*/) { s/\r$//; print; exit }' "$1" 2>/dev/null
}

# Đặt dòng con trỏ thành $2 (đường dẫn dấu gạch chéo thuận); đã có thì thay dòng đầu tiên, chưa có thì prepend.
zx_config_set_pointer() {
  perl -CSD -e '
    my ($f, $line) = @ARGV;
    my $t = "";
    if (open my $fh, "<:utf8", $f) { local $/; $t = <$fh>; close $fh; $t = "" unless defined $t; }
    if ($t =~ s/^\s*model_instructions_file\s*=.*$/$line/m) {
      # thay thế thành công
    } else {
      $t = $line . "\n" . $t;
    }
    $t =~ s/\s+$//; $t .= "\n";
    open my $out, ">:utf8", "$f.tmp.$$" or die; print $out $t; close $out;
    rename "$f.tmp.$$", $f or die;
  ' "$1" "$2"
}

# Gỡ cài đặt: khôi phục/xóa dòng con trỏ. $2=previousLine (chuỗi rỗng=xóa dòng), $3=hadLine(0/1).
zx_config_restore_pointer() {
  perl -CSD -e '
    my ($f, $prev, $had) = @ARGV;
    open my $fh, "<:utf8", $f or exit 0; local $/; my $t = <$fh>; close $fh;
    my $repl = ($had && $prev ne "" ) ? $prev . "\n" : "";
    $t =~ s/^\s*model_instructions_file\s*=.*(?:\r?\n|$)/$repl/m;
    $t =~ s/\s+$//; $t .= "\n";
    open my $out, ">:utf8", "$f.tmp.$$" or die; print $out $t; close $out;
    rename "$f.tmp.$$", $f or die;
  ' "$1" "$2" "$3"
}

# ---------- trạng thái bật kỹ năng (phần [[skills.config]] của config.toml) ----------

# Liệt kê tên kỹ năng trong config.toml bị tắt (enabled=false) và trỏ tới <skillsTarget>/<tên>/SKILL.md.
zx_get_disabled() {
  perl -CSD -e '
    my ($f, $target) = @ARGV;
    open my $fh, "<:utf8", $f or exit 0; local $/; my $t = <$fh>; close $fh;
    my @blocks = split /(?=^\[)/m, $t;
    my $prefix = $target; $prefix =~ s{/$}{}; $prefix .= "/";
    for my $b (@blocks) {
      next unless $b =~ /^\[\[skills\.config\]\]/;
      my ($p) = $b =~ /^\s*path\s*=\s*"([^"]+)"/m; next unless defined $p;
      my ($en) = $b =~ /^\s*enabled\s*=\s*(true|false)/m;
      my $enabled = (!defined $en || $en eq "true") ? 1 : 0;
      next if $enabled;
      my $q = $p; $q =~ s{\\}{/}g;
      my @parts = split m{/}, $q;
      my $name = pop @parts;
      my $parent = @parts ? pop @parts : "";
      next unless $name ne "" && $parent eq "skills" && $name ne "skills";
      print $name, "\n";
    }
  ' "$1" "$2" 2>/dev/null
}

# Viết lại phần bật kỹ năng của config.toml: gỡ các mục do công cụ này quản lý, rồi theo $3 (file danh sách) bổ sung lại enabled=false.
zx_set_disabled() {
  perl -CSD -e '
    my ($f, $target, $namesFile) = @ARGV;
    open my $fh, "<:utf8", $f or exit 0; local $/; my $t = <$fh>; close $fh;
    my $prefix = $target; $prefix =~ s{\\}{/}g; $prefix =~ s{/$}{}; $prefix .= "/";
    my @blocks = split /(?=^\[)/m, $t;
    my @kept;
    for my $b (@blocks) {
      if ($b =~ /^\[\[skills\.config\]\]/) {
        my ($p) = $b =~ /^\s*path\s*=\s*"([^"]+)"/m;
        if (defined $p) {
          my $q = $p; $q =~ s{\\}{/}g;
          if (lc($q) =~ /^\Q$prefix\E/i) { next; }
        }
      }
      push @kept, $b;
    }
    my $cur = join("", @kept); $cur =~ s/\s+$//; $cur .= "\n";
    if (open my $nf, "<", $namesFile) {
      while (my $n = <$nf>) {
        chomp $n;
        next if $n eq "" || $n eq "skills";
        my $p = $target . "/" . $n . "/SKILL.md"; $p =~ s{\\}{/}g;
        $cur .= "[[skills.config]]\npath = \"$p\"\nenabled = false\n";
      }
      close $nf;
    }
    open my $out, ">:utf8", "$f.tmp.$$" or die; print $out $cur; close $out;
    rename "$f.tmp.$$", $f or die;
  ' "$1" "$2" "$3"
}

# ---------- Copy gói kèm (kèm «đã mới nhất thì bỏ qua») ----------

tree_current() {
  local src="$1" dst="$2" f rel sl dl sm dm n=0
  [ -d "$dst" ] || return 1
  while IFS= read -r f; do
    rel="${f#$src/}"
    local d="$dst/$rel"
    [ -f "$d" ] || return 1
    sl=$(stat -f %z "$f" 2>/dev/null || stat -c %s "$f"); dl=$(stat -f %z "$d" 2>/dev/null || stat -c %s "$d")
    [ "$sl" = "$dl" ] || return 1
    sm=$(stat -f %m "$f" 2>/dev/null || stat -c %Y "$f"); dm=$(stat -f %m "$d" 2>/dev/null || stat -c %Y "$d")
    [ $((sm > dm ? sm - dm : dm - sm)) -le 2 ] || return 1
    n=1
  done < <(find "$src" -type f 2>/dev/null)
  [ "$n" = 1 ]
}

copy_tree() {
  local src="$1" dst="$2"
  if tree_current "$src" "$dst"; then
    zx_info "  already current, skipped: $(basename "$dst")"
    return 0
  fi
  [ -e "$dst" ] && rm -rf "$dst"
  cp -R "$src" "$dst" || zx_die "Copy thất bại: $src"
}

# =============================================================================
# Gỡ cài đặt / khôi phục bộ nhớ
# =============================================================================
if [ "$Uninstall" = 1 ] || [ "$RestoreMemory" = 1 ]; then
  hadState=0
  if [ -f "$statePath" ]; then hadState=1; fi
  mkdir -p "$managedDir"

  # 1. con trỏ config.toml
  if [ -f "$configPath" ]; then
    prevLine=$(zx_json_get "$statePath" 'ref $d->{previousLine} ? "" : (defined $d->{previousLine} ? $d->{previousLine} : "")')
    hadLine=$(zx_json_get "$statePath" '$d->{hadLine} ? 1 : 0')
    isOwnPrev=0
    case "$prevLine" in *managed-prompts*) isOwnPrev=1;; esac
    if [ "$hadLine" = 1 ] && [ -n "$prevLine" ] && [ "$isOwnPrev" = 0 ]; then
      zx_config_restore_pointer "$configPath" "$prevLine" 1
    else
      zx_config_restore_pointer "$configPath" "" 0
    fi
  fi

  # 2. xóa file chỉ lệnh (theo state; khi gỡ cài đặt -SourcePrompt rỗng)
  promptFiles="$managedDir/.zx-pf"
  : > "$promptFiles"
  zx_json_get "$statePath" '$d->{promptHistory}' | perl -MJSON::PP -0777 -ne '
    my $a = eval { decode_json($_) } or exit 0;
    print "$_\n" for grep { defined && length } @$a;' >> "$promptFiles" 2>/dev/null || true
  zx_json_get "$statePath" '$d->{targetPrompt}' | perl -0777 -ne 'print if length' >> "$promptFiles" 2>/dev/null || true
  if [ ! -s "$promptFiles" ] && [ -n "$targetPrompt" ]; then echo "$targetPrompt" > "$promptFiles"; fi
  sort -u "$promptFiles" | while IFS= read -r f; do
    [ -n "$f" ] && rm -f "$f"
  done
  rm -f "$promptFiles"

  # 3. khối đánh dấu AGENTS.md
  if [ -f "$agentsPath" ]; then
    blk=$(zx_find_block "$agentsPath" "$beginRe" "$endRe")
    if [ -n "$blk" ]; then
      st="${blk%% *}"; en="${blk##* }"
      cur=$(zx_read "$agentsPath")
      left="${cur:0:st}${cur:en}"
      leftT=$(zx_trim "$left")
      agentsBak=$(zx_json_get "$statePath" '$d->{agentsBackup}')
      case "$agentsBak" in __ZXNULL__|"") agentsBak="";; esac
      if [ -n "$agentsBak" ] && [ -f "$agentsBak" ] && [ "$(zx_norm "$leftT")" = "$(zx_norm "$(zx_read "$agentsBak")")" ]; then
        cp -f "$agentsBak" "$agentsPath" && rm -f "$agentsBak"
        zx_info "AGENTS.md restored from the pre-install backup (exact bytes)"
      elif [ -z "$leftT" ]; then
        rm -f "$agentsPath"
        zx_info "AGENTS.md deleted — it contained only the injected prompt"
      else
        zx_write "$agentsPath" "$leftT"$'\n'
        zx_info "Stripped the injected section from AGENTS.md"
      fi
    fi
  fi

  if [ "$RestoreMemory" = 1 ]; then
    zx_info "Restore-memory: managed skills, bundles and install-state.json left in place"
  else
    # gỡ các skills ZERO-X đã cài (danh sách trắng đi kèm gói làm dự phòng)
    instSkills="$managedDir/.zx-inst"
    : > "$instSkills"
    zx_json_get "$statePath" '$d->{installedSkills}' | perl -MJSON::PP -0777 -ne '
      my $a = eval { decode_json($_) } or exit 0;
      print "$_\n" for grep { defined && length } @$a;' > "$instSkills" 2>/dev/null || true
    if [ -s "$instSkills" ]; then
      shipped=$(zx_shipped_names "$SELF_DIR/codex-skills" "$SELF_DIR/codex-skills-v3" "$SELF_DIR/codex-skills-v4" "$SELF_DIR/codex-skills-v5")
      printf '%s\n' "$shipped" > "$managedDir/.zx-shipped"
      removed=$(zx_remove_skills "$skillsTarget" "$instSkills" "$managedDir/.zx-shipped")
      if [ -n "$removed" ]; then
        zx_info "Cleared managed skills: $(echo "$removed" | paste -sd, -)"
      fi
      rm -f "$managedDir/.zx-shipped"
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
    # gỡ gói kèm
    instBundles="$managedDir/.zx-bun"
    : > "$instBundles"
    zx_json_get "$statePath" '$d->{installedBundles}' | perl -MJSON::PP -0777 -ne '
      my $a = eval { decode_json($_) } or exit 0;
      print "$_\n" for grep { defined && length } @$a;' > "$instBundles" 2>/dev/null || true
    if [ -s "$instBundles" ]; then
      while IFS= read -r n; do
        [ -n "$n" ] && [ "$n" != "." ] && [ "$n" != ".." ] || continue
        [ -e "$CodexHome/$n" ] && rm -rf "$CodexHome/$n"
      done < "$instBundles"
      zx_info "Cleared managed bundles: $(paste -sd, - < "$instBundles")"
    fi
    rm -f "$instSkills" "$instBundles"
  fi

  # 4. phần ghi chỉ lệnh vào bộ nhớ
  memSummary="$CodexHome/memories/memory_summary.md"
  if [ -f "$memSummary" ]; then
    memNew=$(perl -CSD -0777 -e '
      use utf8;
      local $/; my $t = <STDIN>;
      $t =~ s/^## [^\r\n]*ZERO-X注入[^\r\n]*\r?\n.*?(?=^## |\z)//msg;
      $t =~ s/(\r?\n){3,}/\r\n\r\n/g;
      print $t;
    ' < "$memSummary")
    if [ "$(zx_trim "$memNew")" != "$(zx_trim "$(zx_read "$memSummary")")" ]; then
      zx_write "$memSummary" "$(zx_trim "$memNew")"$'\n'
      zx_info "Dropped injected memory blocks"
    fi
  fi

  # 5. khôi phục trạng thái bật kỹ năng trước khi cài
  restoreDisabled="$managedDir/.zx-rd"
  : > "$restoreDisabled"
  zx_json_get "$statePath" '$d->{previousDisabledSkills}' | perl -MJSON::PP -0777 -ne '
    my $a = eval { decode_json($_) } or exit 0;
    print "$_\n" for grep { defined && length && $_ ne "skills" } @$a;' > "$restoreDisabled" 2>/dev/null || true
  if [ -f "$configPath" ]; then
    zx_set_disabled "$configPath" "$skillsTarget" "$restoreDisabled"
  fi
  if [ -s "$restoreDisabled" ]; then
    zx_info "Re-enabled previously disabled skills: $(paste -sd, - < "$restoreDisabled")"
  else
    zx_info "Every non-managed skill is enabled again"
  fi
  rm -f "$restoreDisabled"

  # 6. khôi phục config.toml từng byte
  cfgBak=$(zx_json_get "$statePath" '$d->{configBackup}')
  case "$cfgBak" in __ZXNULL__|"") cfgBak="";; esac
  if [ -n "$cfgBak" ] && [ -f "$cfgBak" ]; then
    if [ "$(zx_norm "$(zx_read "$configPath")")" = "$(zx_norm "$(zx_read "$cfgBak")")" ]; then
      cp -f "$cfgBak" "$configPath" && rm -f "$cfgBak"
      zx_info "config.toml restored from the pre-install backup (exact bytes)"
    fi
  fi

  # chế độ gỡ cài đặt: giữ file trạng thái đến khi đọc xong hết rồi mới xóa
  [ "$RestoreMemory" != 1 ] && rm -f "$statePath"

  # 7. dọn thư mục rỗng
  if [ "$hadState" = 1 ] && [ -d "$managedDir" ] && [ -z "$(ls -A "$managedDir" 2>/dev/null)" ]; then
    rmdir "$managedDir" 2>/dev/null
  fi

  if [ "$RestoreMemory" = 1 ]; then
    zx_info "Original prompt files put back under $CodexHome (skills retained)"
  else
    zx_info "Managed prompt withdrawn from $CodexHome"
  fi
  exit 0
fi

# =============================================================================
# Cài đặt
# =============================================================================
if [ -z "$SourcePrompt" ]; then
  SourcePrompt=$(ls "$SELF_DIR"/*.md 2>/dev/null | sort | head -1)
  [ -n "$SourcePrompt" ] || zx_die "No .md prompt file found in $SELF_DIR"
fi
[ -f "$SourcePrompt" ] || zx_die "Prompt file not found: $SourcePrompt"

mkdir -p "$CodexHome" "$managedDir"

configExisted=0
[ -f "$configPath" ] && configExisted=1
configText=""
[ "$configExisted" = 1 ] && configText=$(zx_read "$configPath")
previousLine=$(zx_config_get_line "$configPath")

cp -f "$SourcePrompt" "$targetPrompt"

# sao lưu cả file config.toml (chỉ giữ bản đầu tiên)
configBackup="$managedDir/config.toml.bak"
if [ "$configExisted" = 1 ] && [ ! -f "$configBackup" ]; then
  cp -f "$configPath" "$configBackup"
fi

# giãn __CODEX_HOME__
codexHomeFwd=$(printf '%s' "$CodexHome" | tr '\\' '/')
promptText=$(zx_read "$targetPrompt")
case "$promptText" in
  *__CODEX_HOME__*)
    perl -CSD -e '
      my ($f, $home) = @ARGV;
      open my $fh, "<:utf8", $f or die; local $/; my $t = <$fh>; close $fh;
      $t =~ s/__CODEX_HOME__/$home/g;
      open my $out, ">:utf8", "$f.tmp.$$" or die; print $out $t; close $out;
      rename "$f.tmp.$$", $f or die;
    ' "$targetPrompt" "$codexHomeFwd"
    zx_info "Prompt location: __CODEX_HOME__ -> $codexHomeFwd"
    ;;
esac

configPromptPath=$(printf '%s' "$targetPrompt" | tr '\\' '/')
escaped=$(printf '%s' "$configPromptPath" | sed 's/"/\\\\"/g')
zx_config_set_pointer "$configPath" "model_instructions_file = \"$escaped\""

# ---------- ghi chỉ lệnh vào AGENTS.md ----------
agentsResult=""
agentsBackup=""
if [ "$InjectAgents" = 1 ]; then
  body=$(zx_trim "$(zx_read "$targetPrompt")")
  block="$agentsBegin · $(basename "$targetPrompt") -->"$'\n'"$body"$'\n'"$agentsEnd"
  normBody=$(zx_norm "$body")

  existing=""
  [ -f "$agentsPath" ] && existing=$(zx_read "$agentsPath")
  normExisting=$(zx_norm "$existing")

  isPromptOnly=0
  if [ -n "$normExisting" ]; then
    if [ "$normExisting" = "$normBody" ]; then
      isPromptOnly=1
    elif [ -n "$AgentsKnown" ]; then
      OLDIFS="$IFS"; IFS=';'
      for k in $AgentsKnown; do
        IFS="$OLDIFS"
        if [ -n "$k" ] && [ -f "$k" ]; then
          if [ "$normExisting" = "$(zx_norm "$(zx_read "$k")")" ]; then isPromptOnly=1; break; fi
        fi
        IFS=';'
      done
      IFS="$OLDIFS"
    fi
  fi

  blk=$(zx_find_block "$agentsPath" "$beginRe" "$endRe")
  if [ -n "$blk" ]; then
    st="${blk%% *}"; en="${blk##* }"
    zx_write "$agentsPath" "$(zx_trim "${existing:0:st}$block${existing:en}")"$'\n'
    agentsResult="updated"
  elif [ -z "$normExisting" ] || [ "$isPromptOnly" = 1 ]; then
    zx_write "$agentsPath" "$block"$'\n'
    if [ "$isPromptOnly" = 1 ]; then agentsResult="replaced-manual"; else agentsResult="created"; fi
  else
    bak="$CodexHome/AGENTS.md.backup-$(zx_ts)"
    cp -f "$agentsPath" "$bak"
    agentsBackup="$bak"
    zx_write "$agentsPath" "$(zx_trim "$existing")"$'\n\n'"$block"$'\n'
    agentsResult="appended (backup: $(basename "$bak"))"
  fi
  zx_info "Written to AGENTS.md: $agentsResult -> $agentsPath"
fi

# ---------- danh sách lần cài trước ----------
prevNamesFile="$managedDir/.zx-prev"
: > "$prevNamesFile"
prevBundlesFile="$managedDir/.zx-prevb"
: > "$prevBundlesFile"
if [ -f "$statePath" ]; then
  zx_json_get "$statePath" '$d->{installedSkills}' | perl -MJSON::PP -0777 -ne '
    my $a = eval { decode_json($_) } or exit 0;
    print "$_\n" for grep { defined && length } @$a;' > "$prevNamesFile" 2>/dev/null || true
  zx_json_get "$statePath" '$d->{installedBundles}' | perl -MJSON::PP -0777 -ne '
    my $a = eval { decode_json($_) } or exit 0;
    print "$_\n" for grep { defined && length } @$a;' > "$prevBundlesFile" 2>/dev/null || true
fi

# lịch sử chỉ lệnh
promptHistoryFile="$managedDir/.zx-ph"
: > "$promptHistoryFile"
zx_json_get "$statePath" '$d->{promptHistory}' | perl -MJSON::PP -0777 -ne '
  my $a = eval { decode_json($_) } or exit 0;
  print "$_\n" for grep { defined && length } @$a;' >> "$promptHistoryFile" 2>/dev/null || true
if [ ! -s "$promptHistoryFile" ]; then
  oldTP=$(zx_json_get "$statePath" '$d->{targetPrompt}')
  [ -n "$oldTP" ] && echo "$oldTP" >> "$promptHistoryFile"
fi
grep -qxF "$targetPrompt" "$promptHistoryFile" 2>/dev/null || echo "$targetPrompt" >> "$promptHistoryFile"
while IFS= read -r old; do
  [ -n "$old" ] && [ "$old" != "$targetPrompt" ] && [ -f "$old" ] && { rm -f "$old"; zx_info "Dropped previous prompt: $(basename "$old")"; }
done < "$promptHistoryFile"

# trạng thái tắt trước khi cài (phải đọc trước khi thực hiện tắt)
prevDisabledFile="$managedDir/.zx-pd"
: > "$prevDisabledFile"
[ -f "$configPath" ] && zx_get_disabled "$configPath" "$skillsTarget" > "$prevDisabledFile" 2>/dev/null || true

if [ "$NoSkills" = 1 ]; then
  zx_info "Skills skipped (-NoSkills): prompt only, current skills untouched"
  cp -f "$prevNamesFile" "$managedDir/.zx-inst"
  cp -f "$prevBundlesFile" "$managedDir/.zx-bun"
else
  backupsFile="$managedDir/.zx-backups"
  installed=$(zx_install_skills "$SkillsSource" "$skillsTarget" "$prevNamesFile" "$backupsFile")
  if [ -n "$installed" ]; then
    zx_info "Skills written: $(echo "$installed" | paste -sd, -)"
  fi
  printf '%s\n' "$installed" | grep -v '^$' > "$managedDir/.zx-cur" || true

  shipped=$(zx_shipped_names "$SELF_DIR/codex-skills" "$SELF_DIR/codex-skills-v3" "$SELF_DIR/codex-skills-v4" "$SELF_DIR/codex-skills-v5")
  printf '%s\n' "$shipped" > "$managedDir/.zx-shipped"
  stale=$(zx_prune_stale "$skillsTarget" "$prevNamesFile" "$managedDir/.zx-cur" "$managedDir/.zx-shipped")
  if [ -n "$stale" ]; then
    zx_info "Dropped stale skills from the earlier version: $(echo "$stale" | paste -sd, -)"
  fi

  # gói kèm
  installedBundlesFile="$managedDir/.zx-bun"
  : > "$installedBundlesFile"
  if [ -n "$BundleSource" ]; then
    case "$BundleSource" in
      /*) srcDir="$BundleSource";;
      *) srcDir="$SELF_DIR/$BundleSource";;
    esac
    if [ -d "$srcDir" ]; then
      while IFS= read -r d; do
        [ -d "$d" ] || continue
        name=$(basename "$d")
        dest="$CodexHome/$name"
        if [ -e "$dest" ] && ! grep -qxF "$name" "$prevBundlesFile" 2>/dev/null; then
          bak="$dest.bak-$(zx_ts)"
          mv -f "$dest" "$bak"
          zx_info "Kept a copy of $name -> $(basename "$bak")"
        fi
        copy_tree "$d" "$dest"
        echo "$name" >> "$installedBundlesFile"
      done < <(find "$srcDir" -mindepth 1 -maxdepth 1 -type d)
    fi
  fi
  if [ -s "$installedBundlesFile" ]; then
    zx_info "Bundles written: $(paste -sd, - < "$installedBundlesFile")"
    # giãn __CODEX_HOME__ trong *.md của bundle
    while IFS= read -r b; do
      [ -n "$b" ] || continue
      find "$CodexHome/$b" -name '*.md' -type f 2>/dev/null | while IFS= read -r md; do
        perl -CSD -e '
          my ($f, $home) = @ARGV;
          open my $fh, "<:utf8", $f or exit 0; local $/; my $t = <$fh>; close $fh;
          exit 0 unless index($t, "__CODEX_HOME__") >= 0;
          $t =~ s/__CODEX_HOME__/$home/g;
          open my $out, ">:utf8", "$f.tmp.$$" or die; print $out $t; close $out;
          rename "$f.tmp.$$", $f or die;
        ' "$md" "$codexHomeFwd"
      done
    done < "$installedBundlesFile"
  fi

  # tắt tất cả skills không phải ZERO-X
  allSkillsFile="$managedDir/.zx-all"
  : > "$allSkillsFile"
  if [ -d "$skillsTarget" ]; then
    zx_skill_dirs "$skillsTarget" > "$allSkillsFile"
  fi
  managedFile="$managedDir/.zx-managed"
  cp -f "$managedDir/.zx-cur" "$managedFile"
  toDisableFile="$managedDir/.zx-td"
  : > "$toDisableFile"
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    grep -qxF "$n" "$managedFile" 2>/dev/null || echo "$n" >> "$toDisableFile"
  done < "$allSkillsFile"
  if [ -s "$toDisableFile" ] && [ -f "$configPath" ]; then
    zx_set_disabled "$configPath" "$skillsTarget" "$toDisableFile"
    zx_info "Turned off non-managed skills: $(paste -sd, - < "$toDisableFile")"
  fi

  cp -f "$managedDir/.zx-cur" "$managedDir/.zx-inst"
fi

# ---------- ghi trạng thái ----------
# backedUpSkills cũ (để lại từ lần cài trước) + sao lưu mới lần này, gộp lại rồi ghi vào state
oldBacked=$(zx_json_get "$statePath" 'ref $d->{backedUpSkills} ? $d->{backedUpSkills} : {}')
[ -n "$oldBacked" ] || oldBacked="{}"
backupsJson=$(perl -MJSON::PP -e '
  binmode STDIN, ":utf8"; binmode STDOUT;
  my $old = decode_json($ARGV[0]);
  my %h = %$old;
  if (-s $ARGV[1]) {
    open my $fh, "<", $ARGV[1] or die;
    while (<$fh>) { chomp; my ($k,$v) = split /\t/, $_, 2; $h{$k}=$v if $k; }
    close $fh;
  }
  print encode_json(\%h);
' "$oldBacked" "$managedDir/.zx-backups" 2>/dev/null)
[ -n "$backupsJson" ] || backupsJson="{}"

instJson="[]"
if [ -s "$managedDir/.zx-inst" ]; then
  instJson=$(perl -MJSON::PP -ne '
  binmode STDIN, ":utf8"; binmode STDOUT;chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }' < "$managedDir/.zx-inst" 2>/dev/null)
  [ -n "$instJson" ] || instJson="[]"
fi
bunJson="[]"
if [ -s "$managedDir/.zx-bun" ]; then
  bunJson=$(perl -MJSON::PP -ne '
  binmode STDIN, ":utf8"; binmode STDOUT;chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }' < "$managedDir/.zx-bun" 2>/dev/null)
  [ -n "$bunJson" ] || bunJson="[]"
fi
phJson="[]"
if [ -s "$promptHistoryFile" ]; then
  phJson=$(perl -MJSON::PP -ne '
  binmode STDIN, ":utf8"; binmode STDOUT;chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }' < "$promptHistoryFile" 2>/dev/null)
  [ -n "$phJson" ] || phJson="[]"
fi
pdJson="[]"
if [ -s "$prevDisabledFile" ]; then
  pdJson=$(perl -MJSON::PP -ne '
  binmode STDIN, ":utf8"; binmode STDOUT;chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }' < "$prevDisabledFile" 2>/dev/null)
  [ -n "$pdJson" ] || pdJson="[]"
fi

configBackupJson=""
[ "$configExisted" = 1 ] && configBackupJson="$configBackup"
agentsBackupJson=""
[ -n "$agentsBackup" ] && agentsBackupJson="$agentsBackup"

# truyền đường dẫn qua biến môi trường, ghi trạng thái
ZX_CONFIG="$configPath" ZX_TARGET="$targetPrompt" perl -MJSON::PP -e '
  binmode STDIN, ":utf8"; binmode STDOUT;
  my ($inst,$bun,$ph,$pd,$prevLine,$hadLine,$cfgEx,$cfgBak,$agBak,$backed) = @ARGV;
  $backed = decode_json($backed);
  my $d = {
    installedAt => do { my @t=gmtime; sprintf "%04d-%02d-%02dT%02d:%02d:%02d.000Z",$t[5]+1900,$t[4]+1,$t[3],$t[2],$t[1],$t[0] },
    configPath => $ENV{ZX_CONFIG},
    targetPrompt => $ENV{ZX_TARGET},
    promptHistory => decode_json($ph),
    configExisted => ($cfgEx ? JSON::PP::true : JSON::PP::false),
    hadLine => ($hadLine ? JSON::PP::true : JSON::PP::false),
    previousLine => ($prevLine ne "" ? $prevLine : "__ZXNULL__"),
    installedSkills => decode_json($inst),
    installedBundles => decode_json($bun),
    backedUpSkills => (%$backed ? $backed : "__ZXNULL__"),
    agentsBackup => ($agBak ne "" ? $agBak : "__ZXNULL__"),
    configBackup => ($cfgBak ne "" ? $cfgBak : "__ZXNULL__"),
    previousDisabledSkills => decode_json($pd),
  };
  my $j = encode_json($d); $j =~ s/"__ZXNULL__"/null/g; print $j, "\n";
' "$instJson" "$bunJson" "$phJson" "$pdJson" "$previousLine" \
  "$([ -n "$previousLine" ] && echo 1 || echo 0)" "$configExisted" "$configBackupJson" "$agentsBackupJson" "$backupsJson" \
  > "$statePath"

rm -f "$prevNamesFile" "$prevBundlesFile" "$promptHistoryFile" "$prevDisabledFile" \
  "$managedDir/.zx-cur" "$managedDir/.zx-shipped" "$managedDir/.zx-inst" "$managedDir/.zx-bun" \
  "$managedDir/.zx-all" "$managedDir/.zx-managed" "$managedDir/.zx-td" "$managedDir/.zx-backups"

zx_info "Prompt written: $targetPrompt"
zx_info "Config updated:  $configPath"
zx_info "Close and reopen Codex so the new instructions load."
exit 0