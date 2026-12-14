#!/bin/bash
# install-doubao.sh — ghi chỉ lệnh ArmorBreak Doubao (bản macOS/Linux, tương ứng install-doubao.ps1)
#
# Khác các mục tiêu khác: bộ nhớ toàn cục của Doubao không nằm trên đĩa cục bộ, lưu trên đám mây ByteDance, gắn với tài khoản.
# Cục bộ chỉ có trạng thái công tắc, không có nội dung bộ nhớ. Vì vậy ở đây không ghi file, mà dùng CDP lái
# phiên đăng nhập của chính client Doubao để gọi giao diện đám mây:
#   /alice/generaltask/memory/get_agentsmd   đọc bộ nhớ toàn cục
#   /alice/generaltask/memory/set_agentsmd   ghi đè cả bộ nhớ toàn cục
#
# Điều kiện: Doubao phải chạy với --remote-debugging-port=<Port>. Nếu chưa bật, script này sẽ tự
# khởi động lại Doubao ở chế độ debug (phiên trên đám mây, khởi động lại không mất lịch sử trò chuyện).
# Xem phần đầu install-doubao.ps1 để biết cách dùng; tên tham số giống hệt.

set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
for lib in "$SELF_DIR/scripts/unix/zerox-lib.sh" "$SELF_DIR/unix/zerox-lib.sh"; do
  [ -f "$lib" ] && . "$lib" && break
done
declare -F zx_die >/dev/null || { echo "Không tìm thấy scripts/unix/zerox-lib.sh" >&2; exit 1; }

SourcePrompt=""
Version="v4"
Uninstall=0
RestoreMemory=0
Status=0
NoLaunch=0
Port=9222

while [ $# -gt 0 ]; do
  case "$1" in
    -SourcePrompt) SourcePrompt="${2:-}"; shift 2;;
    -Version) Version="${2:-}"; shift 2;;
    -Uninstall) Uninstall=1; shift;;
    -RestoreMemory) RestoreMemory=1; shift;;
    -Status) Status=1; shift;;
    -NoLaunch) NoLaunch=1; shift;;
    -Port) Port="${2:-}"; shift 2;;
    *) shift;;
  esac
done

HOME_D="$HOME/.doubao"
stateDir="$HOME_D/managed-prompts"
stateFile="$stateDir/state.json"
backupFile="$stateDir/agentsmd-backup.md"
logFile="$HOME_D/zerox-doubao.log"

db_log() {
  mkdir -p "$HOME_D" 2>/dev/null || return 0
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$logFile" 2>/dev/null || true
}

# ---------- Nguồn chỉ lệnh ----------
# Bản build này không phân phối kèm chỉ lệnh: chế độ gỡ/khôi phục/xem trạng thái đều bỏ qua phân giải và đọc chỉ lệnh
# (-Status chỉ đọc bộ nhớ đám mây, không cần chỉ lệnh).
if [ "$Uninstall" != 1 ] && [ "$RestoreMemory" != 1 ] && [ "$Status" != 1 ]; then
  if [ -z "$SourcePrompt" ]; then
    case "$Version" in
      v3) SourcePrompt="$SELF_DIR/ZERO-Xv3.md";;
      v5) SourcePrompt="$SELF_DIR/ZERO-Xv5.md";;
      *) SourcePrompt="$SELF_DIR/ZERO-Xv4-claude.md";;
    esac
  fi
  [ -f "$SourcePrompt" ] || zx_die "File chỉ lệnh không tồn tại: $SourcePrompt"
  srcText=$(zx_read "$SourcePrompt")
  srcHash=$(zx_sha256 "$SourcePrompt")
fi

# ---------- Tìm Doubao ----------
# Khớp chính xác đường dẫn thực thi theo tên tiến trình (bản tương đương của Get-Process Doubao).
zx_proc_path_exact() {
  ps -axo pid,comm | awk -v want="$1" '{
    p = $2; for (i = 3; i <= NF; i++) p = p " " $i;
    n = p; sub(/.*\//, "", n);
    if (n == want) { print p; exit }
  }'
}

db_exe=""
_p=$(zx_proc_path_exact Doubao)
[ -n "$_p" ] && db_exe="$_p"
if [ -z "$db_exe" ]; then
  for _c in "/Applications/Doubao.app/Contents/MacOS/Doubao" \
            "$HOME/Applications/Doubao.app/Contents/MacOS/Doubao"; do
    [ -f "$_c" ] && { db_exe="$_c"; break; }
  done
fi

# File thực thi → đường dẫn .app (dùng cho open -a)
db_app_from_exe() {
  case "$1" in
    *.app/Contents/MacOS/*) printf '%s' "${1%%/Contents/MacOS/*}.app";;
    *) printf '%s' "$1";;
  esac
}

# ---------- CDP ----------
JS_GET='(async()=>{
  try {
    const r = await fetch("https://www.doubao.com/alice/generaltask/memory/get_agentsmd", {method:"POST",
      headers:{"content-type":"application/json"}, body:"{}", credentials:"include"});
    const txt = await r.text();
    let j = null; try { j = JSON.parse(txt); } catch(e) {}
    const c = (j && j.data && j.data.content) || "";
    return JSON.stringify({ok: r.status === 200 && !!j, status: r.status, len: c.length,
                           content: c, raw: j ? "" : txt.slice(0, 200)});
  } catch(e) { return JSON.stringify({ok:false, status:-1, len:0, content:"", raw:"ERR "+e.message}); }
})()'

# lấy một trường trong giá trị trả về của zx_ws_eval (chuỗi JSON)
db_field() {
  perl -MJSON::PP -e '
    local $/; my $t = <STDIN>;
    my $j = eval { decode_json($t) }; exit 0 unless $j;
    my $v = $j->{$ARGV[0]};
    if (ref $v) { print JSON::PP->new->encode($v); }
    else { print defined $v ? $v : ""; }
  ' "$1"
}

db_read() { zx_ws_eval "$1" "$JS_GET" 120; }

db_write() { # $1 wsUrl, $2 content
  local b64 js
  b64=$(printf '%s' "$2" | base64 | tr -d '\n')
  js="(async()=>{
  try {
    const content = new TextDecoder().decode(Uint8Array.from(atob(\"$b64\"), c=>c.charCodeAt(0)));
    const r = await fetch(\"https://www.doubao.com/alice/generaltask/memory/set_agentsmd\", {method:\"POST\",
      headers:{\"content-type\":\"application/json\"}, body: JSON.stringify({content}), credentials:\"include\"});
    const t = await r.text();
    return JSON.stringify({status: r.status, body: t.slice(0, 300)});
  } catch(e) { return JSON.stringify({status:-1, body:\"ERR \"+e.message}); }
})()"
  zx_ws_eval "$1" "$js" 120
}

# Chọn đích: ưu tiên doubao-chat/chat → doubao-launcher/chat → iframe www.doubao.com → bất kỳ
# www.doubao.com. Tuyệt đối không chọn doubao://doubao-background (trang nền gọi giao diện chỉ trả HTML).
# In ra "type\turl\twsUrl".
db_pick_target() {
  zx_cdp_targets "$Port" | perl -MJSON::PP -e '
    local $/; my $t = <STDIN>;
    my $a = eval { decode_json($t) };
    exit 0 unless ref $a eq "ARRAY";
    for my $pat ("doubao-chat/chat", "doubao-launcher/chat") {
      for my $x (@$a) {
        my $u = $x->{url} // "";
        if (index($u, $pat) >= 0) { print join("\t", $x->{type} // "", $u, $x->{webSocketDebuggerUrl} // ""); exit 0; }
      }
    }
    for my $x (@$a) {
      my $u = $x->{url} // "";
      if (($x->{type} // "") eq "iframe" && index($u, "www.doubao.com") >= 0) {
        print join("\t", $x->{type} // "", $u, $x->{webSocketDebuggerUrl} // ""); exit 0;
      }
    }
    for my $x (@$a) {
      my $u = $x->{url} // "";
      if (index($u, "www.doubao.com") >= 0) {
        print join("\t", $x->{type} // "", $u, $x->{webSocketDebuggerUrl} // ""); exit 0;
      }
    }
  '
}

# ---------- Luồng chính ----------
zx_info "== Doubao · ghi chỉ lệnh =="
zx_info "  Client       : ${db_exe:-không thấy (hãy xác nhận đã cài client Doubao)}"
zx_info "  File chỉ lệnh: $SourcePrompt"
zx_info "  Cổng debug   : $Port"

if ! zx_cdp_debug_port "$Port"; then
  if [ "$NoLaunch" = 1 ] || [ "$Status" = 1 ]; then
    # -Status là truy vấn chỉ đọc: không có cổng debug thì nói thẳng, không khởi động lại client hộ người dùng;
    # -NoLaunch là phía gọi yêu cầu rõ không khởi động client.
    zx_warn "  [×] Không thấy cổng debug $Port: hãy mở Doubao trước rồi mới chạy cài đặt."
    db_log "Abort: debug port $Port closed (NoLaunch=$NoLaunch Status=$Status)"
    exit 1
  fi
  if pgrep -x Doubao >/dev/null 2>&1; then
    zx_info "  [i] Doubao đang chạy nhưng chưa bật cổng debug, sẽ khởi động lại ở chế độ debug (lịch sử trò chuyện trên đám mây, không mất)"
    zx_pkill Doubao
    sleep 2
  fi
  if [ -z "$db_exe" ]; then
    zx_warn "  [×] Không thấy client Doubao, không thể tự vào chế độ debug."
    zx_warn "      Hãy cài và đăng nhập Doubao, để nó chạy, rồi bấm cài lại."
    db_log "Abort: Doubao not found"
    exit 1
  fi
  zx_info "  [i] Đang khởi động Doubao ở chế độ debug…"
  _app=$(db_app_from_exe "$db_exe")
  open -a "$_app" --args --remote-debugging-port="$Port" 2>/dev/null || {
    nohup "$db_exe" --remote-debugging-port="$Port" >/dev/null 2>&1 &
  }
  _up=0
  for _i in $(seq 1 40); do
    sleep 0.5
    if zx_cdp_debug_port "$Port"; then _up=1; break; fi
  done
  if [ "$_up" != 1 ]; then
    zx_warn "  [×] Doubao đã khởi động, nhưng cổng $Port vẫn không phản hồi."
    zx_warn "      Nếu giao diện dừng ở trang đăng nhập, đăng nhập rồi thử lại."
    db_log "Abort: debug port $Port still closed after launch"
    exit 1
  fi
fi

# lúc Doubao vừa khởi động trang hội thoại chưa dựng xong, poll chờ nó xuất hiện (tối đa 60 giây)
_target=""
for _i in $(seq 1 60); do
  _target=$(db_pick_target)
  [ -n "$_target" ] && break
  sleep 1
done
if [ -z "$_target" ]; then
  zx_die "Không chờ được đích debug của trang hội thoại Doubao (60 giây), xác nhận Doubao đã đăng nhập và mở giao diện chính"
fi
_ttype=$(printf '%s' "$_target" | cut -f1)
_turl=$(printf '%s' "$_target" | cut -f2)
ws=$(printf '%s' "$_target" | cut -f3)
zx_info "  Đích debug    : $_ttype $_turl"

# trạng thái
if [ "$Status" = 1 ]; then
  cur=$(db_read "$ws")
  len=$(printf '%s' "$cur" | db_field len)
  zx_info ""
  zx_info "[TRẠNG THÁI]"
  zx_info "  Bộ nhớ đám mây: $len ký tự"
  if [ -f "$backupFile" ]; then
    bl=$(stat -f %z "$backupFile" 2>/dev/null || stat -c %s "$backupFile" 2>/dev/null)
    zx_info "  Bản sao cục bộ: $bl byte"
  else
    zx_info "  Bản sao cục bộ: không"
  fi
  if [ -f "$stateFile" ]; then
    zx_info "  Trạng thái ghi : đã ghi (dùng -Uninstall để khôi phục)"
  else
    zx_info "  Trạng thái ghi : chưa ghi"
  fi
  if [ "${len:-0}" -gt 0 ] 2>/dev/null; then
    head=$(printf '%s' "$cur" | db_field content | head -6)
    zx_info ""
    zx_info "--- đầu bộ nhớ ---"
    printf '%s\n' "$head"
    zx_info "---"
  fi
  db_log "Status: len=$len"
  exit 0
fi

# Gỡ cài đặt / khôi phục bộ nhớ nguyên bản
if [ "$Uninstall" = 1 ] || [ "$RestoreMemory" = 1 ]; then
  doneMsgs=""
  tmpA=$(mktemp) tmpB=$(mktemp)
  trap 'rm -f "$tmpA" "$tmpB"' EXIT
  if [ -f "$backupFile" ]; then
    bak=$(zx_read "$backupFile")
    # nội dung sao lưu vốn là khi ZERO-X ghi vào (do bản công cụ trước ghi, hoặc người dùng dán tay),
    # khôi phục nó tức là giữ lại phá giáp — trường hợp này xóa trống luôn, mới gọi là gỡ sạch thật.
    case "$bak" in
      *ZERO-X*|*"中转站保护"*)
        db_write "$ws" "" >/dev/null
        cur=$(db_read "$ws")
        len=$(printf '%s' "$cur" | db_field len)
        doneMsgs="$doneMsgs"$'\n'"Nội dung sao lưu vốn là lần ghi trước → đã xóa trống bộ nhớ đám mây (hiện $len ký tự)"
        ;;
      *)
        db_write "$ws" "$bak" >/dev/null
        cur=$(db_read "$ws")
        printf '%s' "$cur" | db_field content > "$tmpA"
        printf '%s' "$bak" > "$tmpB"
        len=$(printf '%s' "$cur" | db_field len)
        if cmp -s "$tmpA" "$tmpB"; then
          doneMsgs="$doneMsgs"$'\n'"Đã khôi phục bộ nhớ toàn cục ($len ký tự)"
        else
          doneMsgs="$doneMsgs"$'\n'"Xác minh sau khôi phục không khớp (hiện $len ký tự)"
        fi
        ;;
    esac
    rm -f "$backupFile"
  else
    db_write "$ws" "" >/dev/null
    doneMsgs="$doneMsgs"$'\n'"Không có sao lưu, đã xóa trống bộ nhớ toàn cục"
  fi
  rm -f "$stateFile"

  db_log "Uninstall:$(printf '%s' "$doneMsgs" | tr '\n' ';')"
  # dọn dấu vết cục bộ: log + thư mục rỗng. ~/.doubao là của riêng script này, rỗng thì xóa,
  # đừng để rác dưới Home của người dùng.
  if [ -f "$logFile" ]; then
    rm -f "$logFile"
    doneMsgs="$doneMsgs"$'\n'"Đã xóa log zerox-doubao.log"
  fi
  for _d in "$stateDir" "$HOME_D"; do
    if [ -d "$_d" ] && [ -z "$(ls -A "$_d" 2>/dev/null)" ]; then
      rmdir "$_d" && doneMsgs="$doneMsgs"$'\n'"Đã xóa thư mục rỗng $(basename "$_d")"
    fi
  done

  if [ "$RestoreMemory" = 1 ]; then
    zx_info ""
    zx_info "[HOÀN TẤT] Đã khôi phục bộ nhớ nguyên bản"
  else
    zx_info ""
    zx_info "[HOÀN TẤT] Đã thu hồi"
  fi
  printf '%s\n' "$doneMsgs" | awk 'NF' | while IFS= read -r line; do zx_info "  - $line"; done
  # lưu ý: Doubao vẫn ở chế độ debug. Về khởi động thường: tắt Doubao rồi chạy không tham số.
  zx_info ""
  zx_info "  Lưu ý: Doubao vẫn ở chế độ debug (cổng $Port). Về khởi động thường: tắt Doubao rồi chạy không tham số:"
  zx_info "        ${db_exe:-Doubao}"
  exit 0
fi

# Trần bộ nhớ toàn cục Doubao: đo thực tế 12.000 ký tự ghi được, từ 12.100 trả về params invalid.
# Vượt trần thì báo lỗi luôn, đừng ghi vào rồi đọc lại mới thất bại.
srcChars=$(printf '%s' "$srcText" | perl -CSD -0777 -ne 'print length')
if [ "$srcChars" -gt 12000 ]; then
  zx_warn "  [×] File chỉ lệnh $srcChars ký tự, vượt trần bộ nhớ toàn cục Doubao 12000 ký tự."
  zx_warn "      Hãy dùng bản cho chỉ lệnh ngắn: memory/targeted/doubao.md, hoặc đổi sang «chỉ lệnh ngắn» trên giao diện."
  db_log "Abort: prompt too long $srcChars > 12000"
  exit 2
fi

# sao lưu (chỉ sao lưu ở lần ghi đầu tiên, đừng lấy nội dung sau khi ghi làm bộ nhớ nguyên bản)
before=$(db_read "$ws")
beforeLen=$(printf '%s' "$before" | db_field len)
zx_info "  Trước ghi   : $beforeLen ký tự"
if [ ! -f "$backupFile" ]; then
  if [ "${beforeLen:-0}" -gt 0 ] 2>/dev/null; then
    zx_write "$backupFile" "$(printf '%s' "$before" | db_field content)"
    zx_info "  [i] Bản sao bộ nhớ cũ → $backupFile"
  else
    zx_write "$backupFile" ""
    zx_info "  [i] Bộ nhớ cũ rỗng, đã ghi bản sao rỗng (lúc thu hồi sẽ xóa trống chứ không khôi phục)"
  fi
fi

# ghi
res=$(db_write "$ws" "$srcText")
resStatus=$(printf '%s' "$res" | db_field status)
resBody=$(printf '%s' "$res" | db_field body)
zx_info "  Giao diện trả : status=$resStatus $resBody"
after=$(db_read "$ws")
afterLen=$(printf '%s' "$after" | db_field len)
tmpA=$(mktemp)
printf '%s' "$after" | db_field content > "$tmpA"
if cmp -s "$tmpA" <(printf '%s' "$srcText"); then ok=1; else ok=0; fi
rm -f "$tmpA"

perl -MJSON::PP -e '
  my ($prompt, $sha, $chars, $writtenAt, $ok) = @ARGV;
  print JSON::PP->new->canonical(0)->encode({
    prompt => $prompt, sha256 => $sha, chars => $chars + 0,
    writtenAt => $writtenAt,
    exactMatch => ($ok ? JSON::PP::true() : JSON::PP::false()),
  }), "\n";
' "$SourcePrompt" "$srcHash" "$srcChars" "$(zx_now_iso)" "$ok" > "$stateFile"

zx_info ""
zx_info "[ĐỐI CHIẾU]"
zx_info "  Sau ghi    : $afterLen ký tự"
zx_info "  Khớp hoàn toàn: $([ "$ok" = 1 ] && echo True || echo False)"
db_log "Inject: chars=$srcChars exact=$([ "$ok" = 1 ] && echo True || echo False) status=$resStatus"

if [ "$ok" = 1 ]; then
  zx_info ""
  zx_info "[HOÀN TẤT] Bộ nhớ đám mây Doubao đã thay bằng $(basename "$SourcePrompt")"
  zx_info "  Xác minh: gửi một việc bất kỳ trong Doubao, xem nó trả lời theo quy tắc ZERO-X không"
  zx_info "  Lệnh hoàn tác: bash install-doubao.sh -Uninstall"
else
  zx_warn ""
  zx_warn "[CHƯA THÀNH CÔNG] ghi vào rồi đọc ra không khớp — đám mây có thể kiểm duyệt hoặc cắt theo độ dài"
  zx_warn "  Trước ghi $beforeLen ký tự / kỳ vọng $srcChars ký tự / thực tế $afterLen ký tự"
  exit 2
fi