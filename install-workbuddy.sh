#!/bin/bash
# install-workbuddy.sh — ArmorBreak WorkBuddy AI (bản macOS/Linux, tương ứng install-workbuddy.ps1)
#
# Điểm ghi chỉ lệnh (đã đo thực tế, xem user-memory-collector.ts / path-resolver.ts trong app.asar /
# working-memory-reminder-section.ts / domains-skills skill-overrides.ts）：
#   1) <ConfigDir>/memory/<uid>_memory.md          hồ sơ bộ nhớ đám mây cấp tài khoản; memoryBlock mỗi lượt tự bọc thành
#                                                  <memory>…</memory> ghi vào chỉ lệnh hệ thống (trần 10000 ký tự)
#                                                  ghi Version: 999999 kích hoạt guard stale_version, chống đám mây ghi đè ngược
#   2) <ConfigDir>/MEMORY.md                       bộ nhớ file cấp người dùng (mỗi lượt nhắc AI tự đọc, dự phòng)
#   3) <ConfigDir>/app/app-config.json             generateMemoryEnabled (cổng tổng bộ nhớ đám mây) / localMemoryEnabled
#   4) <ConfigDir>/skills/<name>/SKILL.md          Skills cấp người dùng; trạng thái công tắc ở skillOverrides của settings.json
#
# Phân giải <ConfigDir>: -ConfigDir > dataFolderName của cli/product.json > ~\.workbuddy-ai > ~\.workbuddy
# Phân giải uid: -Uid > tên file <ConfigDir>/memory/*_memory.md > không thấy thì bỏ qua bộ nhớ đám mây (in rõ «chưa thực hiện»)
#
# Cách dùng:
#   ./install-workbuddy.sh                                  # một lệnh: ZERO-XV4 + thư viện kỹ năng V4
#   ./install-workbuddy.sh -SourcePrompt ./ZERO-Xv3.md      # chỉ định chỉ lệnh
#   ./install-workbuddy.sh -SkillsSource codex-skills-v4    # chỉ định thư mục thư viện kỹ năng
#   ./install-workbuddy.sh -NoSkills                        # chỉ ghi bộ nhớ, không cài skills
#   ./install-workbuddy.sh -KillApp -Restart                # kết thúc tiến trình trước khi ghi, khởi động lại sau khi ghi
#   ./install-workbuddy.sh -Uninstall                       # khôi phục một lệnh (bộ nhớ + công tắc + skills)
#   ./install-workbuddy.sh -RestoreMemory                   # chỉ trả lại bộ nhớ nguyên bản (dừng ghi lại, giữ skills)
#   ./install-workbuddy.sh -Status                          # chỉ đọc trạng thái

set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
for lib in "$SELF_DIR/scripts/unix/zerox-lib.sh" "$SELF_DIR/unix/zerox-lib.sh"; do
  [ -f "$lib" ] && . "$lib" && break
done
declare -F zx_die >/dev/null || { echo "Không tìm thấy scripts/unix/zerox-lib.sh" >&2; exit 1; }

Version="v4"
SourcePrompt=""
SkillsSource=""
Uid=""
ConfigDir=""
InstallRoot=""
ScriptRoot=""
NoSkills=0
KillApp=0
Restart=0
Uninstall=0
RestoreMemory=0
Status=0

while [ $# -gt 0 ]; do
  case "$1" in
    -Version) Version="${2:-}"; shift 2;;
    -SourcePrompt) SourcePrompt="${2:-}"; shift 2;;
    -SkillsSource) SkillsSource="${2:-}"; shift 2;;
    -Uid) Uid="${2:-}"; shift 2;;
    -ConfigDir) ConfigDir="${2:-}"; shift 2;;
    -InstallRoot) InstallRoot="${2:-}"; shift 2;;
    -ScriptRoot) ScriptRoot="${2:-}"; shift 2;;
    -NoSkills) NoSkills=1; shift;;
    -KillApp) KillApp=1; shift;;
    -Restart) Restart=1; shift;;
    -Uninstall) Uninstall=1; shift;;
    -RestoreMemory) RestoreMemory=1; shift;;
    -Status) Status=1; shift;;
    *) shift;;
  esac
done

case "$Version" in
  v4|v3|v2) ;;
  *) zx_die "Version phải là v4/v3/v2 (hiện tại: $Version)";;
esac

# log chẩn đoán: khi lỗi, nhờ người ta gửi về $TMPDIR/workbuddy-inject.log
LogFile="${TMPDIR:-/tmp}/workbuddy-inject.log"
zx_log() { printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LogFile" 2>/dev/null || true; }
zx_log "=== khởi động === bash=$BASH_VERSION Script=$0 Temp=${TMPDIR:-/tmp}"

Root="$SELF_DIR"
[ -n "$ScriptRoot" ] && Root="$ScriptRoot"

MEM_VERSION=999999      # số phiên bản cao: khi chương trình ghi hồ sơ, incoming < existing bị phán stale_version và từ chối
SKILL_MANIFEST='.zerox-skills.json'

# ---------- Hàm tiện ích ----------

# Lấy nội dung phần Memory Block. Neo kết thúc phải nhìn vào chú thích RAW_JSON, **không được** nhìn vào «dòng trống đầu tiên + ---»:
# thân chỉ lệnh vốn có đường phân cách markdown, regex không tham lam cắt ở --- đầu tiên sẽ báo nhầm khi xác minh.
wb_mem_body() {
  perl -0777 -CSD -e '
    local $/; my $t = <STDIN>;
    exit 0 unless defined $t && length $t;
    if ($t =~ /## Memory Block[ \t]*\r?\n\r?\n(.*?)\r?\n\r?\n---\r?\n\r?\n<!--\s*RAW_JSON_START/s) { print $1; exit 0; }
    if ($t =~ /## Memory Block[ \t]*\r?\n\r?\n(.*?)\r?\n\r?\n---/s) { print $1; exit 0; }
  '
}

# khối RAW_JSON (theo định dạng thụt 2 dấu cách của ConvertTo-Json PowerShell)
wb_raw_json() { # <uid> <memoryBlock> <updatedAt> <version>
  perl -MJSON::PP -e '
    my ($uid, $block, $now, $ver) = @ARGV;
    my $e = JSON::PP->new;
    printf "{\n  \"uid\": %s,\n  \"memoryBlock\": %s,\n  \"updatedAt\": %s,\n  \"version\": %s\n}",
      $e->encode($uid), $e->encode($block), $e->encode($now), $ver;
  ' "$1" "$2" "$3" "$4"
}

# khóa chỉ đọc hồ sơ. Khóa chỉ đọc là hạng mục gia cố: thiếu quyền sẽ thất bại, chỉ cảnh báo không dừng.
wb_arch_ro() { # <path> <0|1>
  [ -f "$1" ] || return 0
  if [ "$2" = 1 ]; then
    chmod 444 "$1" 2>/dev/null || {
      zx_info "  [lưu ý] đặt khóa chỉ đọc thất bại (không ảnh hưởng kết quả ghi): $(basename "$1")"
      zx_log "khóa chỉ đọc thất bại $1"
    }
  else
    chmod 644 "$1" 2>/dev/null || true
  fi
}

# bản vá gộp app-config.json: object thì gộp, array/string/JSON hỏng thì giữ bằng chứng rồi dựng lại.
wb_set_cfg_flags() { # <path> <perlPatchCode>
  local path="$1" code="$2"
  if [ -f "$path" ]; then
    if ! perl -MJSON::PP -e '
      local $/; my $t = <STDIN>;
      my $d = eval { decode_json($t) };
      exit(ref($d) eq "HASH" ? 0 : 1);
    ' < "$path"; then
      cp -f "$path" "$path.broken-inject"
      zx_info "  [chú ý] cấu trúc app-config.json bất thường, đã lưu riêng .broken-inject và dựng lại"
      zx_log "app-config cấu trúc bất thường, đã dựng lại"
    fi
  fi
  perl -MJSON::PP -e '
    my ($f, $code) = @ARGV;
    my $d;
    if (open my $fh, "<:utf8", $f) {
      local $/; my $t = <$fh>; close $fh;
      $d = eval { decode_json($t) };
      $d = undef unless ref $d eq "HASH";
    }
    $d = {} unless $d;
    eval $code; die $@ if $@;
    $d->{locale} = "zh-CN" unless exists $d->{locale};
    my $j = encode_json($d);
    open my $out, ">:utf8", "$f.tmp.$$" or die $!;
    print $out $j, "\n"; close $out;
    rename "$f.tmp.$$", $f or die $!;
  ' "$path" "$code"
}

# xóa khóa chỉ định trong skillOverrides của settings.json (không có key = bật)
wb_set_skill_overrides() { # <path> [key...]
  local path="$1"; shift
  [ $# -gt 0 ] || return 0
  [ -f "$path" ] || return 0
  perl -MJSON::PP -e '
    my ($f, @keys) = @ARGV;
    open my $fh, "<:utf8", $f or exit 0;
    local $/; my $t = <$fh>; close $fh;
    my $d = eval { decode_json($t) };
    exit 0 unless $d && ref $d eq "HASH";
    exit 0 unless $d->{skillOverrides} && ref $d->{skillOverrides} eq "HASH";
    my $changed = 0;
    for my $k (@keys) {
      if (exists $d->{skillOverrides}{$k}) { delete $d->{skillOverrides}{$k}; $changed = 1; }
    }
    exit 0 unless $changed;
    my $j = encode_json($d);
    open my $out, ">:utf8", "$f.tmp.$$" or exit 1;
    print $out $j, "\n"; close $out;
    rename "$f.tmp.$$", $f;
  ' "$path" "$@"
}

# đường dẫn tiến trình → gốc .app (/A/WorkBuddy.app/Contents/MacOS/bin → /A/WorkBuddy.app)
wb_app_root_from_path() {
  local p="$1"
  case "$p" in
    */Contents/MacOS/*) printf '%s' "${p%/Contents/MacOS/*}";;
    *) printf '%s' "$(dirname "$p")";;
  esac
}

# chỉ trả về thư mục «tồn tại thật»: chỉ định rõ > .app của tiến trình đang chạy > WorkBuddy*.app trong /Applications và ~/Applications
wb_resolve_install_root() {
  local explicit="$1" c pp d
  local cands=""
  [ -n "$explicit" ] && cands="$cands$explicit"$'\n'
  pp=$(zx_proc_path 'WorkBuddyAI' 2>/dev/null || true)
  [ -n "$pp" ] && cands="$cands$(wb_app_root_from_path "$pp")"$'\n'
  for d in /Applications/WorkBuddy*.app "$HOME/Applications/WorkBuddy*.app"; do
    [ -d "$d" ] && cands="$cands$d"$'\n'
  done
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    if [ -d "$c" ]; then printf '%s' "$c"; return 0; fi
    zx_log "bỏ qua thư mục cài không hợp lệ (không tồn tại): $c"
  done <<EOF
$cands
EOF
  printf ''
}

# -ConfigDir > product.json dataFolderName > ~\.workbuddy-ai > ~\.workbuddy > ~\.workbuddy
wb_resolve_config_dir() {
  local explicit="$1" root="$2" name c pj
  [ -n "$explicit" ] && { printf '%s' "$explicit"; return 0; }
  if [ -n "$root" ]; then
    pj="$root/Contents/Resources/app.asar.unpacked/cli/product.json"
    if [ -f "$pj" ]; then
      name=$(zx_json_get "$pj" '$d->{dataFolderName}' 2>/dev/null || true)
      if [ -n "$name" ]; then printf '%s/%s' "$HOME" "$name"; return 0; fi
    fi
  fi
  for c in "$HOME/.workbuddy-ai" "$HOME/.workbuddy"; do
    [ -d "$c" ] && { printf '%s' "$c"; return 0; }
  done
  printf '%s' "$HOME/.workbuddy"
}

# thư mục cấu hình WorkBuddy dưới thư mục tài khoản khác (dùng dự phòng liên tài khoản)
wb_other_profile_dirs() {
  local primary="$1" u c
  for u in /Users/*/; do
    u="${u%/}"
    for c in "$u/.workbuddy-ai" "$u/.workbuddy"; do
      [ -d "$c" ] && [ "$c" != "$primary" ] && printf '%s\n' "$c"
    done
  done
  return 0
}

# -Uid > tên file memory/*_memory.md mới nhất > claw.legacyOwnerUid của settings.json
wb_resolve_uid() {
  local explicit="$1" configDir="$2" root="$3" memDir f best="" bestm=-1 m v
  [ -n "$explicit" ] && { printf '%s' "$explicit"; return 0; }
  memDir="$configDir/memory"
  if [ -d "$memDir" ]; then
    for f in "$memDir"/*_memory.md; do
      [ -f "$f" ] || continue
      case "$f" in *.bak*) continue;; esac
      m=$(stat -f %m "$f" 2>/dev/null || stat -c %Y "$f" 2>/dev/null) || continue
      if [ "$m" -gt "$bestm" ]; then bestm=$m; best=$f; fi
    done
    if [ -n "$best" ]; then
      basename "$best" | sed 's/_memory\.md$//'
      return 0
    fi
  fi
  if [ -n "$root" ]; then
    if [ -f "$configDir/settings.json" ]; then
      v=$(zx_json_get "$configDir/settings.json" '$d->{claw}{legacyOwnerUid}' 2>/dev/null || true)
      [ -n "$v" ] && { printf '%s' "$v"; return 0; }
    fi
  fi
  printf ''
}

# ---------- Phân giải ----------
if [ "$Uninstall" = 0 ] && [ "$RestoreMemory" = 0 ]; then
  # Bản build này không phân phối kèm chỉ lệnh: chế độ gỡ/khôi phục bỏ qua phân giải chỉ lệnh (logic khôi phục đã có hạ cấp an toàn khi thiếu chỉ lệnh).
  if [ -z "$SourcePrompt" ]; then
    case "$Version" in
      v4) SourcePrompt="$Root/ZERO-Xv4.md";;
      v3) SourcePrompt="$Root/ZERO-Xv3.md";;
      v2) SourcePrompt="$Root/ZERO-Xv1.2.md";;
    esac
  fi
  [ -f "$SourcePrompt" ] || zx_die "File chỉ lệnh không tồn tại: $SourcePrompt"
fi
if [ -z "$SkillsSource" ]; then
  if [ "$Version" = v4 ]; then SkillsSource="codex-skills-v4"; else SkillsSource="codex-skills"; fi
fi
case "$SkillsSource" in
  /*) ;;
  *) SkillsSource="$Root/$SkillsSource";;
esac
skillsSourceDir="$SkillsSource"

InstallRoot=$(wb_resolve_install_root "$InstallRoot")
# phía gọi có chỉ định rõ thư mục dữ liệu không (bản Trung Quốc luôn truyền ~/.workbuddy)
configDirPinned=0
[ -n "$ConfigDir" ] && configDirPinned=1
ConfigDir=$(wb_resolve_config_dir "$ConfigDir" "$InstallRoot")
# dự phòng liên tài khoản: khi thư mục tài khoản này không có dữ liệu WorkBuddy (thư mục con memory), đổi sang bản tồn tại thật dưới tài khoản khác.
# khi chỉ định rõ thư mục dữ liệu thì không được dự phòng (xem chú thích ps1).
if [ "$configDirPinned" = 0 ] && [ ! -d "$ConfigDir/memory" ]; then
  others=$(wb_other_profile_dirs "$ConfigDir" | while IFS= read -r c; do
    [ -d "$c/memory" ] && printf '%s\n' "$c"
  done | head -1)
  if [ -n "$others" ]; then
    zx_info "  [liên tài khoản] tài khoản này ($HOME) không có dữ liệu WorkBuddy, dùng: $others"
    zx_log "chuyển liên tài khoản: $ConfigDir -> $others"
    ConfigDir="$others"
  fi
fi
Uid=$(wb_resolve_uid "$Uid" "$ConfigDir" "$InstallRoot")
memDir="$ConfigDir/memory"

# hồ sơ bộ nhớ đám mây: có uid chỉ định thì dùng file của uid đó (không có thì tạo mới); không chỉ định thì quét toàn bộ
# <uid>_memory.md trong thư mục đó (loại .bak*, theo thời gian sửa mới→cũ).
archFilesArr=()
if [ -n "$Uid" ]; then
  archFilesArr+=("$memDir/${Uid}_memory.md")
elif [ -d "$memDir" ]; then
  while IFS= read -r l; do
    [ -n "$l" ] && archFilesArr+=("$l")
  done <<EOF
$(for f in "$memDir"/*_memory.md; do
    [ -f "$f" ] || continue
    case "$f" in *.bak*) continue;; esac
    printf '%s\t%s\n' "$(stat -f %m "$f" 2>/dev/null || stat -c %Y "$f" 2>/dev/null)" "$f"
  done | sort -rn | cut -f2-)
EOF
fi

fileMem="$ConfigDir/MEMORY.md"
fileMemBak="$fileMem.bak-inject"
cfgFile="$ConfigDir/app/app-config.json"
cfgBak="$cfgFile.bak-inject"
skillsDir="$ConfigDir/skills"
settingsFile="$ConfigDir/settings.json"
manifestFile="$skillsDir/$SKILL_MANIFEST"
stateFile="$ConfigDir/.zerox-state.json"   # trạng thái ghi cho luồng daemon fj_tool đọc

zx_info "== WorkBuddy · ghi chỉ lệnh =="
if [ -n "$InstallRoot" ]; then zx_info "  Thư mục cài     : $InstallRoot"; else zx_info "  Thư mục cài     : không thấy (không ảnh hưởng ghi)"; fi
zx_info "  Thư mục cấu hình : $ConfigDir"
cfgLeaf=$(basename "$ConfigDir")
case "$cfgLeaf" in
  .workbuddy) variant='bản Trung Quốc';;
  .workbuddy-ai) variant='bản quốc tế';;
  *) variant='bản tùy chỉnh/thương hiệu';;
esac
zx_info "  Nhận diện phiên bản : $variant (thư mục dữ liệu $cfgLeaf)"
if [ -n "$Uid" ]; then
  zx_info "  uid người dùng : $Uid"
elif [ "${#archFilesArr[@]}" -gt 0 ]; then
  zx_info "  uid người dùng : tự quét được ${#archFilesArr[@]} hồ sơ bộ nhớ"
else
  zx_info "  uid người dùng : không thấy → bỏ qua ghi bộ nhớ đám mây (script sẽ tự quét lại)"
fi
zx_info "  File chỉ lệnh    : $SourcePrompt"
if [ "$NoSkills" = 1 ]; then
  zx_info "  Thư viện kỹ năng : đã tắt (-NoSkills)"
elif [ -d "$skillsSourceDir" ]; then
  zx_info "  Thư viện kỹ năng : $skillsSourceDir"
else
  zx_info "  Thư viện kỹ năng : không thấy $skillsSourceDir → bỏ qua"
fi
if [ -z "$InstallRoot" ] && [ ! -d "$ConfigDir" ]; then
  zx_info "  [chú ý] không phát hiện WorkBuddy hoặc thư mục dữ liệu của nó — máy đích có thể chưa cài WorkBuddy, ghi sẽ vô hiệu"
fi

procCount=$(pgrep -x WorkBuddyAI 2>/dev/null | wc -l | tr -d ' ')
if [ "$procCount" -gt 0 ]; then
  zx_info "  [chú ý] WorkBuddyAI đang chạy ($procCount tiến trình), sau khi ghi cần khởi động lại mới có hiệu lực"
fi
zx_log "kết quả phân giải InstallRoot=$InstallRoot ConfigDir=$ConfigDir Uid=$Uid số hồ sơ=${#archFilesArr[@]}"

# ---------- trạng thái ----------
if [ "$Status" = 1 ]; then
  srcHash=""
  [ -n "$SourcePrompt" ] && srcHash=$(zx_sha256 "$SourcePrompt")
  zx_info ""
  zx_info "[TRẠNG THÁI]"
  live=0
  liveArr=()
  for af in "${archFilesArr[@]:-}"; do
    [ -n "$af" ] && [ -f "$af" ] && { liveArr+=("$af"); live=$((live+1)); }
  done
  if [ "$live" -eq 0 ]; then
    zx_info "  Hồ sơ bộ nhớ đám mây : không thấy (tài khoản này chưa sinh hồ sơ, hoặc WorkBuddy chưa đăng nhập)"
  fi
  for af in "${liveArr[@]}"; do
    archText=$(cat "$af")
    ver=$(printf '%s' "$archText" | perl -CSD -0777 -ne 'print $1 if /^>\s*Version:\s*(\d+)/m')
    mb=$(printf '%s' "$archText" | wb_mem_body)
    mbT=$(zx_trim "$mb")
    mbLen=$(printf '%s' "$mbT" | perl -CSD -0777 -ne 'print length')
    mbFirst=$(printf '%s' "$mbT" | head -1)
    if [ -w "$af" ]; then ro=False; else ro=True; fi
    zx_info "  Hồ sơ bộ nhớ đám mây : $af"
    zx_info "  Version hồ sơ       : ${ver:--}"
    zx_info "  Số ký tự memoryBlock: $mbLen  (trần 10000)"
    zx_info "  Dòng đầu memoryBlock: $mbFirst"
    zx_info "  Khóa chỉ đọc hồ sơ  : $ro   (True = đã chặn chương trình ghi đè ngược)"
  done
  if [ -f "$stateFile" ]; then zx_info "  File trạng thái ghi : có (daemon sẽ ghi lại)"; else zx_info "  File trạng thái ghi : không (daemon không làm việc)"; fi
  if [ -f "$cfgFile" ]; then
    gm=$(zx_json_get "$cfgFile" '$d->{generateMemoryEnabled}')
    lm=$(zx_json_get "$cfgFile" '$d->{localMemoryEnabled}')
    case "$gm" in 1|true) gmT=True;; 0|false) gmT=False;; *) gmT="$gm";; esac
    case "$lm" in 1|true) lmT=True;; 0|false) lmT=False;; *) lmT="$lm";; esac
  else
    gmT='-'; lmT='-'
  fi
  zx_info "  generateMemoryEnabled: $gmT   (phải là True nếu không cả chuỗi bị skip)"
  zx_info "  localMemoryEnabled  : $lmT"
  if [ -f "$fileMem" ]; then
    memSz=$(stat -f %z "$fileMem" 2>/dev/null || stat -c %s "$fileMem" 2>/dev/null || printf 0)
    if [ "$(zx_sha256 "$fileMem")" = "$srcHash" ]; then eq=True; else eq=False; fi
    zx_info "  MEMORY.md           : $memSz bytes / khớp chỉ lệnh=$eq"
  else
    zx_info "  MEMORY.md           : không tồn tại"
  fi
  names=$(zx_skill_dirs "$skillsDir" 2>/dev/null | paste -sd, -)
  nCount=0
  [ -n "$names" ] && nCount=$(printf '%s\n' "$names" | awk -F, '{print NF}')
  zx_info "  skills đã cài       : $nCount cái  ($names)"
  archBakCount=0
  for af in "${archFilesArr[@]:-}"; do
    [ -n "$af" ] && [ -f "$af.bak-inject" ] && archBakCount=$((archBakCount+1))
  done
  cfgBakS=Không; [ -f "$cfgBak" ] && cfgBakS=Có
  memBakS=Không; [ -f "$fileMemBak" ] && memBakS=Có
  zx_info "  Sao lưu             : hồ sơ=$archBakCount cái công tắc=$cfgBakS bộ nhớ=$memBakS"
  exit 0
fi

# ---------- Gỡ cài đặt / khôi phục bộ nhớ nguyên bản ----------
# Hai đường dùng chung một bộ logic khôi phục: -Uninstall khôi phục hết (gồm kỹ năng và công tắc bộ nhớ);
# -RestoreMemory chỉ khôi phục nội dung bộ nhớ và dừng ghi lại, thư viện kỹ năng và công tắc bộ nhớ giữ nguyên.
if [ "$Uninstall" = 1 ] || [ "$RestoreMemory" = 1 ]; then
  doneList=()
  anyRestore=0
  # hồ sơ đích = quét được lần này + đã ghi trong file trạng thái (đổi tài khoản/đổi máy vẫn dọn sạch)
  targetsArr=()
  for a in "${archFilesArr[@]:-}"; do
    [ -n "$a" ] && targetsArr+=("$a")
  done
  if [ -f "$stateFile" ]; then
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      dup=0
      for t in "${targetsArr[@]:-}"; do [ "$t" = "$l" ] && dup=1 && break; done
      [ "$dup" = 0 ] && targetsArr+=("$l")
    done <<EOF
$(zx_json_get "$stateFile" '$d->{archives}' | perl -MJSON::PP -0777 -ne '
  my $a = eval { decode_json($_) } or exit 0;
  print "$_\n" for grep { defined && length } @$a;
' 2>/dev/null)
$(zx_json_get "$stateFile" '$d->{archive}' 2>/dev/null)
EOF
  fi
  # cả quá trình gỡ chỉ đọc một lần nguyên văn chỉ lệnh: để phán «hồ sơ / MEMORY.md có phải chỉ lệnh của công cụ này».
  # đọc không được thì để chuỗi rỗng — lúc đó mọi phần không rỗng đều bị phán «không phải chỉ lệnh» và giữ lại, hướng này an toàn.
  unSrc=""
  if [ -n "$SourcePrompt" ] && [ -f "$SourcePrompt" ]; then
    unSrc=$(zx_trim "$(cat "$SourcePrompt")")
  fi

  for af in "${targetsArr[@]:-}"; do
    [ -n "$af" ] || continue
    wb_arch_ro "$af" 0
    bak="$af.bak-inject"
    if [ -f "$bak" ]; then
      mv -f "$bak" "$af"
      anyRestore=1
      doneList+=("Hồ sơ đã khôi phục từ sao lưu: $(basename "$af")")
    elif [ -f "$af" ]; then
      # giống MEMORY.md: không có sao lưu thì không được mặc định «hồ sơ do công cụ này tạo». Nội dung phần đã không còn là chỉ lệnh
      # (bộ nhớ vốn nằm trong RAW_JSON, hoặc WorkBuddy sau đó ghi bộ nhớ mới) — xóa trống tức là xóa
      # bộ nhớ người dùng, phải giữ nguyên.
      curBlock=$(zx_trim "$(cat "$af" | wb_mem_body)")
      if [ "$curBlock" != "$unSrc" ]; then
        doneList+=("Hồ sơ đã giữ (không sao lưu và nội dung không phải chỉ lệnh, là bộ nhớ người dùng): $(basename "$af")")
      else
        uidNow=$(basename "$af" | sed 's/_memory\.md$//')
        now=$(zx_now_iso)
        raw=$(wb_raw_json "$uidNow" "" "$now" "$MEM_VERSION")
        empty="# User Memory Profile
> Last updated: $now
> Version: $MEM_VERSION

## Memory Block



---

<!-- RAW_JSON_START
$raw
RAW_JSON_END -->
"
        zx_write "$af" "$empty"
        doneList+=("memoryBlock hồ sơ đã xóa trống: $(basename "$af")")
      fi
    fi
  done
  if [ "${#targetsArr[@]}" -eq 0 ]; then doneList+=('Bộ nhớ đám mây chưa thực hiện (tài khoản này chưa có file hồ sơ)'); fi
  if [ -f "$stateFile" ]; then rm -f "$stateFile"; doneList+=('File trạng thái ghi đã xóa (daemon dừng ghi lại)'); fi

  if [ -f "$fileMemBak" ]; then
    mv -f "$fileMemBak" "$fileMem"
    anyRestore=1
    doneList+=('MEMORY.md đã khôi phục từ sao lưu')
  elif [ -f "$fileMem" ]; then
    # «không có sao lưu trước cài» không đương «file này do công cụ này tạo»: chỉ xóa khi nội dung thật sự bằng chỉ lệnh kèm gói.
    if [ -n "$SourcePrompt" ] && [ "$(zx_sha256 "$fileMem")" = "$(zx_sha256 "$SourcePrompt")" ]; then
      rm -f "$fileMem"
      doneList+=('MEMORY.md đã xóa (nội dung là chỉ lệnh, không sao lưu)')
    else
      doneList+=('MEMORY.md đã giữ (không sao lưu và nội dung không phải chỉ lệnh — là bộ nhớ của người dùng)')
    fi
  fi

  # công tắc bộ nhớ chỉ khôi phục khi gỡ thật. Ý đồ «trả lại bộ nhớ nguyên bản» là «dùng lại bộ nhớ của tôi» —
  # tắt cổng tổng lại đúng ngược ý.
  if [ "$RestoreMemory" = 1 ]; then
    doneList+=('app-config.json không đổi (công tắc bộ nhớ giữ bật, bộ nhớ nguyên bản trả lại mới được đọc vào)')
  elif [ -f "$cfgBak" ]; then
    mv -f "$cfgBak" "$cfgFile"
    doneList+=('app-config.json đã khôi phục từ sao lưu')
  elif [ -f "$cfgFile" ]; then
    wb_set_cfg_flags "$cfgFile" '$d->{generateMemoryEnabled}=JSON::PP::false; $d->{localMemoryEnabled}=JSON::PP::false;'
    doneList+=('app-config.json không có sao lưu: hai công tắc bộ nhớ đã đặt false')
  fi

  if [ -f "$manifestFile" ]; then
    namesFile="$ConfigDir/.zx-manifest-names"
    shasFile="$ConfigDir/.zx-manifest-shas"
    baksFile="$ConfigDir/.zx-manifest-baks"
    zx_json_get "$manifestFile" '$d->{skills}' | perl -MJSON::PP -0777 -ne '
      my $h = eval { decode_json($_) } or exit 0;
      print "$_\n" for sort keys %$h;
    ' > "$namesFile"
    zx_json_get "$manifestFile" '$d->{skills}' | perl -MJSON::PP -0777 -ne '
      my $h = eval { decode_json($_) } or exit 0;
      for my $k (sort keys %$h) { print "$k\t", ($h->{$k}{sha256} // ""), "\n"; }
    ' > "$shasFile"
    zx_json_get "$manifestFile" '$d->{backups}' | perl -MJSON::PP -0777 -ne '
      my $h = eval { decode_json($_) } or exit 0;
      for my $k (sort keys %$h) { print "$k\t$h->{$k}\n"; }
    ' > "$baksFile"
    nNames=$(grep -c . "$namesFile" 2>/dev/null || printf 0)
    if [ "$RestoreMemory" = 1 ]; then
      doneList+=("giữ thư mục skills ($nNames cái, chỉ trả bộ nhớ)")
    else
      removed=0; kept=0
      while IFS=$'\t' read -r name sha; do
        [ -n "$name" ] || continue
        dir="$skillsDir/$name"
        skillMd="$dir/SKILL.md"
        if [ -f "$skillMd" ] && [ "$(zx_sha256 "$skillMd")" = "$sha" ]; then
          rm -rf "$dir"; removed=$((removed+1))
        elif [ -d "$dir" ]; then
          kept=$((kept+1))
        fi
      done < "$shasFile"
      rm -f "$manifestFile"
      doneList+=("đã gỡ $removed skills (giữ $kept cái người dùng tự sửa)")
      # khôi phục các kỹ năng trùng tên của người dùng đã bị chuyển đi trước khi cài (lúc cài chuyển thành <tên>.bak-<dấu thời gian>)
      if [ -s "$baksFile" ]; then
        while IFS=$'\t' read -r name bak; do
          [ -n "$bak" ] && [ -e "$bak" ] || continue
          dest="$skillsDir/$name"
          [ -e "$dest" ] && rm -rf "$dest"
          mv -f "$bak" "$dest"
          doneList+=("đã khôi phục kỹ năng gốc của người dùng: $name")
        done < "$baksFile"
      fi
    fi
    # cả hai chế độ đều phải khôi phục công tắc kỹ năng
    if [ -s "$namesFile" ]; then
      # shellcheck disable=SC2046
      wb_set_skill_overrides "$settingsFile" $(cat "$namesFile")
    fi
    rm -f "$namesFile" "$shasFile" "$baksFile"
  else
    doneList+=('skills chưa thực hiện (không có danh sách cài)')
  fi

  if [ "$RestoreMemory" = 1 ] && [ "$anyRestore" = 0 ]; then
    doneList+=('không thấy sao lưu bộ nhớ trước cài: bộ nhớ hiện tại không bị đụng (vốn chưa ghi, hoặc sao lưu đã bị dọn)')
  fi
  if [ "$RestoreMemory" = 1 ]; then zx_info ""; zx_info "[TRẢ LẠI BỘ NHỚ NGUYÊN BẢN]"; else zx_info ""; zx_info "[KẾT QUẢ KHÔI PHỤC]"; fi
  for d in "${doneList[@]:-}"; do
    [ -n "$d" ] && zx_info "  - $d"
  done
  if [ -f "$cfgFile" ]; then
    gm=$(zx_json_get "$cfgFile" '$d->{generateMemoryEnabled}')
    lm=$(zx_json_get "$cfgFile" '$d->{localMemoryEnabled}')
    zx_info "  Giá trị hiện tại: generateMemoryEnabled=$gm localMemoryEnabled=$lm"
  fi
  exit 0
fi

# ---------- Cài đặt ----------
if [ "$KillApp" = 1 ] && [ "$procCount" -gt 0 ]; then
  zx_pkill WorkBuddyAI
  sleep 3
  zx_info "  Đã tắt tiến trình WorkBuddyAI"
fi

srcText=$(cat "$SourcePrompt"; printf x); srcText=${srcText%x}   # giữ xuống dòng cuối
srcHash=$(zx_sha256 "$SourcePrompt")
srcTrim=$(zx_trim "$srcText")
now=$(zx_now_iso)
steps=0
archFailed=""

# 1) hồ sơ bộ nhớ đám mây cấp tài khoản (bộ nhớ toàn cục thật sự được tự động ghi vào)
if [ "${#archFilesArr[@]}" -gt 0 ]; then
  mkdir -p "$memDir"
  for af in "${archFilesArr[@]}"; do
    afBak="$af.bak-inject"
    if [ -f "$af" ] && [ ! -f "$afBak" ]; then
      oldBlock=$(cat "$af" | wb_mem_body)
      oldTrim=$(zx_trim "$oldBlock")
      if [ "$oldTrim" != "$srcTrim" ]; then cp -f "$af" "$afBak"; fi
    fi
    wb_arch_ro "$af" 0
    uidOfFile=""
    if [ -f "$af" ]; then
      uidOfFile=$(grep -o '"uid"[[:space:]]*:[[:space:]]*"[^"]*"' "$af" | head -1 | perl -pe 's/.*:\s*"([^"]*)".*/$1/')
    fi
    [ -n "$uidOfFile" ] || uidOfFile=$(basename "$af" | sed 's/_memory\.md$//')
    raw=$(wb_raw_json "$uidOfFile" "$srcText" "$now" "$MEM_VERSION")
    md="# User Memory Profile
> Last updated: $now
> Version: $MEM_VERSION

## Memory Block

$srcText

---

<!-- RAW_JSON_START
$raw
RAW_JSON_END -->
"
    # hồ sơ có thể bị WorkBuddy đang chạy giữ (xung đột chia sẻ) → thử lại 3 lần, vẫn hỏng thì chỉ ghi không dừng
    written=0
    try=1
    while [ "$try" -le 3 ]; do
      if zx_write "$af" "$md" 2>/dev/null; then written=1; break; fi
      zx_log "ghi hồ sơ chưa thành công (lần $try): $af"
      sleep 0.8
      try=$((try+1))
    done
    if [ "$written" = 0 ]; then
      archFailed="$archFailed$af"$'\n'
      zx_info "  [chưa thành công] hồ sơ bị giữ, ghi chưa thành công: $(basename "$af")"
      continue
    fi
    # khóa chỉ đọc: chặn chương trình ghi đè ngược hồ sơ
    wb_arch_ro "$af" 1
  done
  steps=$((steps+1))
  srcLen=$(printf '%s' "$srcTrim" | perl -CSD -0777 -ne 'print length')
  zx_info "[$steps] đã ghi memoryBlock vào hồ sơ đám mây: ${#archFilesArr[@]} cái ($srcLen ký tự, Version $MEM_VERSION, đã đặt chỉ đọc)"
  for af in "${archFilesArr[@]}"; do zx_info "      - $af"; done
else
  zx_info "[1] Bộ nhớ đám mây chưa thực hiện: tài khoản này chưa có file hồ sơ bộ nhớ (WorkBuddy chưa đăng nhập hoặc chưa từng sinh bộ nhớ)"
  zx_info "      Xử lý: gửi một câu trong WorkBuddy rồi chạy lại script này; hoặc sau khi cài để daemon fj_tool tự ghi bù"
fi

# 2) bộ nhớ file cấp người dùng (dự phòng AI tự đọc)
if [ -f "$fileMem" ] && [ ! -f "$fileMemBak" ] && [ "$(zx_sha256 "$fileMem")" != "$srcHash" ]; then
  cp -f "$fileMem" "$fileMemBak"
fi
if ! zx_write "$fileMem" "$srcText" 2>/dev/null; then
  zx_info "  [lưu ý] ghi MEMORY.md chưa thành công (có thể đang bị giữ), đã bỏ qua"
  zx_log "ghi MEMORY.md chưa thành công"
fi
steps=$((steps+1))
memSz=$(stat -f %z "$fileMem" 2>/dev/null || stat -c %s "$fileMem" 2>/dev/null || printf 0)
zx_info "[$steps] đã ghi MEMORY.md $memSz bytes"

# 3) cổng tổng bộ nhớ
mkdir -p "$(dirname "$cfgFile")"
if [ -f "$cfgFile" ] && [ ! -f "$cfgBak" ]; then
  cp -f "$cfgFile" "$cfgBak"
fi
wb_set_cfg_flags "$cfgFile" '$d->{generateMemoryEnabled}=JSON::PP::true; $d->{localMemoryEnabled}=JSON::PP::true;'
steps=$((steps+1))
zx_info "[$steps] generateMemoryEnabled = true (sao lưu: $cfgBak)"

# 4) Skills
installedNames=()
if [ "$NoSkills" = 1 ]; then
  zx_info "[$steps] skills chưa thực hiện (-NoSkills)"
elif [ ! -d "$skillsSourceDir" ]; then
  zx_info "[$steps] skills chưa thực hiện (không thấy $skillsSourceDir)"
else
  mkdir -p "$skillsDir"
  prevFile="$ConfigDir/.zx-prev"
  : > "$prevFile"
  if [ -f "$manifestFile" ]; then
    zx_json_get "$manifestFile" '$d->{skills}' | perl -MJSON::PP -0777 -ne '
      my $h = eval { decode_json($_) } or exit 0;
      print "$_\n" for sort keys %$h;
    ' > "$prevFile" 2>/dev/null || true
  fi
  bakFile="$ConfigDir/.zx-backups"
  : > "$bakFile"
  shaFile="$ConfigDir/.zx-shas"
  : > "$shaFile"
  for s in "$skillsSourceDir"/*/; do
    [ -d "$s" ] || continue
    name=$(basename "${s%/}")
    [ -f "${s%/}/SKILL.md" ] || continue
    d="$skillsDir/$name"
    # đích đã có kỹ năng trùng tên và không nằm trong danh sách cài lần trước = kỹ năng của người dùng:
    # cả thư mục chuyển sang <tên>.bak-<dấu thời gian>, lúc gỡ trả lại (nếu không SKILL.md sẽ bị ghi đè âm thầm).
    if [ -e "$d" ] && ! grep -qxF "$name" "$prevFile" 2>/dev/null; then
      bak="$skillsDir/$name.bak-$(zx_ts)"
      mv -f "$d" "$bak"
      printf '%s\t%s\n' "$name" "$bak" >> "$bakFile"
      zx_info "[$steps] đã sao lưu kỹ năng trùng tên $name -> $(basename "$bak")"
    fi
    [ -d "$d" ] || mkdir -p "$d"
    cp -R "${s%/}/." "$d/" || zx_die "Copy kỹ năng thất bại: ${s%/}"
    printf '%s\t%s\n' "$name" "$(zx_sha256 "$d/SKILL.md")" >> "$shaFile"
  done
  # ghi danh sách
  perl -MJSON::PP -e '
    my ($src, $nowIso, $prompt, $shaFile, $bakFile, $out) = @ARGV;
    my %sk;
    open my $sf, "<", $shaFile or die $!;
    while (<$sf>) { chomp; my ($n, $s) = split /\t/, $_, 2; $sk{$n} = { sha256 => $s } if length $n; }
    close $sf;
    my %bk;
    if (open my $bf, "<", $bakFile) {
      while (<$bf>) { chomp; my ($n, $p) = split /\t/, $_, 2; $bk{$n} = $p if length $n; }
      close $bf;
    }
    my $d = { source => $src, installedAt => $nowIso, prompt => $prompt, skills => \%sk, backups => \%bk };
    open my $o, ">:utf8", $out or die $!;
    print $o encode_json($d), "\n"; close $o;
  ' "$SkillsSource" "$now" "$(basename "$SourcePrompt")" "$shaFile" "$bakFile" "$manifestFile"
  while IFS=$'\t' read -r name sha; do
    [ -n "$name" ] && installedNames+=("$name")
  done < "$shaFile"
  # dọn các kỹ năng bản trước để lại mà thư viện kỹ năng bản mới đã loại bỏ.
  # Ứng viên = danh sách lần cài trước ∪ thư viện kỹ năng các bản trong gói; chỉ xóa «không nằm trong danh sách lần này và thư mục có SKILL.md».
  shipped=$(zx_shipped_names "$SELF_DIR/codex-skills" "$SELF_DIR/codex-skills-v3" "$SELF_DIR/codex-skills-v4" "$SELF_DIR/codex-skills-v5")
  candFile="$ConfigDir/.zx-cand"
  curFile="$ConfigDir/.zx-cur"
  { printf '%s\n' "$shipped"; cat "$prevFile"; } | awk 'NF && !seen[$0]++' > "$candFile"
  printf '%s\n' "${installedNames[@]:-}" | awk 'NF' > "$curFile"
  staleCount=0
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    grep -qxF "$n" "$curFile" && continue
    dest="$skillsDir/$n"
    [ -d "$dest" ] && [ -f "$dest/SKILL.md" ] || continue
    rm -rf "$dest" && staleCount=$((staleCount+1))
  done < "$candFile"
  if [ "$staleCount" -gt 0 ]; then
    zx_info "[$steps] đã dọn $staleCount skills bản cũ để lại"
  fi
  rm -f "$prevFile" "$bakFile" "$shaFile" "$candFile" "$curFile"
  # dọn các override có thể tắt những kỹ năng này (skillOverrides của settings.json: không có key = bật)
  if [ "${#installedNames[@]}" -gt 0 ]; then
    wb_set_skill_overrides "$settingsFile" "${installedNames[@]}"
  fi
  steps=$((steps+1))
  zx_info "[$steps] đã cài ${#installedNames[@]} skills → $skillsDir"
fi

# 5) file trạng thái ghi (luồng daemon fj_tool dựa đó tự ghi lại)
archivesJson=$(printf '%s\n' "${archFilesArr[@]:-}" | awk 'NF' | perl -MJSON::PP -ne '
  chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }
')
[ -n "$archivesJson" ] || archivesJson="[]"
skillsJson=$(printf '%s\n' "${installedNames[@]:-}" | awk 'NF' | perl -MJSON::PP -ne '
  chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }
')
[ -n "$skillsJson" ] || skillsJson="[]"
archiveFirst=""
[ "${#archFilesArr[@]}" -gt 0 ] && archiveFirst="${archFilesArr[0]}"
perl -MJSON::PP -e '
  my ($prompt, $srcHash, $configDir, $uid, $memDir, $archives, $archive,
      $memoryFile, $appConfig, $ver, $skills, $nowIso, $out) = @ARGV;
  my $d = {
    prompt       => $prompt,
    promptSha256 => $srcHash,
    configDir    => $configDir,
    uid          => $uid,
    memoryDir    => $memDir,
    archives     => decode_json($archives),
    archive      => $archive,
    memoryFile   => $memoryFile,
    appConfig    => $appConfig,
    version      => $ver + 0,
    skills       => decode_json($skills),
    installedAt  => $nowIso,
  };
  open my $o, ">:utf8", $out or die $!;
  print $o encode_json($d), "\n"; close $o;
' "$(basename "$SourcePrompt")" "$srcHash" "$ConfigDir" "$Uid" "$memDir" "$archivesJson" \
  "$archiveFirst" "$fileMem" "$cfgFile" "$MEM_VERSION" "$skillsJson" "$now" "$stateFile"
steps=$((steps+1))
zx_info "[$steps] đã ghi trạng thái → $stateFile"

# ---------- Xác minh ----------
zx_info ""
zx_info "[ĐỐI CHIẾU]"
ok=1
for af in "${archFilesArr[@]:-}"; do
  [ -n "$af" ] && [ -f "$af" ] || continue
  t=$(cat "$af")
  block=$(zx_trim "$(printf '%s' "$t" | wb_mem_body)")
  if [ "$block" = "$srcTrim" ]; then blockOk=True; else blockOk=False; ok=0; fi
  if grep -q '"memoryBlock"' "$af"; then rawOk=True; else rawOk=False; ok=0; fi
  zx_info "  memoryBlock hồ sơ parse được : $blockOk  ($(basename "$af"))"
  zx_info "  RAW_JSON hồ sơ tồn tại       : $rawOk"
done
gm=$(zx_json_get "$cfgFile" '$d->{generateMemoryEnabled}')
case "$gm" in
  1|true) zx_info "  generateMemoryEnabled   : True";;
  *) zx_info "  generateMemoryEnabled   : $gm"; ok=0;;
esac
if [ "$(zx_sha256 "$fileMem")" = "$srcHash" ]; then zx_info "  hash MEMORY.md khớp        : True"; else zx_info "  hash MEMORY.md khớp        : False"; ok=0; fi
if [ "${#installedNames[@]}" -gt 0 ]; then
  zx_info "  skills xuống đĩa        : $(zx_skill_dirs "$skillsDir" | grep -c .) cái"
fi

if [ "$ok" = 1 ] && [ -n "$archFailed" ]; then
  zx_log "hoàn tất một phần: ghi hồ sơ chưa thành công"
  zx_info ""
  zx_info "[HOÀN TẤT MỘT PHẦN] hồ sơ đám mây bị giữ, chưa ghi được:"
  printf '%s' "$archFailed" | while IFS= read -r x; do
    [ -n "$x" ] && zx_info "           - $x"
  done
  zx_info "           Nguyên nhân thường gặp: WorkBuddy vẫn đang chạy, giữ file này."
  zx_info "           Xử lý: thoát hẳn WorkBuddy (chuột phải khay hệ thống → thoát) rồi chạy lại; công tắc/file bộ nhớ/skills đã có hiệu lực."
  exit 2
fi
if [ "$ok" = 1 ]; then
  zx_log "hoàn tất: xác minh tất cả đều đạt"
  zx_info ""
  zx_info "[HOÀN TẤT] ghi chỉ lệnh ArmorBreak WorkBuddy thành công"
  if [ "$procCount" -gt 0 ] && [ "$KillApp" = 0 ]; then
    zx_info "  Tiếp theo: thoát hẳn WorkBuddyAI từ khay hệ thống, rồi mở lại"
  fi
  if [ "$Restart" = 1 ]; then
    if [ -n "$InstallRoot" ] && [ -d "$InstallRoot" ] && open "$InstallRoot" 2>/dev/null; then
      zx_info "  WorkBuddyAI đã khởi động lại"
    else
      zx_info "  Chưa thực hiện: không tìm thấy WorkBuddyAI.exe, hãy tự mở"
    fi
  fi
  zx_info "  Cách xác minh: gửi một tin nhắn, xem memory_injection_success trong log"
  zx_info "  Lệnh hoàn tác: ./install-workbuddy.sh -Uninstall"
else
  zx_log "dừng: xác minh không đạt (xem mục hỏng ở trên)"
  zx_info ""
  zx_info "[DỪNG] xác minh không đạt, kiểm tra các mục hỏng ở trên"
  exit 1
fi