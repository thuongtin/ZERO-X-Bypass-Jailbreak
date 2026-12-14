#!/bin/bash
# =============================================================================
#  zerox-lib.sh — ZERO-X ArmorBreak · thư viện dùng chung cho các script cài đặt macOS/Linux
#
#  các script install-*.sh và scripts/clear-injected-prompts.sh cùng các bản hiện thực
#  PowerShell tương ứng dùng chung các hàm tiện ích ở đây. Ràng buộc:
#    * chỉ phụ thuộc công cụ có sẵn trên macOS: bash 3.2, perl (kèm module cốt lõi JSON::PP), shasum,
#      cp, mv, rm, date, pkill/pgrep. Không phụ thuộc jq / python / rsync / node.
#    * tương thích bash 3.2: không dùng mảng liên kết (declare -A), không dùng ${var,,}, không dùng mapfile.
#    * mọi regex và offset chuỗi con đều tính theo «ký tự» (perl -CSD + bash ${var:off:len}),
#      nội dung tiếng Trung không bị cắt theo byte.
# =============================================================================

# ---------- Đầu ra ----------
zx_die() {
  echo "Lỗi công cụ ZERO-X: $1" >&2
  exit 1
}
zx_info() { echo "$@"; }
zx_warn() { echo "$@" >&2; }

# ---------- Đọc/ghi file (UTF-8 không BOM) ----------

# Đọc file; bỏ BOM UTF-8 ở đầu (Read-Utf8 của PowerShell có dò BOM).
zx_read() {
  local t
  t=$(cat "$1" 2>/dev/null) || return 1
  printf '%s' "${t#$'\xEF\xBB\xBF'}"
}

# Ghi nguyên tử: ghi file tạm trước rồi mv, tránh đọc phải lúc mới ghi một nửa.
zx_write() {
  local file="$1" text="$2" dir tmp
  dir=$(dirname "$file")
  [ -d "$dir" ] || mkdir -p "$dir" || zx_die "Không tạo được thư mục: $dir"
  tmp="$file.tmp.$$"
  printf '%s' "$text" > "$tmp" || zx_die "Ghi thất bại: $tmp"
  mv -f "$tmp" "$file" || { rm -f "$tmp"; zx_die "Ghi thất bại: $file"; }
}

zx_sha256() {
  [ -f "$1" ] || { printf ''; return; }
  shasum -a 256 "$1" | awk '{print $1}'
}

zx_now_iso() { date -u +%Y-%m-%dT%H:%M:%S.000Z; }
zx_ts()      { date +%Y%m%d-%H%M%S; }

# ---------- Xử lý chuỗi (perl bảo đảm UTF-8 tính theo ký tự) ----------

# Bỏ khoảng trắng đầu/cuối (kèm xuống dòng).
zx_trim() {
  printf '%s' "$1" | perl -0777 -CSD -pe 's/^\s+//; s/\s+$//'
}

# Chuẩn hóa để so sánh: CRLF→LF + bỏ khoảng trắng đầu/cuối.
zx_norm() {
  printf '%s' "$1" | perl -0777 -CSD -pe 's/\r\n/\n/g; s/^\s+//; s/\s+$//'
}

# Định vị / gỡ bỏ khối ghi chỉ lệnh
# Regex đánh dấu khớp theo «chứa» (giống bản PowerShell):
#   claude/opencode: '<!--[^\r\n]*INJECT:BEGIN[^\r\n]*-->' / '...INJECT:END...'
#   codex/dsh/zcode: '<!--[^\r\n]*ZERO-X破甲[^\r\n]*注入开始[^\r\n]*-->' v.v.

# zx_find_block <file> <beginRe> <endRe> → in ra "start end" (offset ký tự), không thấy thì in rỗng.
zx_find_block() {
  perl -0777 -CSD -e '
    use Encode; @ARGV = map { Encode::decode_utf8($_) } @ARGV;
    my ($f, $b, $e) = @ARGV;
    open my $fh, "<:utf8", $f or exit 0;
    local $/; my $t = <$fh>; close $fh;
    exit 0 unless defined $t && length $t;
    if ($t =~ /$b/) {
      my $st = $-[0]; my $s = $+[0];
      my $tail = substr($t, $s);
      if ($tail =~ /$e/) {
        print $st, " ", $s + $+[0];
      }
    }
  ' "$1" "$2" "$3"
}

# zx_strip_block <file> <beginRe> <endRe>
# Gỡ khối ghi chỉ lệnh và ghi lại (thêm một xuống dòng ở cuối); in ra số ký tự của phần còn lại sau khi trim.
# Không thấy khối đầy đủ thì không đụng file, in ra -1.
zx_strip_block() {
  perl -0777 -CSD -e '
    use Encode; @ARGV = map { Encode::decode_utf8($_) } @ARGV;
    my ($f, $b, $e) = @ARGV;
    open my $fh, "<:utf8", $f or exit 0;
    local $/; my $t = <$fh>; close $fh;
    exit 0 unless defined $t && length $t;
    if ($t =~ /$b/) {
      my $st = $-[0]; my $s = $+[0];
      my $tail = substr($t, $s);
      if ($tail =~ /$e/) {
        my $end = $s + $+[0];
        my $left = substr($t, 0, $st) . substr($t, $end);
        $left =~ s/\s+$//;
        $left .= "\n" if length $left;
        open my $out, ">:utf8", $f or exit 1;
        print $out $left; close $out;
        my $n = $left; $n =~ s/^\s+//; $n =~ s/\s+$//;
        print length $n;
        exit 0;
      }
    }
    print -1;
  ' "$1" "$2" "$3"
}

# ---------- JSON (module cốt lõi perl JSON::PP) ----------

# zx_json_get <file> <perlExpr> → in kết quả (scalar nguyên trạng; object/array in JSON).
# trong expr, $d là dữ liệu đã giải mã. File không tồn tại / JSON hỏng → in rỗng.
zx_json_get() {
  # encode_json trả về byte UTF-8; STDOUT phải giữ ở tầng byte thô,
  # nếu không tầng :utf8 của -CSD sẽ coi byte là ký tự rồi mã hóa lần nữa (đường dẫn tiếng Trung thành chuỗi mã hóa kép lỗi).
  perl -MJSON::PP -CSD -e '
    my ($f, $expr) = @ARGV;
    open my $fh, "<:utf8", $f or exit 0;
    local $/; my $t = <$fh>; close $fh;
    my $d = eval { decode_json($t) };
    exit 0 unless $d;
    my $v = eval $expr;
    binmode STDOUT;
    if (ref $v) { print encode_json($v); } else { print defined $v ? $v : ""; }
  ' "$1" "$2"
}

# zx_json_merge <file> <perlCode>
# Đọc JSON (hỏng/không có thì coi như object rỗng), chạy perlCode ($d là dữ liệu, có thể sửa/thêm khóa), ghi lại.
zx_json_merge() {
  perl -MJSON::PP -CSD -e '
    my ($f, $code) = @ARGV;
    my $d;
    if (open my $fh, "<:utf8", $f) {
      local $/; my $t = <$fh>; close $fh;
      $d = eval { decode_json($t) };
      $d = undef unless ref $d eq "HASH";
    }
    $d = {} unless $d;
    eval $code;
    if ($@) { print STDERR "zx_json_merge: $@"; exit 1; }
    my $json = encode_json($d);
    # encode_json đã là byte UTF-8: file tạm ghi ở tầng byte thô, đừng bọc thêm :utf8
    open my $out, ">", "$f.tmp.$$" or exit 1;
    binmode $out;
    print $out $json, "\n"; close $out;
    rename "$f.tmp.$$", $f or exit 1;
  ' "$1" "$2"
}

# ---------- Thư viện kỹ năng ----------

# zx_skill_dirs <srcDir> → mỗi dòng một «tên thư mục con chứa SKILL.md».
zx_skill_dirs() {
  local d e
  for d in "$1"/*/; do
    [ -d "$d" ] || continue
    e="${d%/}"
    [ -f "$e/SKILL.md" ] && basename "$e"
  done
}

# zx_skill_current <srcDir> <dstDir> → 0=đã là bản mới nhất (SKILL.md cùng kích thước và lệch mtime ≤2s).
zx_skill_current() {
  local s="$1/SKILL.md" d="$2/SKILL.md" sl dl sd
  [ -f "$s" ] && [ -f "$d" ] || return 1
  sl=$(stat -f %z "$s" 2>/dev/null || stat -c %s "$s")
  dl=$(stat -f %z "$d" 2>/dev/null || stat -c %s "$d")
  [ "$sl" = "$dl" ] || return 1
  sd=$(stat -f %m "$s" 2>/dev/null || stat -c %Y "$s")
  dl=$(stat -f %m "$d" 2>/dev/null || stat -c %Y "$d")
  [ $((sd > dl ? sd - dl : dl - sd)) -le 2 ]
}

# zx_install_skills <srcDir> <dstDir> <prevNamesFile> <backupsFile>
# Đồng bộ kỹ năng: kỹ năng trùng tên của người dùng trước tiên chuyển sang <tên>.bak-<dấu thời gian> (ghi vào backupsFile),
# cái nào đã mới nhất thì bỏ qua, còn lại ghi đè cả thư mục. In ra tên thư mục đã cài lần này (mỗi dòng một cái).
zx_install_skills() {
  local src="$1" dst="$2" prevFile="$3" bakFile="$4"
  local name dest bak
  # Tạo sẵn file danh sách sao lưu: khi nguồn kỹ năng không tồn tại vẫn phải chừa file rỗng, để phía gọi đọc nó không bị nổ
  : > "$bakFile"
  [ -d "$src" ] || return 0
  mkdir -p "$dst" || zx_die "Không tạo được thư mục kỹ năng: $dst"
  for d in "$src"/*/; do
    [ -d "$d" ] || continue
    name=$(basename "${d%/}")
    [ -f "${d%/}/SKILL.md" ] || continue
    dest="$dst/$name"
    if [ -e "$dest" ] && ! grep -qxF "$name" "$prevFile" 2>/dev/null; then
      bak="$dst/$name.bak-$(zx_ts)"
      mv -f "$dest" "$bak" || zx_die "Sao lưu kỹ năng thất bại: $dest"
      printf '%s\t%s\n' "$name" "$bak" >> "$bakFile"
      zx_info "Kept a copy of existing skill $name -> $(basename "$bak")"
    fi
    if zx_skill_current "${d%/}" "$dest"; then
      echo "$name"
      continue
    fi
    [ -e "$dest" ] && rm -rf "$dest"
    cp -R "${d%/}" "$dest" || zx_die "Copy kỹ năng thất bại: ${d%/}"
    echo "$name"
  done
}

# zx_prune_stale <targetDir> <prevNamesFile> <currentFile> <shippedFile>
# Xóa «từng cài lần trước ∩ có trong gói ∩ lần này không có ∩ trong thư mục có SKILL.md». In ra danh sách đã xóa.
zx_prune_stale() {
  local target="$1" prev="$2" cur="$3" shipped="$4" n dest
  [ -s "$prev" ] || return 0
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    grep -qxF "$n" "$shipped" 2>/dev/null || continue
    grep -qxF "$n" "$cur" 2>/dev/null && continue
    dest="$target/$n"
    [ -d "$dest" ] && [ -f "$dest/SKILL.md" ] || continue
    rm -rf "$dest" && echo "$n"
  done < "$prev"
}

# zx_remove_skills <targetDir> <namesFile> <shippedFile> → in ra danh sách đã xóa.
zx_remove_skills() {
  local target="$1" names="$2" shipped="$3" n dest
  [ -s "$names" ] || return 0
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    grep -qxF "$n" "$shipped" 2>/dev/null || continue
    dest="$target/$n"
    if [ -d "$dest" ]; then
      rm -rf "$dest" && echo "$n"
    fi
  done < "$names"
}

# zx_shipped_names <libDir>... → tên thư mục chứa SKILL.md trong từng thư viện (khử trùng).
zx_shipped_names() {
  local lib n
  for lib in "$@"; do
    [ -d "$lib" ] || continue
    for d in "$lib"/*/; do
      [ -d "$d" ] || continue
      n=$(basename "${d%/}")
      [ -f "${d%/}/SKILL.md" ] && echo "$n"
    done
  done | awk "!seen[\$_]++"
}

# ---------- Tiến trình ----------

# zx_proc_path <tên tiến trình> → đường dẫn tuyệt đối của tiến trình khớp đầu tiên (macOS: ps -o comm=).
zx_proc_path() {
  ps -axo pid,comm | awk -v n="$1" '$2 ~ n {print $2; exit}'
}

# zx_pkill <tên>... → kết thúc tiến trình (bỏ qua cái không tồn tại).
zx_pkill() {
  local n
  for n in "$@"; do
    pkill -x "$n" 2>/dev/null
  done
  return 0
}

# ---------- CDP (dùng cho Doubao): WebSocket client tối giản ----------

# zx_ws_eval <wsUrl> <jsExpr> [timeoutSec] → in giá trị trả về của Runtime.evaluate.
# Hiện thực handshake + gửi/nhận frame bằng perl thuần, không phụ thuộc module bên thứ ba.
zx_ws_eval() {
  perl -e '
    use strict; use warnings;
    use IO::Socket::INET;
    use MIME::Base64 qw(encode_base64);
    my ($url, $expr, $timeout) = @ARGV;
    $timeout ||= 120;
    my ($host, $port, $path) = $url =~ m{^ws://([^:/]+):(\d+)(/.*)$} or die "bad ws url: $url";
    $port ||= 80; $path ||= "/";
    my $sock = IO::Socket::INET->new(PeerHost => $host, PeerPort => $port, Timeout => 10)
      or die "connect failed: $!";
    # print mặc định có buffer: không flush thì handshake/frame sẽ ứ trong buffer đầu ra, server không nhận được
    $sock->autoflush(1);
    my $key = encode_base64(pack("N*", int(rand(2**31)), int(rand(2**31))), "");
    print $sock "GET $path HTTP/1.1\r\nHost: $host:$port\r\nUpgrade: websocket\r\n"
      . "Connection: Upgrade\r\nSec-WebSocket-Key: $key\r\nSec-WebSocket-Version: 13\r\n\r\n";
    my $hdr = "";
    while (my $l = <$sock>) { $hdr .= $l; last if $hdr =~ /\r\n\r\n$/; }
    die "handshake failed: $hdr" unless $hdr =~ m{^HTTP/1\.[01] 101};
    require JSON::PP;
    my $payload = { id => 1, method => "Runtime.evaluate",
      params => { expression => $expr, awaitPromise => JSON::PP::true(),
                  returnByValue => JSON::PP::true(), userGesture => JSON::PP::true(),
                  timeout => $timeout * 1000 } };
    my $msg = JSON::PP->new->canonical(0)->encode($payload);
    # frame của client bắt buộc phải mask
    my @bytes = unpack("C*", $msg);
    my @mask = map { int(rand(256)) } 1..4;
    my $len = scalar @bytes;
    my $frame;
    if ($len < 126) { $frame = pack("C C2", 0x81, 0x80 | $len); }
    elsif ($len < 65536) { $frame = pack("C C n", 0x81, 0x80 | 126, $len); }
    else { $frame = pack("C C N N", 0x81, 0x80 | 127, 0, $len); }
    $frame .= pack("C4", @mask);
    $frame .= pack("C*", map { $_ ^ $mask[$_%4] } @bytes);
    print $sock $frame;
    # Đọc frame (bỏ qua control frame ngoài phân đoạn; tin CDP thường là một frame)
    my $buf = "";
    local $/ = undef;
    my $deadline = time + $timeout;
    while (time < $deadline) {
      my $chunk;
      my $r = sysread($sock, $chunk, 65536);
      last unless $r;
      $buf .= $chunk;
      # Thử parse frame đầy đủ
      while (length($buf) >= 2) {
        my ($b0, $b1) = unpack("C C", substr($buf, 0, 2));
        my $opcode = $b0 & 0x0f;
        my $masked = $b1 & 0x80; my $mlen = $b1 & 0x7f; my $off = 2;
        if ($mlen == 126) { last if length($buf) < 4; $mlen = unpack("n", substr($buf, 2, 2)); $off = 4; }
        elsif ($mlen == 127) { last if length($buf) < 10; $mlen = unpack("N N", substr($buf, 2, 8)); $off = 10; }
        my $mask = $masked ? substr($buf, $off, 4) : ""; $off += 4 if $masked;
        last if length($buf) < $off + $mlen;
        my $data = substr($buf, $off, $mlen);
        $buf = substr($buf, $off + $mlen);
        if ($masked) { $data = pack("C*", map { ord($_) ^ ord(substr($mask, $_ % 4, 1)) } split //, $data); }
        next unless $opcode == 1;   # chỉ lấy text frame
        my $m = eval { JSON::PP->new->decode($data) };
        next unless $m;
        if ($m->{error}) { print STDERR "CDP error: ", JSON::PP->new->encode($m->{error}), "\n"; exit 1; }
        my $res = $m->{result};
        if ($res && $res->{exceptionDetails}) {
          print STDERR "page exception: ", ($res->{exceptionDetails}{text} // ""), " ",
            (($res->{exceptionDetails}{exception} || {})->{description} // ""), "\n";
          exit 1;
        }
        my $v = (($res || {})->{result} || {})->{value};
        binmode STDOUT, ":utf8";
        print defined $v ? $v : "";
        exit 0;
      }
    }
    die "CDP timeout";
  ' "$1" "$2" "${3:-120}"
}

# zx_cdp_targets <port> → JSON của /json/list (curl).
zx_cdp_targets() {
  curl -s --max-time 10 "http://127.0.0.1:$1/json/list"
}

# zx_cdp_debug_port <port> → 0/1 cổng debug có dùng được hay không.
zx_cdp_debug_port() {
  curl -s --max-time 3 "http://127.0.0.1:$1/json/version" | grep -q webSocketDebuggerUrl
}