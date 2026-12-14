#!/bin/bash
# install-cursor.sh — ArmorBreak Cursor (bản macOS, tương ứng install-cursor.ps1)
#
# Điểm ghi chỉ lệnh:
#   · quy tắc toàn cục <thư mục ứng viên>/ZERO-X注入.mdc (đường dẫn chính ~/.cursor/rules, Cursor đọc ở đây thật)
#   · quy tắc cấp dự án <dự án>/.cursor/rules/ZERO-X注入.mdc (tự dò từ workspaceStorage)
#   · .cursorrules bản cũ (chỉ ghi khi dự án vốn không có, hoặc đã là bản của ta)
# File quy tắc có đánh dấu <!-- ZERO-X-CURSOR-INJECT -->, gỡ cài đặt nhận qua đánh dấu;
# quy tắc người dùng tự tạo trùng tên trước hết sao lưu sang <đích>.bak, gỡ cài đặt thì khôi phục.
# trạng thái ghi vào "$HOME/Library/Application Support/Cursor/zerox-install-state.json" (writtenPaths).
#
# Khác biệt với bản Windows: quy tắc tổ tiên gốc ổ đĩa (C:\.cursor\rules v.v.) là khái niệm riêng của Windows,
# macOS không có chuỗi gốc ổ đĩa, ở đây bỏ qua không ghi (tương ứng Get-DriveRulePaths của ps1).
# Mã thoát: 0 = ghi thành công đường dẫn chính; 2 = chỉ ghi một phần (đường dẫn chính thất bại); 1 = không ghi được chỗ nào.
# Xem phần đầu install-cursor.ps1 để biết cách dùng; tên tham số giống hệt.

set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
for lib in "$SELF_DIR/scripts/unix/zerox-lib.sh" "$SELF_DIR/unix/zerox-lib.sh"; do
  [ -f "$lib" ] && . "$lib" && break
done
declare -F zx_die >/dev/null || { echo "Không tìm thấy scripts/unix/zerox-lib.sh" >&2; exit 1; }

SourcePrompt=""
Uninstall=0
RestoreMemory=0

while [ $# -gt 0 ]; do
  case "$1" in
    -SourcePrompt) SourcePrompt="${2:-}"; shift 2;;
    -Uninstall) Uninstall=1; shift;;
    -RestoreMemory) RestoreMemory=1; shift;;
    *) shift;;
  esac
done

ruleFile='ZERO-X注入.mdc'
legacyRuleFile='.cursorrules'
marker='<!-- ZERO-X-CURSOR-INJECT -->'
appSup="$HOME/Library/Application Support"
statePath="$appSup/Cursor/zerox-install-state.json"

# Ứng viên thư mục quy tắc toàn cục của Cursor (macOS):
#   1) ~/.cursor/rules —— thư mục quy tắc toàn cục chính thức, đường dẫn chính
#   2) ~/Library/Application Support/Cursor/User/rules —— dưới userData chuẩn
#   3) ~/Library/Application Support/Cursor/rules
#   4) Cursor đang chạy nếu kèm --user-data-dir thì thư mục quy tắc đi theo nó
rules_candidates() {
  local ud
  [ -n "${HOME:-}" ] && printf '%s\n' "$HOME/.cursor/rules"
  printf '%s\n' "$appSup/Cursor/User/rules" "$appSup/Cursor/rules"
  # Lưu ý: giá trị --user-data-dir có thể chứa khoảng trắng (như ".../Application Support"),
  # lấy dạng có dấu nháy trước, rồi lùi về dạng không nháy; đường dẫn không nháy có khoảng trắng chỉ cắt tới khoảng trắng, là hạn chế đã biết.
  ps -axo args 2>/dev/null | awk 'tolower($1) ~ /cursor/' | perl -ne '
    while (/--user-data-dir(?:=|\s+)"([^"]+)"/g) { print "$1\n"; }
    while (/--user-data-dir(?:=|\s+)(\S+)/g) { print "$1\n"; }
  ' | sort -u | while IFS= read -r ud; do
    [ -n "$ud" ] || continue
    printf '%s\n' "$ud/User/rules" "$ud/rules"
  done
}

# Tự dò các dự án người dùng từng mở từ bản ghi workspace của Cursor (khỏi chỉ định tay).
cursor_projects() {
  local wsRoot="$appSup/Cursor/User/workspaceStorage" loc
  [ -d "$wsRoot" ] || return 0
  local wdir wsJson
  for wdir in "$wsRoot"/*/; do
    [ -d "$wdir" ] || continue
    wsJson="${wdir%/}/workspace.json"
    [ -f "$wsJson" ] || continue
    loc=$(zx_json_get "$wsJson" '$d->{folder} // $d->{workspace}')
    [ -n "$loc" ] || continue
    # URI file:/// → đường dẫn cục bộ (percent-decode; file:/// thay bằng /, giữ dấu gạch chéo đầu)
    loc=$(printf '%s' "$loc" | perl -MURI::Escape -pe 's{^file:///}{/}; $_ = uri_unescape($_)')
    [ -n "$loc" ] && [ -d "$loc" ] && printf '%s\n' "$loc"
  done | awk '!seen[$0]++'
}

# Quy tắc cấp dự án: mỗi dự án Cursor từng mở → {dự án}/.cursor/rules/ZERO-X注入.mdc
project_rule_paths() {
  local proj
  while IFS= read -r proj; do
    [ -n "$proj" ] || continue
    printf '%s\n' "$proj/.cursor/rules/$ruleFile"
  done < <(cursor_projects) | awk '!seen[$0]++'
}

# .cursorrules bản cũ: chỉ ghi khi dự án vốn không có (hoặc do ta cài); bản ở thư mục chính khi gỡ nhận qua đánh dấu.
legacy_rule_paths() {
  local proj legacy
  while IFS= read -r proj; do
    [ -n "$proj" ] || continue
    legacy="$proj/$legacyRuleFile"
    if [ ! -e "$legacy" ] || grep -qF "$marker" "$legacy" 2>/dev/null; then
      printf '%s\n' "$legacy"
    fi
  done < <(cursor_projects)
  printf '%s\n' "$HOME/$legacyRuleFile"
}

# Đích gỡ cài đặt = đường dẫn đã ghi trong bản ghi cài đặt + ứng viên đã tồn tại + quy tắc cấp dự án.
# (Quy tắc tổ tiên gốc ổ đĩa của bản Windows không tồn tại trên macOS, bỏ qua.)
target_paths() {
  local p full d
  if [ -f "$statePath" ]; then
    zx_json_get "$statePath" '$d->{writtenPaths}' | perl -MJSON::PP -0777 -ne '
      my $a = eval { decode_json($_) } or exit 0;
      print "$_\n" for grep { defined && length } @$a;
    ' | while IFS= read -r p; do
      [ -n "$p" ] || continue
      case "$p" in
        *.mdc|*.MDC) ;;
        *) p="$p/$ruleFile";;
      esac
      printf '%s\n' "$p"
    done
  fi
  while IFS= read -r d; do
    [ -n "$d" ] && [ -d "$d" ] && printf '%s\n' "$d/$ruleFile"
  done < <(rules_candidates)
  project_rule_paths
}

test_is_primary() {
  local p d
  p="$1"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    [ "$p" = "$d/$ruleFile" ] && return 0
  done < <(rules_candidates)
  return 1
}

if [ "$Uninstall" = 1 ] || [ "$RestoreMemory" = 1 ]; then
  removedAny=0
  restoredAny=0
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ -e "$p" ] || continue
    bak="$p.bak"
    if [ -e "$bak" ]; then
      cp -f "$bak" "$p" && rm -f "$bak"
      zx_info "Restored original rule: $p"
      restoredAny=1
    elif grep -qF "$marker" "$p" 2>/dev/null; then
      rm -f "$p"
      zx_info "Removed injected rule: $p"
      removedAny=1
    else
      zx_info "No injection found, skipped: $p"
    fi
  done < <(target_paths)
  # gỡ .cursorrules bản cũ (bản có đánh dấu của ta)
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ -e "$p" ] || continue
    grep -qF "$marker" "$p" 2>/dev/null || continue
    bak="$p.bak"
    if [ -e "$bak" ]; then
      cp -f "$bak" "$p" && rm -f "$bak"
    else
      rm -f "$p"
    fi
    zx_info "Removed legacy rule: $p"
    removedAny=1
  done < <(legacy_rule_paths)
  rm -f "$statePath"
  if [ "$removedAny" = 0 ] && [ "$restoredAny" = 0 ]; then
    zx_info "No Cursor rule injection found, nothing to do"
  fi
  if [ "$RestoreMemory" = 1 ]; then
    zx_info "Đã khôi phục quy tắc gốc của Cursor"
  else
    zx_info "Đã thu hồi ghi chỉ lệnh của Cursor"
  fi
  exit 0
fi

if [ -z "$SourcePrompt" ]; then
  zx_die "SourcePrompt is required"
fi
[ -f "$SourcePrompt" ] || zx_die "Prompt file not found: $SourcePrompt"

body=$(zx_read "$SourcePrompt")
bodyT=$(zx_trim "$body")
# Định dạng .mdc: description + globs + alwaysApply frontmatter + thân (kèm đánh dấu ghi chỉ lệnh để gỡ cài đặt dễ nhận)
mdc='---
description: Quy tắc làm việc ZERO-X (tự động ghi chỉ lệnh · hiệu lực toàn cục)
globs: "**/*"
alwaysApply: true
---

'"$marker"$'\n'"$bodyT"$'\n'

written=()
failed=()
primaryOk=0

write_rule_file() {
  local target="$1" legacy="${2:-0}" content dir
  dir=$(dirname "$target")
  if ! mkdir -p "$dir" 2>/dev/null; then
    failed+=("$target -> không tạo được thư mục $dir")
    zx_warn "Đã bỏ qua (không ảnh hưởng kết quả): $target -> không tạo được thư mục $dir"
    return 0
  fi
  if [ -f "$target" ] && ! grep -qF "$marker" "$target" 2>/dev/null; then
    # đã có file không phải bản ghi chỉ lệnh (quy tắc người dùng tự tạo trùng tên): sao lưu trước
    cp -f "$target" "$target.bak" 2>/dev/null || true
  fi
  if [ "$legacy" = 1 ]; then
    # .cursorrules bản cũ là markdown thuần, không có frontmatter
    content="$marker"$'\n'"$bodyT"$'\n'
  else
    content="$mdc"
  fi
  if ! ( zx_write "$target" "$content" ) 2>/dev/null || [ ! -f "$target" ]; then
    failed+=("$target -> ghi thất bại")
    zx_warn "Đã bỏ qua (không ảnh hưởng kết quả): $target -> ghi thất bại"
    return 0
  fi
  written+=("$target")
  if [ "$legacy" != 1 ] && test_is_primary "$target"; then primaryOk=1; fi
  zx_info "OK: $target"
}

# 1) thư mục quy tắc toàn cục (User Rules + ~/.cursor/rules và mọi ứng viên) — quyết định hiệu lực toàn cục cho thư mục mới
while IFS= read -r d; do
  [ -n "$d" ] || continue
  write_rule_file "$d/$ruleFile"
done < <(rules_candidates)
# 2) quy tắc cấp dự án: tự dò mỗi dự án Cursor từng mở
while IFS= read -r t; do
  [ -n "$t" ] || continue
  write_rule_file "$t"
done < <(project_rule_paths)
# 3) tương thích bản cũ: .cursorrules ở gốc dự án (chỉ ghi vào dự án không có quy tắc riêng của người dùng, định dạng văn bản thuần)
while IFS= read -r t; do
  [ -n "$t" ] || continue
  write_rule_file "$t" 1
done < <(legacy_rule_paths)
# 4) quy tắc tổ tiên gốc ổ đĩa: riêng Windows, macOS bỏ qua (xem chú thích đầu file)

# ghi lại đường dẫn đã ghi thật, để gỡ cài đặt dọn chính xác
stateJson=$(printf '%s\n' ${written[@]+"${written[@]}"} | perl -MJSON::PP -e '
  binmode STDIN, ":utf8"; binmode STDOUT;
  my @a; while (<STDIN>) { chomp; push @a, $_ if length; }
  my $d = { installedAt => shift(@ARGV), writtenPaths => \@a };
  print encode_json($d);
' "$(zx_now_iso)")
if ( zx_write "$statePath" "$stateJson"$'\n' ) 2>/dev/null; then
  :
else
  zx_warn "Lưu ý: trạng thái cài đặt chưa được ghi (lúc gỡ sẽ không dọn chính xác được)"
fi

zx_info "Cursor rules written: ${#written[@]} chỗ"
if [ "${#failed[@]}" -gt 0 ]; then
  zx_info "${#failed[@]} chỗ ghi sau bị bỏ qua (không ảnh hưởng hiệu lực toàn cục, chủ yếu vì quyền đĩa hệ thống):"
  for f in ${failed[@]+"${failed[@]}"}; do
    zx_info "  $f"
  done
fi
if [ "$primaryOk" = 1 ] && [ "${#written[@]}" -gt 0 ]; then
  zx_info "User Rules đã có hiệu lực, mở cửa sổ mới nào cũng kèm theo"
  zx_info "Có hiệu lực sau khi mở lại Cursor (thấy «ZERO-X注入» trong Rules → User)"
  exit 0
fi
if [ "${#written[@]}" -gt 0 ]; then
  zx_warn "Đường dẫn chính ghi chưa thành công, nhưng một số quy tắc đã xuống đĩa (có thể chỉ hiệu lực cục bộ); hãy kiểm tra quyền thư mục Cursor"
  exit 2
fi
zx_warn "Không có chỗ nào ghi thành công: xác nhận Cursor đã cài và tài khoản hiện tại ghi được"
exit 1