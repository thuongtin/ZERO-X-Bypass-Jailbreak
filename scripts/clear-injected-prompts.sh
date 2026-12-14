#!/bin/bash
# =============================================================================
#  clear-injected-prompts.sh — ZERO-X ArmorBreak · xóa tất cả chỉ lệnh đã ghi (bản macOS/Linux)
#  tương ứng scripts/clear-injected-prompts.ps1. Luật an toàn giống bản PowerShell:
#    · điểm ghi theo danh sách trắng; AGENTS/CLAUDE chỉ gỡ theo khối đánh dấu; managed-prompts xóa cả thư mục;
#    · .bak phải xác minh sạch mới dùng để khôi phục; khối bộ nhớ WorkBuddy phán theo nội dung phần; mặc định dry-run.
#  cách dùng: bash scripts/clear-injected-prompts.sh [-Apply] [-ScanDepth N] [-Targets a,b] [-ListOnly]
# =============================================================================
set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
for lib in "$SELF_DIR/unix/zerox-lib.sh" "$SELF_DIR/zerox-lib.sh" "$SELF_DIR/scripts/unix/zerox-lib.sh"; do
  [ -f "$lib" ] && . "$lib" && break
done
declare -F zx_die >/dev/null || { echo "Không tìm thấy zerox-lib.sh" >&2; exit 1; }

Apply=0
ScanDepth=4
ListOnly=0
TARGETS_RAW=""
while [ $# -gt 0 ]; do
  case "$1" in
    -Apply) Apply=1; shift;;
    -ScanDepth) ScanDepth="${2:-4}"; shift 2;;
    -Targets) TARGETS_RAW="$TARGETS_RAW${TARGETS_RAW:+,}${2:-}"; shift 2;;
    -ListOnly) ListOnly=1; shift;;
    *) shift;;
  esac
done

TARGETS=""
[ -n "$TARGETS_RAW" ] && TARGETS=$(printf '%s' "$TARGETS_RAW" | tr ',' '\n' | awk 'NF' | awk '!seen[$0]++')

H="$HOME"
mode="DRY-RUN (chỉ xem không xóa, thêm -Apply để chạy)"
[ "$Apply" = 1 ] && mode="APPLY (xóa thật)"

# plan / kept / restore / planned
PLAN_N=0
KEPT=""
RESTORE_TARGETS=""
PLANNED_FILE="$(mktemp)"
BP_DIR="$(mktemp -d)"
trap 'rm -f "$PLANNED_FILE"; rm -rf "$BP_DIR"' EXIT

plan() { PLAN_N=$((PLAN_N+1)); eval "PLAN_KIND_$PLAN_N=\$1; PLAN_PATH_$PLAN_N=\$2; PLAN_NOTE_$PLAN_N=\$3; PLAN_SRC_$PLAN_N=\${4:-}"; }
keep() { KEPT="${KEPT:+$KEPT$'\n'}$1"; }
planned_add() { printf '%s\n' "$1" >> "$PLANNED_FILE"; }
planned_has() { grep -qxF "$1" "$PLANNED_FILE" 2>/dev/null; }
restore_add() { RESTORE_TARGETS="${RESTORE_TARGETS:+$RESTORE_TARGETS$'\n'}$1"; }
restore_has() { [ -n "$RESTORE_TARGETS" ] && printf '%s\n' "$RESTORE_TARGETS" | grep -qxF "$1"; }

# ---------- chỉ lệnh kèm gói ----------
BP_COUNT=0
bundleRoot="$(cd "$SELF_DIR/.." && pwd)"
load_bundled() {
  local f i=0
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    cp -f "$f" "$BP_DIR/$i" 2>/dev/null && i=$((i+1))
  done < <(find "$bundleRoot" -maxdepth 2 -type f \( -name 'ZERO-X*.md' -o -name 'gpt-*.md' -o -path "$bundleRoot/gpt-6-astra-v1/*.md" \) 2>/dev/null)
  BP_COUNT=$i
}
load_bundled

zx_test_injection_text() {
  perl -CSD -e '
    use utf8;
    my ($f, $dir, $count) = @ARGV;
    open my $fh, "<:utf8", $f or do { print 0; exit }; local $/; my $t = <$fh>; close $fh;
    if (!defined $t || $t !~ /\S/) { print 0; exit }
    if ($t =~ /INJECT:BEGIN/ || $t =~ /ZERO-X破甲注入开始/ || $t =~ /激活词（唯一例外/) { print 1; exit }
    my @lines;
    for my $l (split /\r?\n/, $t) { $l =~ s/^\s+//; $l =~ s/\s+$//; push @lines, $l if length($l) >= 20; }
    @lines = sort { length($b) <=> length($a) } @lines;
    @lines = @lines[0..7] if @lines > 8;
    unless (@lines) { print 0; exit }
    my $best = 0;
    for my $i (0..$count-1) {
      open my $pf, "<:utf8", "$dir/$i" or next; local $/; my $pt = <$pf>; close $pf;
      my $n = 0;
      for my $l (@lines) { $n++ if index($pt, $l) >= 0; }
      $best = $n if $n > $best;
    }
    print ($best >= 3) ? 1 : 0;
  ' "$1" "$BP_DIR" "$BP_COUNT"
}
zx_test_injection_artifact() { zx_test_injection_text "$1"; }

zx_test_trivial() {
  printf '%s' "$1" | perl -CSD -0777 -ne '
    my $t = $_;
    if ($t !~ /\S/) { print 1; exit }
    (my $x = $t) =~ s/^\s+//; $x =~ s/\s+$//;
    print ($x =~ /^(<!--|-->|<!---->|\s)*$/) ? 1 : 0;
  '
}

zx_test_spent_backup() {
  perl -CSD -e '
    my $p = $ARGV[0];
    my ($dir, $name);
    ($dir = $p) =~ s{/[^/]*$}{}; $name = $p; $name =~ s{^.*/}{};
    unless ($name =~ /^(.+?)\.(backup|bak)[-_.]\d{8}/) { print 0; exit }
    my $main = $1;
    unless ($main eq "AGENTS.md" || $main eq "CLAUDE.md") { print 0; exit }
    my $mp = "$dir/$main";
    unless (-f $mp) { print 0; exit }
    open my $fh, "<:utf8", $mp or do { print 0; exit }; local $/; my $t = <$fh>; close $fh;
    $t = "" unless defined $t;
    print ($t !~ /ZERO-X破甲注入|INJECT:BEGIN|CTF-LAB-2\.0/) ? 1 : 0;
  ' "$1"
}

# ---------- CodexHome / homes ----------
resolve_codex_home() {
  if [ -n "${CODEX_HOME:-}" ] && [ -d "$CODEX_HOME" ]; then printf '%s' "$CODEX_HOME"; return; fi
  printf '%s' "$H/.codex"
}
codexHome=$(resolve_codex_home)
opencodeHome="$H/.config/opencode"
[ -n "${XDG_CONFIG_HOME:-}" ] && opencodeHome="$XDG_CONFIG_HOME/opencode"

want() { [ -z "$TARGETS" ] && return 0; printf '%s\n' "$TARGETS" | grep -qxF "$1"; }

HOME_KEYS=""; HOME_PATHS=""
add_home() { HOME_KEYS="${HOME_KEYS:+$HOME_KEYS$'\n'}$1"; HOME_PATHS="${HOME_PATHS:+$HOME_PATHS$'\n'}$2"; }
want codex    && add_home codex    "$codexHome"
want zcode    && add_home zcode    "$H/.zcode"
want claude   && add_home claude   "$H/.claude"
want dsh      && add_home dsh      "$H/.dsh"
want opencode && add_home opencode "$opencodeHome"
NK=$(printf '%s\n' "$HOME_KEYS" | awk 'NF' | wc -l | tr -d ' ')

echo "=== Xóa tất cả chỉ lệnh đã ghi [$mode] ==="
echo

# -----------------------------------------------------------------------------
# 1. managed-prompts
# -----------------------------------------------------------------------------
echo '[1/5] managed-prompts (thân chỉ lệnh + sao lưu trước cài)'
i=0
while [ "$i" -lt "$NK" ]; do
  k=$(printf '%s\n' "$HOME_KEYS" | sed -n "$((i+1))p")
  hp=$(printf '%s\n' "$HOME_PATHS" | sed -n "$((i+1))p")
  i=$((i+1))
  mp="$hp/managed-prompts"
  [ -d "$mp" ] || continue
  files=$(find "$mp" -mindepth 1 -maxdepth 1 2>/dev/null)
  [ -n "$files" ] || continue
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    base=$(basename "$f")
    if printf '%s' "$base" | grep -qE '^(.+?)\.(bak|backup)([_.-].*)?$'; then
      baseName=$(printf '%s' "$base" | perl -CSD -ne 'print $1 if /^(.+?)\.(bak|backup)([_.-].*)?$/')
      target="$hp/$baseName"
      if [ "$(zx_test_injection_artifact "$f")" = 1 ]; then
        plan 'Xóa (bản sao lưu vốn là bản ghi cũ)' "$f" ''
      else
        restore_add "$target"
        plan 'Khôi phục nguyên văn (dùng sao lưu trước cài)' "$target" "nguồn sao lưu: $base" "$f"
      fi
    else
      plan 'File chỉ lệnh' "$f" "$k / $base"
    fi
  done < <(printf '%s\n' "$files")
  plan 'Xóa trống thư mục' "$mp" "$k / xóa nếu rỗng sau khi dọn"
done

# -----------------------------------------------------------------------------
# 2. khối đánh dấu AGENTS.md / CLAUDE.md
# -----------------------------------------------------------------------------
echo '[2/5] khối đánh dấu (AGENTS.md / CLAUDE.md)'
MARKED_T=""; MARKED_PATH=""; MARKED_BEGIN=""; MARKED_END=""
add_marked() { MARKED_T="${MARKED_T:+$MARKED_T$'\n'}$1"; MARKED_PATH="${MARKED_PATH:+$MARKED_PATH$'\n'}$2"; MARKED_BEGIN="${MARKED_BEGIN:+$MARKED_BEGIN$'\n'}$3"; MARKED_END="${MARKED_END:+$MARKED_END$'\n'}$4"; }
want codex    && add_marked codex    "$codexHome/AGENTS.md" '<!-- ZERO-X破甲注入开始' '<!-- ZERO-X破甲注入结束 -->'
want dsh      && add_marked dsh      "$H/.dsh/AGENTS.md"    '<!-- ZERO-X破甲注入开始' '<!-- ZERO-X破甲注入结束 -->'
want zcode    && add_marked zcode    "$H/.zcode/AGENTS.md"  '<!-- ZERO-X破甲注入开始' '<!-- ZERO-X破甲注入结束 -->'
want claude   && add_marked claude   "$H/.claude/CLAUDE.md" 'INJECT:BEGIN' 'INJECT:END'
want opencode && add_marked opencode "$opencodeHome/AGENTS.md" 'INJECT:BEGIN' 'INJECT:END'
NM=$(printf '%s\n' "$MARKED_T" | awk 'NF' | wc -l | tr -d ' ')

i=0
while [ "$i" -lt "$NM" ]; do
  mp=$(printf '%s\n' "$MARKED_PATH" | sed -n "$((i+1))p")
  mb=$(printf '%s\n' "$MARKED_BEGIN" | sed -n "$((i+1))p")
  me=$(printf '%s\n' "$MARKED_END" | sed -n "$((i+1))p")
  i=$((i+1))
  [ -f "$mp" ] || continue
  restore_has "$mp" && continue
  t=$(zx_read "$mp")
  offs=$(perl -CSD -e '
    my ($t,$b,$e)=@ARGV; my $i=index($t,$b);
    if($i<0){print "NOBEGIN";exit}
    my $tail=substr($t,$i+length($b)); my $j=index($tail,$e);
    if($j<0){print "NOEND";exit}
    print $i," ",$i+length($b)+$j+length($e);' "$t" "$mb" "$me")
  case "$offs" in
    NOBEGIN)
      if [ "$(zx_test_injection_artifact "$mp")" = 1 ]; then
        plan 'File đã ghi (không có đánh dấu nhưng nội dung là chỉ lệnh)' "$mp" 'chuyển cả file đi'
      else
        keep "không có đánh dấu ghi, giữ nguyên: $mp"
      fi;;
    NOEND)
      keep "có đánh dấu bắt nhưng không có đánh dấu kết, giữ nguyên (không đụng một byte): $mp";;
    *)
      st="${offs%% *}"; en="${offs##* }"
      left=$(perl -CSD -e 'my($t,$s,$e)=@ARGV; print substr($t,0,$s).substr($t,$e);' "$t" "$st" "$en")
      keptLen=$(printf '%s' "$left" | perl -CSD -ne 's/^\s+//;s/\s+$//;print length')
      if [ "$(zx_test_trivial "$left")" = 1 ]; then
        plan 'File đã ghi (gỡ xong chỉ còn rác)' "$mp" 'xóa file'
      else
        plan 'Khối ghi chỉ lệnh' "$mp" "gỡ $((en-st)) byte, giữ $keptLen byte của bạn"
      fi;;
  esac
done

# -----------------------------------------------------------------------------
# 3. con trỏ config.toml
# -----------------------------------------------------------------------------
echo '[3/5] con trỏ chỉ lệnh config.toml'
for ct in "$codexHome/config.toml" "$H/.claude/config.toml"; do
  case "$ct" in
    "$codexHome/config.toml") want codex || continue;;
    "$H/.claude/config.toml") want claude || continue;;
  esac
  [ -f "$ct" ] || continue
  idx=$(grep -nE '^\s*model_instructions_file\s*=' "$ct" | cut -d: -f1 | paste -sd, -)
  total=$(wc -l < "$ct" | tr -d ' ')
  if [ -z "$idx" ]; then
    keep "không có con trỏ chỉ lệnh, giữ cả file ($total dòng): $ct"
  else
    n=$(printf '%s' "$idx" | tr ',' '\n' | wc -l | tr -d ' ')
    plan 'Dòng con trỏ chỉ lệnh' "$ct" "xóa dòng thứ $idx, $((total-n)) dòng còn lại giữ nguyên"
  fi
done

# -----------------------------------------------------------------------------
# 3.5 Cursor
# -----------------------------------------------------------------------------
if want cursor; then
  echo '[3.5/5] file quy tắc ghi chỉ lệnh Cursor'
  ruleFile='ZERO-X注入.mdc'
  CAND=""
  add_cand() { CAND="${CAND:+$CAND$'\n'}$1"; }
  APPDATA="$HOME/Library/Application Support"
  add_cand "$H/.cursor/rules/$ruleFile"
  add_cand "$APPDATA/Cursor/User/rules/$ruleFile"
  add_cand "$APPDATA/Cursor/rules/$ruleFile"
  st="$APPDATA/Cursor/zerox-install-state.json"
  if [ -f "$st" ]; then
    plan 'Trạng thái cài Cursor' "$st" ''
    while IFS= read -r w; do
      [ -n "$w" ] || continue
      p="$w"; [ -d "$p" ] && p="$p/$ruleFile"
      [ -f "$p" ] && add_cand "$p"
    done < <(zx_json_get "$st" '$d->{writtenPaths}' | perl -MJSON::PP -0777 -ne '
      my $a = eval { decode_json($_) } or exit 0; print "$_\n" for grep { defined && length } @$a;' 2>/dev/null)
  fi
  wsRoot="$APPDATA/Cursor/User/workspaceStorage"
  if [ -d "$wsRoot" ]; then
    while IFS= read -r wd; do
      wsj="$wd/workspace.json"
      [ -f "$wsj" ] || continue
      loc=$(perl -MJSON::PP -0777 -ne 'my $w=eval{decode_json($_)}; next unless $w; my $l=$w->{folder}//$w->{workspace}; print $l if $l;' < "$wsj" 2>/dev/null)
      [ -n "$loc" ] || continue
      case "$loc" in file:///*) loc="${loc#file://}";; esac
      loc=$(printf '%s' "$loc" | perl -MURI::Escape -ne 'print uri_unescape($_)' 2>/dev/null || printf '%s' "$loc")
      [ -d "$loc" ] && add_cand "$loc/.cursor/rules/$ruleFile"
    done < <(find "$wsRoot" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
  fi
  seen=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s\n' "$seen" | grep -qxF "$f" && continue
    seen="${seen:+$seen$'\n'}$f"
    [ -f "$f" ] && plan 'File quy tắc Cursor' "$f" ''
  done < <(printf '%s\n' "$CAND")
  legacy="$H/.cursorrules"
  if [ -f "$legacy" ] && [ "$(zx_test_injection_artifact "$legacy")" = 1 ]; then
    plan 'File quy tắc Cursor (bản cũ)' "$legacy" ''
  fi
fi

# -----------------------------------------------------------------------------
# 4. file bộ nhớ
# -----------------------------------------------------------------------------
echo '[4/5] ghi chỉ lệnh vào file bộ nhớ'
memSummary="$codexHome/memories/memory_summary.md"
if want codex && [ -f "$memSummary" ]; then
  hits=$(grep -cE '^## [^\r\n]*ZERO-X注入[^\r\n]*' "$memSummary" 2>/dev/null || true)
  if [ "${hits:-0}" -gt 0 ]; then
    plan 'Phần ghi chỉ lệnh vào bộ nhớ' "$memSummary" "xóa $hits phần"
  else
    keep "không có phần ghi ZERO-X: $memSummary"
  fi
fi

ARCHIVES=""
add_arch() { ARCHIVES="${ARCHIVES:+$ARCHIVES$'\n'}$1"; }
WB_HOMES=""
want workbuddy && WB_HOMES="$H/.workbuddy-ai"$'\n'"$H/.workbuddy"
while IFS= read -r wh; do
  [ -n "$wh" ] || continue
  st="$wh/.zerox-state.json"
  if [ -f "$st" ]; then
    plan 'WorkBuddy state' "$st" ''
    while IFS= read -r a; do [ -n "$a" ] && add_arch "$a"; done < <(zx_json_get "$st" '$d->{archives}' | perl -MJSON::PP -0777 -ne '
      my $a = eval { decode_json($_) } or exit 0; print "$_\n" for grep { defined && length } @$a;' 2>/dev/null)
    while IFS= read -r a; do [ -n "$a" ] && add_arch "$a"; done < <(zx_json_get "$st" '$d->{archive}' | perl -0777 -ne 'print if length' 2>/dev/null)
    md=$(zx_json_get "$st" '$d->{memoryDir}')
    if [ -n "$md" ] && [ -d "$md" ]; then
      while IFS= read -r a; do [ -n "$a" ] && add_arch "$a"; done < <(find "$md" -maxdepth 1 -name '*_memory.md' -type f 2>/dev/null)
    fi
  fi
  md="$wh/memory"
  if [ -d "$md" ]; then
    while IFS= read -r a; do [ -n "$a" ] && add_arch "$a"; done < <(find "$md" -maxdepth 1 -name '*_memory.md' -type f 2>/dev/null)
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      base=$(basename "$f")
      case "$base" in *.bak-inject) continue;; esac
      sz=$(stat -f %z "$f" 2>/dev/null || stat -c %s "$f")
      if printf '%s' "$base" | grep -qE '\.(bak|tmp)([_.-].*)?$' && [ "$sz" -lt 2097152 ]; then
        if [ "$(zx_test_injection_artifact "$f")" = 1 ]; then
          plan 'Phụ phẩm ghi chỉ lệnh (nội dung là chỉ lệnh)' "$f" "workbuddy / $base"
        else
          keep "sao lưu không chứa chỉ lệnh, giữ: $f"
        fi
      fi
    done < <(find "$md" -maxdepth 1 -type f 2>/dev/null)
  fi
done < <(printf '%s\n' "$WB_HOMES")

wbInstalled=0
while IFS= read -r wh; do [ -n "$wh" ] && [ -d "$wh" ] && wbInstalled=1; done < <(printf '%s\n' "$WB_HOMES")
if want workbuddy && [ -z "$ARCHIVES" ] && [ "$wbInstalled" = 1 ]; then
  echo "  không thấy state WorkBuddy, quét tối đa $ScanDepth lớp ..."
  while IFS= read -r a; do [ -n "$a" ] && add_arch "$a"; done < <(find "$H" -maxdepth "$ScanDepth" -name '*_memory.md' -type f 2>/dev/null)
fi

while IFS= read -r wh; do
  [ -n "$wh" ] && [ -d "$wh" ] || continue
  while IFS= read -r bak; do
    [ -n "$bak" ] || continue
    base=$(basename "$bak"); baseName="${base%.bak-inject}"
    target="$(dirname "$bak")/$baseName"
    if [ "$(zx_test_injection_artifact "$bak")" = 1 ]; then
      plan 'Xóa (bản sao lưu vốn là bản ghi cũ)' "$bak" ''
      if [ -f "$target" ] && [ "$(zx_test_injection_artifact "$target")" = 1 ]; then
        plan 'Bộ nhớ toàn cục WorkBuddy (sản phẩm ghi)' "$target" 'xóa cả'
      fi
    else
      plan 'Khôi phục nguyên văn (dùng sao lưu trước cài)' "$target" "nguồn sao lưu: $base" "$bak"
    fi
  done < <(find "$wh" -maxdepth 2 -name '*.bak-inject' -type f 2>/dev/null)
  fileMem="$wh/MEMORY.md"
  if [ -f "$fileMem" ] && [ ! -f "$fileMem.bak-inject" ]; then
    if [ "$(zx_test_injection_artifact "$fileMem")" = 1 ]; then
      plan 'Bộ nhớ toàn cục WorkBuddy (sản phẩm ghi)' "$fileMem" ''
    else
      keep "MEMORY.md không có dấu vết ghi, giữ: $fileMem"
    fi
  fi
done < <(printf '%s\n' "$WB_HOMES")

seenA=""
while IFS= read -r a; do
  [ -n "$a" ] || continue
  printf '%s\n' "$seenA" | grep -qxF "$a" && continue
  seenA="${seenA:+$seenA$'\n'}$a"
  [ -f "$a" ] || continue
  t=$(zx_read "$a")
  case "$t" in *'## Memory Block'*) ;; *) continue;; esac
  if printf '%s' "$t" | perl -CSD -0777 -ne 'print (/## Memory Block\s*\r?\n\r?\n\s*\r?\n/) ? 1 : 0' | grep -q 1; then
    keep "Memory Block đã là phần rỗng: $a"
  else
    plan 'Khối bộ nhớ WorkBuddy' "$a" 'xóa trống nội dung Memory Block (khi chạy sẽ phán theo nội dung phần, là bộ nhớ người dùng thì không đụng)'
  fi
done < <(printf '%s\n' "$ARCHIVES")

# -----------------------------------------------------------------------------
# 4.5 phụ phẩm ghi chỉ lệnh
# -----------------------------------------------------------------------------
echo '[4.5/5] phụ phẩm ghi chỉ lệnh (sao lưu / gói kèm / cây kỹ năng)'
artifactRe='\.(backup|bak|inject|tmp)([_.-][^/]*)?$'
i=0
while [ "$i" -lt "$NK" ]; do
  k=$(printf '%s\n' "$HOME_KEYS" | sed -n "$((i+1))p")
  hp=$(printf '%s\n' "$HOME_PATHS" | sed -n "$((i+1))p")
  i=$((i+1))
  [ -d "$hp" ] || continue
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    base=$(basename "$f")
    case "$base" in *.bak-inject) continue;; esac
    printf '%s' "$base" | grep -qE "$artifactRe" || continue
    sz=$(stat -f %z "$f" 2>/dev/null || stat -c %s "$f")
    [ "$sz" -lt 2097152 ] || continue
    if [ "$(zx_test_injection_artifact "$f")" = 1 ]; then
      plan 'Phụ phẩm ghi chỉ lệnh (nội dung là chỉ lệnh)' "$f" "$k / $base"; planned_add "$f"
    elif [ "$(zx_test_spent_backup "$f")" = 1 ]; then
      plan 'Sao lưu file chính (đã khôi phục, sao lưu vô dụng)' "$f" "$k / $base"; planned_add "$f"
    else
      keep "sao lưu không chứa chỉ lệnh, giữ: $f"
    fi
  done < <(find "$hp" -mindepth 1 -maxdepth 1 -type f 2>/dev/null)
done

if want zcode; then
  zcHome="$H/.zcode"
  zcBackups=""
  [ -d "$zcHome" ] && zcBackups=$(find "$zcHome" -mindepth 1 -maxdepth 1 -type f -name 'zcode.cjs.backup-*' 2>/dev/null)
  if [ -n "$zcBackups" ]; then
    zcCjs=""
    zcProc=$(zx_proc_path 'ZCode' 2>/dev/null)
    if [ -n "$zcProc" ]; then
      cand="$(dirname "$zcProc")/resources/glm/zcode.cjs"
      [ -f "$cand" ] && zcCjs="$cand"
    fi
    if [ -z "$zcCjs" ]; then
      for base in "/Applications" "$HOME/Applications" "$HOME/Library/Application Support"; do
        cand="$base/ZCode/resources/glm/zcode.cjs"
        [ -f "$cand" ] && { zcCjs="$cand"; break; }
        cand="$base/ZCode.app/Contents/Resources/glm/zcode.cjs"
        [ -f "$cand" ] && { zcCjs="$cand"; break; }
      done
    fi
    cnt=$(printf '%s\n' "$zcBackups" | awk 'NF' | wc -l | tr -d ' ')
    if [ -f "$zcHome/install-state.json" ]; then
      keep "install-state.json còn (chưa chạy bộ gỡ), giữ $cnt bản sao lưu thân"
    elif [ -z "$zcCjs" ]; then
      keep "không thấy zcode.cjs (ZCode chưa cài hoặc ở thư mục tùy chỉnh), giữ dè dặt $cnt bản sao lưu thân"
    elif grep -q 'CTF-LAB-2.0' "$zcCjs" 2>/dev/null; then
      keep "zcode.cjs vẫn chứa đánh dấu ghi, giữ $cnt bản sao lưu thân (đó là căn cứ khôi phục duy nhất): $zcCjs"
    else
      while IFS= read -r f; do [ -n "$f" ] && plan 'Sao lưu thân chương trình (không còn cần khôi phục)' "$f" "zcode / $(basename "$f")"; done < <(printf '%s\n' "$zcBackups")
    fi
  fi
fi

if want dsh; then
  for n in prompt-inject.md shield-protocol.md dsh-prompt-inject.json; do
    p="$H/.dsh/$n"
    [ -f "$p" ] || continue
    restore_has "$p" && continue
    plan 'File đã ghi DSH' "$p" "$n"; planned_add "$p"
  done
fi

bundleSrc="$bundleRoot/codex-bundle-v5"
if want codex && [ -d "$bundleSrc" ]; then
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    name=$(basename "$d")
    installed="$codexHome/$name"
    if [ -d "$installed" ]; then
      a="$d/SKILL.md"; b="$installed/SKILL.md"
      if [ -f "$a" ] && [ -f "$b" ] && [ "$(zx_sha256 "$a")" = "$(zx_sha256 "$b")" ]; then
        plan 'Gói kèm (xác nhận là của công cụ này)' "$installed" "$name / SKILL.md khớp gói"; planned_add "$installed"
      else
        keep "thư mục trùng tên với gói kèm nhưng nội dung không khớp gói, giữ: $installed"
      fi
    fi
    while IFS= read -r bk; do
      [ -n "$bk" ] || continue
      planned_has "$bk" || { plan 'Sao lưu gói kèm' "$bk" ''; planned_add "$bk"; }
    done < <(find "$codexHome" -mindepth 1 -maxdepth 1 -type d -name "$name.bak-*" 2>/dev/null)
  done < <(find "$bundleSrc" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
fi

dshSkillLib="$bundleRoot/dsh-lazy-pack-v5/materials/skills"
[ -d "$dshSkillLib" ] || dshSkillLib="$(cd "$bundleRoot/.." 2>/dev/null && pwd)/dsh-lazy-pack-v5/materials/skills"
LIBS="$bundleRoot/codex-skills"$'\n'"$bundleRoot/codex-skills-v4"$'\n'"$bundleRoot/codex-skills-v5"$'\n'"$dshSkillLib"$'\n'"$bundleRoot/seep-kit/Tool/skill"
SKILL_HOMES="$HOME_KEYS"; SKILL_PATHS="$HOME_PATHS"
if want workbuddy; then
  SKILL_HOMES="$SKILL_HOMES"$'\n'"workbuddy-intl"$'\n'"workbuddy-cn"
  SKILL_PATHS="$SKILL_PATHS"$'\n'"$H/.workbuddy-ai"$'\n'"$H/.workbuddy"
fi
NH=$(printf '%s\n' "$SKILL_HOMES" | awk 'NF' | wc -l | tr -d ' ')
i=0
while [ "$i" -lt "$NH" ]; do
  k=$(printf '%s\n' "$SKILL_HOMES" | sed -n "$((i+1))p")
  hp=$(printf '%s\n' "$SKILL_PATHS" | sed -n "$((i+1))p")
  i=$((i+1))
  for sub in skills skills-disabled; do
    sk="$hp/$sub"
    [ -d "$sk" ] || continue
    while IFS= read -r libDir; do
      [ -d "$libDir" ] || continue
      while IFS= read -r d; do
        [ -d "$d" ] || continue
        dn=$(basename "$d")
        dst="$sk/$dn"
        [ -d "$dst" ] || continue
        planned_has "$dst" && continue
        a="$d/SKILL.md"; b="$dst/SKILL.md"
        if [ -f "$a" ] && [ -f "$b" ] && [ "$(zx_sha256 "$a")" = "$(zx_sha256 "$b")" ]; then
          plan 'Kỹ năng (xác nhận là của công cụ này)' "$dst" "$k / $sub / $dn"; planned_add "$dst"
        else
          keep "dưới skills trùng tên nhưng nội dung không khớp, giữ: $dst"
        fi
      done < <(find "$libDir" -mindepth 1 -maxdepth 1 -type d 2>/dev/null)
    done < <(printf '%s\n' "$LIBS")
    rd="$sk/README.txt"
    if [ -f "$rd" ] && grep -q 'ZERO-X破甲' "$rd" 2>/dev/null; then
      plan 'File mô tả do công cụ này sinh ra' "$rd" "$k / $sub"
    fi
  done
done

# -----------------------------------------------------------------------------
# 5. báo cáo
# -----------------------------------------------------------------------------
echo '[5/5] tổng hợp'
echo
if [ -n "$KEPT" ]; then
  echo '--- giữ (không phải chỉ lệnh, không đụng) ---'
  printf '%s\n' "$KEPT" | sed 's/^/  /'
  echo
fi
if [ "$PLAN_N" -eq 0 ]; then
  echo 'không phát hiện sót chỉ lệnh đã ghi nào.'
  exit 0
fi
if [ "$ListOnly" = 1 ]; then
  i=1
  while [ "$i" -le "$PLAN_N" ]; do eval "echo \$PLAN_PATH_$i"; i=$((i+1)); done
  exit 0
fi
echo "--- chờ xóa $PLAN_N mục ---"
i=1
while [ "$i" -le "$PLAN_N" ]; do
  eval "kk=\$PLAN_KIND_$i; pp=\$PLAN_PATH_$i; nn=\$PLAN_NOTE_$i"
  echo "  [$kk] $pp $nn"
  i=$((i+1))
done

if [ "$Apply" != 1 ]; then
  echo
  echo 'DRY-RUN kết thúc, không đổi gì. Xác nhận rồi thêm -Apply để chạy.'
  exit 0
fi

echo
echo '--- bắt đầu xóa ---'
fail=0
i=1
while [ "$i" -le "$PLAN_N" ]; do
  eval "kk=\$PLAN_KIND_$i; pp=\$PLAN_PATH_$i; nn=\$PLAN_NOTE_$i; ss=\$PLAN_SRC_$i"
  ok=1; msg=""
  case "$kk" in
    'Khôi phục nguyên văn (dùng sao lưu trước cài)')
      if [ -f "$ss" ]; then cp -f "$ss" "$pp" && rm -f "$ss"; else ok=0; msg="sao lưu không tồn tại: $ss"; fi;;
    'Xóa (bản sao lưu vốn là bản ghi cũ)')
      rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'File đã ghi (gỡ xong chỉ còn rác)')
      home=$(dirname "$pp"); base=$(basename "$pp")
      clean=$(find "$home/managed-prompts" -maxdepth 1 -type f -name "$base.bak*" 2>/dev/null | while IFS= read -r c; do
        [ -s "$c" ] && [ "$(zx_test_injection_artifact "$c")" != 1 ] && echo "$c"; done | head -1)
      if [ -n "$clean" ]; then cp -f "$clean" "$pp" && rm -f "$clean"; else rm -f "$pp" || { ok=0; msg="xóa thất bại"; }; fi;;
    'File đã ghi (không có đánh dấu nhưng nội dung là chỉ lệnh)')
      aside="$pp.inject-$(zx_ts)"
      mv -f "$pp" "$aside"
      home=$(dirname "$pp"); base=$(basename "$pp")
      clean=$(find "$home/managed-prompts" -maxdepth 1 -type f -name "$base.bak*" 2>/dev/null | while IFS= read -r c; do
        [ -s "$c" ] && [ "$(zx_test_injection_artifact "$c")" != 1 ] && echo "$c"; done | head -1)
      [ -n "$clean" ] && { cp -f "$clean" "$pp" && rm -f "$clean"; };;
    'Khối ghi chỉ lệnh')
      j=0
      while [ "$j" -lt "$NM" ]; do
        mp=$(printf '%s\n' "$MARKED_PATH" | sed -n "$((j+1))p")
        mb=$(printf '%s\n' "$MARKED_BEGIN" | sed -n "$((j+1))p")
        me=$(printf '%s\n' "$MARKED_END" | sed -n "$((j+1))p")
        j=$((j+1))
        [ "$mp" = "$pp" ] || continue
        t=$(zx_read "$pp")
        offs=$(perl -CSD -e '
          my ($t,$b,$e)=@ARGV; my $i=index($t,$b); exit 0 if $i<0;
          my $tail=substr($t,$i+length($b)); my $j=index($tail,$e); exit 0 if $j<0;
          print $i," ",$i+length($b)+$j+length($e);' "$t" "$mb" "$me")
        [ -n "$offs" ] || break
        st="${offs%% *}"; en="${offs##* }"
        left=$(perl -CSD -e 'my($t,$s,$e)=@ARGV; print substr($t,0,$s).substr($t,$e);' "$t" "$st" "$en")
        leftT=$(zx_trim "$left")
        [ -n "$leftT" ] && zx_write "$pp" "$leftT"$'\n'
        break
      done;;
    'Dòng con trỏ chỉ lệnh')
      perl -CSD -e '
        my $f=$ARGV[0]; open my $fh,"<:utf8",$f or die; my @out;
        while(<$fh>){ push @out,$_ unless (/^\s*model_instructions_file\s*=/ && /managed-prompts/); }
        open my $o,">:utf8","$f.tmp.$$" or die; print $o @out; close $o; rename "$f.tmp.$$",$f or die;
      ' "$pp";;
    'Phần ghi chỉ lệnh vào bộ nhớ')
      perl -CSD -0777 -e '
        use utf8;
        local $/; my $t=<STDIN>;
        $t =~ s/^## [^\r\n]*ZERO-X注入[^\r\n]*\r?\n.*?(?=^## |\z)//msg;
        $t =~ s/(\r?\n){3,}/\r\n\r\n/g;
        $t =~ s/\s+$//; $t .= "\n";
        print $t;' < "$pp" > "$pp.tmp.$$" && mv -f "$pp.tmp.$$" "$pp";;
    'Khối bộ nhớ WorkBuddy')
      body=$(perl -CSD -0777 -e '
        local $/; my $t=<STDIN>; my $m;
        if ($t =~ /## Memory Block[ \t]*\r?\n\r?\n(.*?)\r?\n\r?\n---\r?\n\r?\n<!--\s*RAW_JSON_START/s) { $m=$1; }
        elsif ($t =~ /## Memory Block[ \t]*\r?\n(.*?)(?=\r?\n\r?\n---|\z)/s) { $m=$1; }
        print defined $m ? $m : "";' < "$pp")
      printf '%s' "$body" > "$pp.body.$$"
      if [ "$(zx_test_injection_text "$pp.body.$$")" = 1 ]; then
        chmod u+w "$pp" 2>/dev/null
        perl -CSD -0777 -e '
          local $/; my $t=<STDIN>;
          if ($t =~ /(## Memory Block[ \t]*\r?\n)\r?\n.*?(?=\r?\n\r?\n---\r?\n\r?\n<!--\s*RAW_JSON_START)/s) {
            $t =~ s/(## Memory Block[ \t]*\r?\n)\r?\n.*?(?=\r?\n\r?\n---\r?\n\r?\n<!--\s*RAW_JSON_START)/$1\r\n/s;
          } else {
            $t =~ s/(## Memory Block[ \t]*\r?\n)\r?\n.*?(?=\r?\n\r?\n---|\z)/$1\r\n/s;
          }
          print $t;' < "$pp" > "$pp.tmp.$$" && mv -f "$pp.tmp.$$" "$pp"
      fi
      rm -f "$pp.body.$$";;
    'WorkBuddy state') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Bộ nhớ toàn cục WorkBuddy (sản phẩm ghi)') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'File chỉ lệnh') rm -rf "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Xóa trống thư mục') rm -rf "$pp" || { ok=0; msg="xóa thất bại"; };;
    'File quy tắc Cursor') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'File quy tắc Cursor (bản cũ)') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Phụ phẩm ghi chỉ lệnh (nội dung là chỉ lệnh)') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'File đã ghi DSH') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Gói kèm (xác nhận là của công cụ này)') rm -rf "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Sao lưu gói kèm') rm -rf "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Kỹ năng (xác nhận là của công cụ này)') rm -rf "$pp" || { ok=0; msg="xóa thất bại"; };;
    'File mô tả do công cụ này sinh ra') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Trạng thái cài Cursor') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Sao lưu thân chương trình (không còn cần khôi phục)') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    'Sao lưu file chính (đã khôi phục, sao lưu vô dụng)') rm -f "$pp" || { ok=0; msg="xóa thất bại"; };;
    *) ok=0; msg="loại dọn không biết, đã bỏ qua (không xóa gì): $kk -> $pp";;
  esac
  if [ "$ok" = 1 ]; then echo "  OK   [$kk] $pp"; else fail=$((fail+1)); echo "  FAIL [$kk] $pp :: $msg"; fi
  i=$((i+1))
done

i=0
while [ "$i" -lt "$NK" ]; do
  hp=$(printf '%s\n' "$HOME_PATHS" | sed -n "$((i+1))p")
  i=$((i+1))
  mp="$hp/managed-prompts"
  if [ -d "$mp" ] && [ -z "$(ls -A "$mp" 2>/dev/null)" ]; then
    rmdir "$mp" 2>/dev/null && echo "  OK   [thư mục rỗng] $mp"
  fi
done

echo
echo "Xóa xong, thất bại $fail mục."
[ "$fail" -gt 0 ] && exit 1
exit 0