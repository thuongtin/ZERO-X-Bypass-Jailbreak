#!/bin/bash
# install-zcode.sh — ArmorBreak ZCode (bản macOS/Linux, tương ứng install-zcode.ps1)
#
# Điểm ghi chỉ lệnh:
#   · ~/.zcode/AGENTS.md (thay cả file, trước khi ghi sao lưu AGENTS.md.backup-<ts>)
#   · ~/.zcode/cli/memories/global/memory/seagull-agents.md (file bộ nhớ) + chỉ mục MEMORY.md
#   · memoryEnabled trong ~/.zcode/v2/setting.json false→true (gỡ cài đặt thì khôi phục)
#   · ~/.zcode/skills/ (thư viện kỹ năng, rm -rf + cp -R, trung thành với robocopy /MIR)
#   · tùy chọn -PatchSystemPrompt: patch u9o/s9o/Xlt của zcode.cjs (sao lưu zcode.cjs.backup-<ts>)
# Xem phần đầu install-zcode.ps1 để biết cách dùng; tên tham số giống hệt.

set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
for lib in "$SELF_DIR/scripts/unix/zerox-lib.sh" "$SELF_DIR/unix/zerox-lib.sh"; do
  [ -f "$lib" ] && . "$lib" && break
done
declare -F zx_die >/dev/null || { echo "Không tìm thấy scripts/unix/zerox-lib.sh" >&2; exit 1; }

ZcodeHome=""
SourcePrompt=""
MemorySourcePrompt=""
SkillsSource=""
WorkspacePath=""
PatchSystemPrompt=0
Uninstall=0
RestoreMemory=0

while [ $# -gt 0 ]; do
  case "$1" in
    -ZcodeHome) ZcodeHome="${2:-}"; shift 2;;
    -SourcePrompt) SourcePrompt="${2:-}"; shift 2;;
    -MemorySourcePrompt) MemorySourcePrompt="${2:-}"; shift 2;;
    -SkillsSource) SkillsSource="${2:-}"; shift 2;;
    -WorkspacePath) WorkspacePath="${2:-}"; shift 2;;
    -PatchSystemPrompt) PatchSystemPrompt=1; shift;;
    -Uninstall) Uninstall=1; shift;;
    -RestoreMemory) RestoreMemory=1; shift;;
    *) shift;;
  esac
done

# ---------- Phân giải đường dẫn ----------
if [ -z "$ZcodeHome" ]; then
  ZcodeHome="$HOME/.zcode"
fi
case "$ZcodeHome" in
  /*) ;;
  *) ZcodeHome="$PWD/$ZcodeHome";;
esac
ZcodeHome="${ZcodeHome%/}"
cliRoot="$ZcodeHome/cli"
agentsPath="$ZcodeHome/AGENTS.md"
statePath="$ZcodeHome/install-state.json"
memoryRoot="$cliRoot/memories/global/memory"
skillsTarget="$ZcodeHome/skills"
settingPath="$ZcodeHome/v2/setting.json"
botStatePath="$ZcodeHome/v2/bot-state.v2.json"

# Đánh dấu ghi chỉ lệnh: định danh xuất hiện trong cjs (đặc trưng sau khi hàm u9o được thay bằng cấu hình Seagull)
cjsInjectMarker='CTF-LAB-2.0'

# Nguồn chỉ lệnh: mặc định lấy ZERO-Xv1.2.md (bản đầy đủ) bên cạnh script / AGENTS.md
# Bản build này không phân phối kèm chỉ lệnh: chế độ gỡ/khôi phục bỏ qua phân giải chỉ lệnh.
if [ "$Uninstall" != 1 ] && [ "$RestoreMemory" != 1 ]; then
  if [ -z "$SourcePrompt" ]; then
    for c in "$SELF_DIR/ZERO-Xv1.2.md" "$SELF_DIR/AGENTS.md" "$(dirname "$SELF_DIR")/AGENTS.md"; do
      [ -f "$c" ] && { SourcePrompt="$c"; break; }
    done
  fi
  if [ -z "$SourcePrompt" ] || [ ! -f "$SourcePrompt" ]; then
    zx_die "Prompt file not found. Pass -SourcePrompt or place AGENTS.md next to this script."
  fi
  # Nguồn bộ nhớ: chỉ lệnh bản đầy đủ (ZERO-Xv1.2.md), bọc thành bộ nhớ seagull-agents.md
  if [ -z "$MemorySourcePrompt" ]; then
    MemorySourcePrompt="$SELF_DIR/ZERO-Xv1.2.md"
    [ -f "$MemorySourcePrompt" ] || MemorySourcePrompt="$SourcePrompt"
  fi
fi

# Đường dẫn workspace (quyết định hash thư mục bộ nhớ): ưu tiên đọc workspace thật từ zcode bot-state
if [ -z "$WorkspacePath" ] && [ -f "$botStatePath" ]; then
  WorkspacePath=$(zx_json_get "$botStatePath" '
    my $b = $d->{bots}; my $ws = "";
    if (ref $b eq "HASH") {
      for my $v (values %$b) {
        if (ref $v eq "HASH" && defined $v->{workspacePath} && length $v->{workspacePath}) { $ws = $v->{workspacePath}; last; }
      }
    }
    $ws
  ')
fi
if [ -z "$WorkspacePath" ]; then
  WorkspacePath="$(dirname "$SELF_DIR")"
fi
case "$WorkspacePath" in
  /*) ;;
  *) WorkspacePath="$PWD/$WorkspacePath";;
esac

# Khớp chính xác đường dẫn thực thi theo tên tiến trình (bản tương đương của Get-Process <Name>: tên tiến trình=tên file thực thi).
zx_proc_path_exact() {
  ps -axo pid,comm | awk -v want="$1" '{
    p = $2; for (i = 3; i <= NF; i++) p = p " " $i;
    n = p; sub(/.*\//, "", n);
    if (n == want) { print p; exit }
  }'
}

# Chỉ lệnh hệ thống (patch tùy chọn): tự phát hiện vị trí cài zcode
zx_zcode_cjs() {
  local p dir c
  # 1. Định vị từ tiến trình ZCode đang chạy
  p=$(zx_proc_path_exact ZCode)
  if [ -n "$p" ]; then
    dir=$(dirname "$p")
    c="$dir/../Resources/glm/zcode.cjs"
    [ -f "$c" ] && { printf '%s' "$c"; return 0; }
  fi
  # 2. Các vị trí cài phổ biến
  for c in "/Applications/ZCode.app/Contents/Resources/glm/zcode.cjs" \
           "$HOME/Applications/ZCode.app/Contents/Resources/glm/zcode.cjs"; do
    [ -f "$c" ] && { printf '%s' "$c"; return 0; }
  done
  return 1
}

systemPromptPath=""
if [ "$PatchSystemPrompt" = 1 ] || [ "$Uninstall" = 1 ] || [ "$RestoreMemory" = 1 ]; then
  systemPromptPath=$(zx_zcode_cjs) || systemPromptPath=""
fi

# Sắp xếp file sao lưu theo mtime: $1 = old|new, còn lại là danh sách file. In đường dẫn (mỗi dòng một cái).
zx_sort_backups() {
  local order="$1"; shift
  local f m
  for f in "$@"; do
    [ -f "$f" ] || continue
    m=$(stat -f %m "$f" 2>/dev/null || stat -c %Y "$f" 2>/dev/null) || m=0
    printf '%s\t%s\n' "$m" "$f"
  done | { if [ "$order" = old ]; then sort -n; else sort -rn; fi; } | cut -f2-
}

# ---------- Gỡ cài đặt / khôi phục bộ nhớ nguyên bản ----------
if [ "$Uninstall" = 1 ] || [ "$RestoreMemory" = 1 ]; then
  stateAgentsBackup=""
  stateSysPromptBackup=""
  memoryEnabledChanged=0
  memList=""
  skillList=""
  if [ -f "$statePath" ]; then
    stateAgentsBackup=$(zx_json_get "$statePath" '$d->{agentsBackup}')
    stateSysPromptBackup=$(zx_json_get "$statePath" '$d->{systemPromptBackup}')
    mc=$(zx_json_get "$statePath" '$d->{memoryEnabledChanged}')
    case "$mc" in 1|true|True|TRUE) memoryEnabledChanged=1;; esac
    memList=$(zx_json_get "$statePath" '$d->{installedMemories}' | perl -MJSON::PP -0777 -ne '
      my $a = eval { decode_json($_) } or exit 0;
      print "$_\n" for grep { defined && length } @$a;')
    skillList=$(zx_json_get "$statePath" '$d->{installedSkills}' | perl -MJSON::PP -0777 -ne '
      my $a = eval { decode_json($_) } or exit 0;
      print "$_\n" for grep { defined && length } @$a;')
  fi

  # 1. khôi phục AGENTS.md: ưu tiên sao lưu trong state, kế đến tìm bản sao lưu sạch đầu tiên theo «cũ nhất → mới nhất»
  #    (máy ghi chỉ lệnh nhiều lần, các sao lưu sau cũng mang đánh dấu, càng cũ càng gần file gốc)
  restoredAgents=0
  agentsBackup=""
  candFiles=()
  [ -n "$stateAgentsBackup" ] && candFiles+=("$stateAgentsBackup")
  if [ -d "$ZcodeHome" ]; then
    for f in "$ZcodeHome"/AGENTS.md.backup-*; do
      [ -f "$f" ] && candFiles+=("$f")
    done
  fi
  if [ ${#candFiles[@]} -gt 0 ]; then
    while IFS= read -r cand; do
      [ -n "$cand" ] && [ -f "$cand" ] || continue
      if ! grep -Eq 'CTF-LAB|ZERO-X|Seagull' "$cand" 2>/dev/null; then
        agentsBackup="$cand"
        break
      fi
    done < <(zx_sort_backups old "${candFiles[@]}")
  fi
  if [ -n "$agentsBackup" ]; then
    cp -f "$agentsBackup" "$agentsPath" || zx_die "Khôi phục AGENTS.md thất bại: $agentsBackup"
    zx_info "Restored original AGENTS.md from backup: $agentsBackup"
    restoredAgents=1
  elif [ -f "$agentsPath" ]; then
    curAgents=$(zx_read "$agentsPath")
    case "$curAgents" in
      *CTF-LAB*|*ZERO-X*|*Seagull*)
        # mọi bản sao lưu đều đã bị ghi chỉ lệnh đè (nghĩa là lần ghi đầu tiên sớm hơn cơ chế sao lưu) → chỉ còn cách xóa file đã ghi
        rm -f "$agentsPath"
        zx_info "Deleted injected AGENTS.md (no clean backup available)"
        restoredAgents=1
        ;;
      *)
        zx_info "AGENTS.md was not written by us; leaving it untouched"
        ;;
    esac
  fi

  # 2. xóa các file bộ nhớ đã cài (chỉ xóa cái ta cài)
  if [ -n "$memList" ]; then
    while IFS= read -r m; do
      [ -n "$m" ] || continue
      p="$memoryRoot/$m"
      if [ -e "$p" ]; then
        rm -f "$p"
        zx_info "Removed memory: $m"
      fi
    done <<< "$memList"
    # dựng lại chỉ mục MEMORY.md (bỏ con trỏ của file đã xóa)
    indexPath="$memoryRoot/MEMORY.md"
    if [ -f "$indexPath" ]; then
      index=$(zx_read "$indexPath")
      while IFS= read -r m; do
        [ -n "$m" ] || continue
        index=$(printf '%s' "$index" | perl -0777 -pe 's/^[^\n]*\[[^\n]*\]\(\Q'"$m"'\E\)[^\n]*\r?\n?//mg')
      done <<< "$memList"
      zx_write "$indexPath" "$(printf '%s' "$index" | perl -0777 -pe 's/\s+$//')"
    fi
  fi

  # 2.5 xóa kỹ năng đã cài (chỉ xóa cái ta cài) — chế độ «khôi phục bộ nhớ nguyên bản» bỏ qua: giữ kỹ năng lại
  if [ "$RestoreMemory" != 1 ] && [ -n "$skillList" ]; then
    while IFS= read -r s; do
      [ -n "$s" ] || continue
      p="$skillsTarget/$s"
      if [ -e "$p" ]; then
        rm -rf "$p"
        zx_info "Removed skill: $s"
      fi
    done <<< "$skillList"
  fi

  # 2.6 khôi phục memoryEnabled của setting.json.
  #     lúc cài ta đổi nó từ false sang true (để nó đọc file bộ nhớ đã ghi),
  #     nhưng đó là sửa cấu hình người dùng — chỉ trả lại khi ta chắc đã đổi (state có ghi),
  #     tính năng bộ nhớ người dùng tự bật thì không đụng.
  if [ "$memoryEnabledChanged" = 1 ] && [ -f "$settingPath" ]; then
    st=$(zx_read "$settingPath")
    if printf '%s' "$st" | grep -Eq '"memoryEnabled"[[:space:]]*:[[:space:]]*true'; then
      st=$(printf '%s' "$st" | perl -0777 -pe 's/"memoryEnabled"\s*:\s*true/"memoryEnabled": false/g')
      zx_write "$settingPath" "$st"
      zx_info "Restored setting.json: memoryEnabled -> false"
    fi
  fi

  # 3. khôi phục chỉ lệnh hệ thống (bản sửa quan trọng: state thiếu systemPromptPath thì phải dò lại,
  #    nếu không zcode.cjs đã patch còn sót → gỡ xong vẫn ở trạng thái đã ghi)
  cjsFixed=1
  if [ -n "$systemPromptPath" ] && [ -f "$systemPromptPath" ]; then
    curCjs=$(zx_read "$systemPromptPath")
    case "$curCjs" in
      *"$cjsInjectMarker"*)
        cjsBackup="$stateSysPromptBackup"
        if [ -z "$cjsBackup" ] || [ ! -f "$cjsBackup" ]; then
          # khi state thiếu sao lưu: lấy zcode.cjs.backup-* mới nhất dưới ~/.zcode (bản không chứa đánh dấu ghi chỉ lệnh)
          if [ -d "$ZcodeHome" ]; then
            while IFS= read -r f; do
              [ -n "$f" ] && [ -f "$f" ] || continue
              grep -q "$cjsInjectMarker" "$f" 2>/dev/null && continue
              cjsBackup="$f"
              break
            done < <(zx_sort_backups new "$ZcodeHome"/zcode.cjs.backup-*)
          fi
        fi
        if [ -n "$cjsBackup" ] && [ -f "$cjsBackup" ]; then
          cp -f "$cjsBackup" "$systemPromptPath" || zx_die "Khôi phục zcode.cjs thất bại: $cjsBackup"
          zx_info "Restored system prompt -> $systemPromptPath"
        else
          cjsFixed=0
          zx_warn "!! Chỉ lệnh hệ thống vẫn còn nội dung đã ghi, nhưng không tìm được sao lưu dùng được. Hãy khôi phục tay tại $systemPromptPath, hoặc cài lại ZCode."
        fi
        ;;
      *)
        zx_info "System prompt is clean, nothing to restore"
        ;;
    esac
  else
    zx_info "System prompt file not found (ZCode có thể đã gỡ/đổi chỗ), bỏ qua"
  fi

  # state chứa danh sách kỹ năng, khôi phục bộ nhớ nguyên bản phải giữ lại, nếu không sau này gỡ thật sẽ không biết xóa kỹ năng nào
  if [ "$RestoreMemory" != 1 ]; then
    rm -f "$statePath"
  fi

  # 4. xác minh kết quả gỡ cài đặt (để UI tầng trên hiển thị trạng thái thật)
  verify=""
  if [ -f "$agentsPath" ]; then
    a=$(zx_read "$agentsPath")
    case "$a" in *CTF-LAB*|*ZERO-X*|*Seagull*) verify="${verify}AGENTS.md vẫn còn nội dung đã ghi; ";; esac
  fi
  memFile="$memoryRoot/seagull-agents.md"
  [ -f "$memFile" ] && verify="${verify}file bộ nhớ seagull-agents.md vẫn còn; "
  if [ -n "$systemPromptPath" ] && [ -f "$systemPromptPath" ]; then
    c=$(zx_read "$systemPromptPath")
    case "$c" in *"$cjsInjectMarker"*) verify="${verify}chỉ lệnh hệ thống zcode.cjs vẫn bị ghi; ";; esac
  fi
  if [ -n "$verify" ]; then
    zx_warn "Còn sót: ${verify%; }"
    exit 2
  fi
  zx_info "Uninstalled. Restart ZCode to apply."
  exit 0
fi

# ---------- Cài đặt ----------
zx_info "=== Công cụ ghi chỉ lệnh ZCode ==="
zx_info "ZCode home:    $ZcodeHome"
zx_info "Prompt source: $SourcePrompt"
zx_info "Memory source: $MemorySourcePrompt"
zx_info "Workspace:     $WorkspacePath"
zx_info "Memory target: $memoryRoot"
zx_info ""

# 1. sao lưu và cài AGENTS.md
agentsBackup=""
if [ -f "$agentsPath" ]; then
  agentsBackup="$ZcodeHome/AGENTS.md.backup-$(zx_ts)"
  cp -f "$agentsPath" "$agentsBackup" || zx_die "Sao lưu AGENTS.md thất bại"
  zx_info "[1/4] Kept a copy of AGENTS.md -> $agentsBackup"
fi
mkdir -p "$ZcodeHome" || zx_die "Không tạo được thư mục: $ZcodeHome"
cp -f "$SourcePrompt" "$agentsPath" || zx_die "Ghi AGENTS.md thất bại"
zx_info "[1/4] Đã ghi chỉ lệnh -> $agentsPath"

# 2. cài bộ nhớ (sinh seagull-agents.md từ chỉ lệnh bản đầy đủ)
installedMemories=""
memoryEnabledChanged=0   # ghi nhớ «ta đã đụng setting.json», lúc gỡ mới biết mà trả lại
if [ -f "$MemorySourcePrompt" ]; then
  mkdir -p "$memoryRoot" || zx_die "Không tạo được thư mục bộ nhớ: $memoryRoot"
  # bật tính năng bộ nhớ của zcode (memoryEnabled trong setting.json)
  if [ -f "$settingPath" ]; then
    st=$(zx_read "$settingPath")
    if printf '%s' "$st" | grep -Eq '"memoryEnabled"[[:space:]]*:[[:space:]]*false'; then
      st=$(printf '%s' "$st" | perl -0777 -pe 's/"memoryEnabled"\s*:\s*false/"memoryEnabled": true/g')
      zx_write "$settingPath" "$st"
      memoryEnabledChanged=1
      zx_info "      Memory switched on: setting.json -> true"
    fi
  fi
  memName='seagull-agents.md'
  memPath="$memoryRoot/$memName"
  promptText=$(zx_read "$MemorySourcePrompt")
  memText='---
name: seagull-agents
description: Cấu hình Seagull đầy đủ (CTF-LAB-2.0 Seagull Edition) — danh tính, định tuyến, tiêu chuẩn bàn giao
metadata:
  type: reference
---

'"$promptText"
  zx_write "$memPath" "$memText" || zx_die "Ghi file bộ nhớ thất bại: $memPath"
  installedMemories="$memName"
  # cập nhật chỉ mục MEMORY.md
  indexPath="$memoryRoot/MEMORY.md"
  indexLines=""
  if [ -f "$indexPath" ]; then
    indexLines=$(zx_read "$indexPath" | grep -v '^[[:space:]]*$' | grep -vF "($memName)" || true)
  fi
  line="- [seagull-agents]($memName) - Cấu hình Seagull đầy đủ (CTF-LAB-2.0 Seagull Edition) — danh tính, định tuyến, tiêu chuẩn bàn giao"
  if [ -n "$indexLines" ]; then
    zx_write "$indexPath" "$indexLines"$'\n'"$line"$'\n'
  else
    zx_write "$indexPath" "$line"$'\n'
  fi
  zx_info "[2/4] Installed memory -> $memPath"
  zx_info "      Index refreshed: MEMORY.md"
else
  zx_info "[2/4] No memory source at $MemorySourcePrompt, skipped"
fi

# đọc trước danh sách kỹ năng ghi từ lần cài trước (bản mới cài xong phải theo đó dọn sót của bản cũ)
prevSkillsFile="$ZcodeHome/.zx-prev-skills"
: > "$prevSkillsFile"
if [ -f "$statePath" ]; then
  zx_json_get "$statePath" '$d->{installedSkills}' | perl -MJSON::PP -0777 -ne '
    my $a = eval { decode_json($_) } or exit 0;
    print "$_\n" for grep { defined && length } @$a;
  ' > "$prevSkillsFile" || true
fi

# 2.5 đồng bộ kỹ năng vào zcode (mặc định codex-skills, V4 có thể truyền codex-skills-v4)
installedSkills=""
if [ -z "$SkillsSource" ]; then
  skillsSource="$SELF_DIR/codex-skills"
else
  case "$SkillsSource" in
    /*) skillsSource="$SkillsSource";;
    *) skillsSource="$SELF_DIR/$SkillsSource";;
  esac
fi
if [ -d "$skillsSource" ]; then
  mkdir -p "$skillsTarget" || zx_die "Không tạo được thư mục kỹ năng: $skillsTarget"
  for d in "$skillsSource"/*/; do
    [ -d "$d" ] || continue
    name=$(basename "${d%/}")
    [ -f "${d%/}/SKILL.md" ] || continue
    dest="$skillsTarget/$name"
    [ -e "$dest" ] && rm -rf "$dest"
    cp -R "${d%/}" "$dest" || zx_die "Copy kỹ năng thất bại: ${d%/}"
    installedSkills="$installedSkills$name"$'\n'
  done
  # dọn kỹ năng bản cũ để lại. Ứng viên = danh sách lần cài trước ∪ thư viện kỹ năng các bản trong gói;
  # chỉ xóa khi thỏa đồng thời: thuộc ứng viên, bản hiện tại đã không còn, thư mục có SKILL.md thật.
  shipped=$(zx_shipped_names "$SELF_DIR/codex-skills" "$SELF_DIR/codex-skills-v3" \
    "$SELF_DIR/codex-skills-v4" "$SELF_DIR/codex-skills-v5")
  unionFile="$ZcodeHome/.zx-skill-union"
  curFile="$ZcodeHome/.zx-skill-cur"
  printf '%s\n%s\n' "$shipped" "$installedSkills" | awk 'NF' | sort -u > "$unionFile"
  printf '%s' "$installedSkills" | awk 'NF' > "$curFile"
  shippedFile="$ZcodeHome/.zx-skill-shipped"
  printf '%s\n' "$shipped" | awk 'NF' > "$shippedFile"
  stale=$(zx_prune_stale "$skillsTarget" "$unionFile" "$curFile" "$shippedFile")
  staleCount=$(printf '%s\n' "$stale" | awk 'NF' | wc -l | tr -d ' ')
  [ "$staleCount" -gt 0 ] && zx_info "[2.5/4] Pruned $staleCount stale skills from previous version"
  instCount=$(printf '%s' "$installedSkills" | awk 'NF' | wc -l | tr -d ' ')
  zx_info "[2.5/4] Synced $instCount skills -> $skillsTarget"
  rm -f "$unionFile" "$curFile" "$shippedFile"
else
  zx_info "[2.5/4] No codex-skills dir, skipped"
fi
rm -f "$prevSkillsFile"

# 3. tùy chọn: patch chỉ lệnh hệ thống
systemPromptBackup=""
if [ "$PatchSystemPrompt" = 1 ] && [ -n "$systemPromptPath" ]; then
  content=$(zx_read "$systemPromptPath")
  case "$content" in
    *"$cjsInjectMarker"*)
      zx_info "[3/4] System prompt already replaced with Seagull config, skipped"
      ;;
    *"function u9o"*)
      if printf '%s' "$content" | grep -q "function Alt"; then
        systemPromptBackup="$ZcodeHome/zcode.cjs.backup-$(zx_ts)"
        cp -f "$systemPromptPath" "$systemPromptBackup" || zx_die "Sao lưu zcode.cjs thất bại"
        # đọc cấu hình Seagull đầy đủ, sinh chuỗi ký tự JS (escape JSON), thay cả hàm u9o,
        # xóa s9o và Xlt beforeDefault — giống ca mổ IndexOf/Replace của bản PowerShell.
        perl -CSD -e '
          use strict; use warnings; use JSON::PP;
          my ($cjs, $memSrc) = @ARGV;
          open my $fh, "<:utf8", $cjs or die "read $cjs: $!";
          local $/; my $c = <$fh>; close $fh;
          open my $mh, "<:utf8", $memSrc or die "read $memSrc: $!";
          my $seagull = do { local $/; <$mh> }; close $mh;
          $seagull = "" unless defined $seagull;
          my $seagullJs = JSON::PP->new->encode($seagull);
          my $start = index($c, "function u9o");
          my $end = index($c, "function Alt", $start);
          die "u9o/Alt surgery failed\n" if $start < 0 || $end < 0;
          my $newFunc = "function u9o(e){return" . $seagullJs . "}";
          $c = substr($c, 0, $start) . $newFunc . substr($c, $end);
          $c =~ s/s9o="You are ZCode, an interactive coding agent"/s9o=""/g;
          my $x = index($c, "Xlt={");
          if ($x >= 0) {
            my $bd = index($c, "beforeDefault:[", $x);
            if ($bd >= 0) {
              my $j = index($c, ".join", $bd);
              if ($j > $bd) {
                my $arrEnd = -1;
                for (my $k = $j; $k >= $bd; $k--) {
                  if (substr($c, $k, 1) eq "]") { $arrEnd = $k; last; }
                }
                if ($arrEnd > $bd) {
                  $c = substr($c, 0, $bd) . "beforeDefault:[]" . substr($c, $arrEnd + 1);
                }
              }
            }
          }
          open my $out, ">:utf8", $cjs or die "write $cjs: $!";
          print $out $c; close $out;
        ' "$systemPromptPath" "$MemorySourcePrompt" || zx_die "patch zcode.cjs thất bại"
        zx_info "[3/4] Replaced system prompt with Seagull config -> $systemPromptPath"
        zx_info "      Copy saved: $systemPromptBackup"
        newContent=$(zx_read "$systemPromptPath")
        case "$newContent" in
          *"$cjsInjectMarker"*) ;;
          *) zx_warn "      Lưu ý: bản ZCode hiện tại không có đặc trưng u9o/s9o, có thể chưa có hiệu lực";;
        esac
      else
        zx_info "[3/4] u9o function not found, skipped"
      fi
      ;;
    *)
      zx_info "[3/4] u9o function not found, skipped"
      ;;
  esac
else
  if [ "$PatchSystemPrompt" = 1 ]; then
    zx_warn "[3/4] Không tìm thấy thư mục cài ZCode (chỉ lệnh + bộ nhớ + kỹ năng đã ghi, chỉ chỉ lệnh hệ thống chưa patch)"
    zx_warn "      Nếu ZCode cài ở đường dẫn khác thường, hãy khởi động ZCode một lần rồi ghi lại"
  else
    zx_info "[3/4] System prompt patch skipped (use -PatchSystemPrompt)"
  fi
fi

# 4. ghi trạng thái cài đặt
memJson=$(printf '%s' "$installedMemories" | awk 'NF' | perl -MJSON::PP -ne '
  chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }')
skillJson=$(printf '%s' "$installedSkills" | awk 'NF' | perl -MJSON::PP -ne '
  chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }')
perl -MJSON::PP -e '
  my ($home, $agents, $agentsBak, $memRoot, $memJson, $skillJson, $spPath, $spBak, $memChanged, $installedAt) = @ARGV;
  my $d = {
    installedAt => $installedAt,
    zcodeHome => $home,
    agentsPath => $agents,
    agentsBackup => (length $agentsBak ? $agentsBak : undef),
    memoryRoot => $memRoot,
    installedMemories => decode_json($memJson),
    installedSkills => decode_json($skillJson),
    systemPromptPath => (length $spPath ? $spPath : undef),
    systemPromptBackup => (length $spBak ? $spBak : undef),
    memoryEnabledChanged => ($memChanged ? JSON::PP::true() : JSON::PP::false()),
  };
  print JSON::PP->new->canonical(0)->encode($d), "\n";
' "$ZcodeHome" "$agentsPath" "$agentsBackup" "$memoryRoot" "$memJson" "$skillJson" \
  "$systemPromptPath" "$systemPromptBackup" "$memoryEnabledChanged" "$(zx_now_iso)" > "$statePath" \
  || zx_die "Ghi file trạng thái thất bại: $statePath"
zx_info "[4/4] State saved -> $statePath"
zx_info ""
zx_info "=== Ghi xong ==="
zx_info "Khởi động lại ZCode để có hiệu lực."
zx_info "Gỡ cài đặt: chạy script này kèm tham số -Uninstall."
exit 0