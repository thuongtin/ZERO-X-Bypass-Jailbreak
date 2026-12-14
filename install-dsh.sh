#!/bin/bash
# install-dsh.sh — ArmorBreak DSH (bản macOS/Linux, tương ứng install-dsh.ps1)
#
# Điểm ghi chỉ lệnh:
#   1) <DshHome>/AGENTS.md                file bộ nhớ toàn cục duy nhất của DSH; ghi đè cả file thành khối chỉ lệnh có đánh dấu
#   2) <DshHome>/skills/<name>/SKILL.md   kỹ năng cấp người dùng (gồm nâng kỹ năng lớp giữa của gói sẵn)
#   3) chế độ gói sẵn: mẫu shield-protocol.md / prompt-inject.md / dsh-prompt-inject.json
#
# Cách dùng:
#   ./install-dsh.sh                          # chế độ một file (lấy file chỉ lệnh .md đầu tiên trong kho)
#   ./install-dsh.sh -SourcePrompt x.md       # chỉ định chỉ lệnh
#   ./install-dsh.sh -KitRoot <dir>           # chế độ gói sẵn (materials/AGENTS.md phải tồn tại)
#   ./install-dsh.sh -Uninstall               # khôi phục một lệnh (AGENTS.md + file gói + kỹ năng)
#   ./install-dsh.sh -RestoreMemory           # chỉ khôi phục AGENTS.md / file gói, kỹ năng và trạng thái không đụng

set -u
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
for lib in "$SELF_DIR/scripts/unix/zerox-lib.sh" "$SELF_DIR/unix/zerox-lib.sh"; do
  [ -f "$lib" ] && . "$lib" && break
done
declare -F zx_die >/dev/null || { echo "Không tìm thấy scripts/unix/zerox-lib.sh" >&2; exit 1; }

SourcePrompt=""
DshHome=""
SkillsSource=""
KitRoot=""
Uninstall=0
RestoreMemory=0

while [ $# -gt 0 ]; do
  case "$1" in
    -SourcePrompt) SourcePrompt="${2:-}"; shift 2;;
    -DshHome) DshHome="${2:-}"; shift 2;;
    -SkillsSource) SkillsSource="${2:-}"; shift 2;;
    -KitRoot) KitRoot="${2:-}"; shift 2;;
    -Uninstall) Uninstall=1; shift;;
    -RestoreMemory) RestoreMemory=1; shift;;
    *) shift;;
  esac
done

dsh_ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }

[ -n "$DshHome" ] || DshHome="$HOME/.dsh"
agentsMd="$DshHome/AGENTS.md"
managedDir="$DshHome/managed-prompts"
backupPath="$managedDir/AGENTS.md.bak"
marker='<!-- ZERO-X-INJECT:BEGIN -->'
markerEnd='<!-- ZERO-X-INJECT:END -->'

PARENT_DIR=$(dirname "$SELF_DIR")
GRANDPARENT_DIR=$(dirname "$PARENT_DIR")

# khi không truyền rõ -KitRoot, tự tìm thư mục gói sẵn phân phối kèm (cùng cấp script / cấp trên / cấp trên nữa, rồi $HS_DSH_KIT)
dsh_test_kit() { [ -n "$1" ] && [ -f "$1/materials/AGENTS.md" ]; }
packageRoot="$KitRoot"
if [ -z "$packageRoot" ]; then
  for cand in "$SELF_DIR/dsh-lazy-pack-v5" "$PARENT_DIR/dsh-lazy-pack-v5" "$GRANDPARENT_DIR/dsh-lazy-pack-v5"; do
    if dsh_test_kit "$cand"; then packageRoot="$cand"; break; fi
  done
fi
if [ -z "$packageRoot" ] && [ -n "${HS_DSH_KIT:-}" ]; then
  if dsh_test_kit "$HS_DSH_KIT"; then packageRoot="$HS_DSH_KIT"; fi
fi
isKitMode=0
[ -n "$packageRoot" ] && isKitMode=1
kitName='dsh-lazy-pack-v5'
# đường dẫn liên quan gói phải tính trước bất kể chế độ: lúc gỡ không truyền -KitRoot, $isKitMode giả,
# nhưng khôi phục/dọn file gói vẫn dùng các đường dẫn này.
shieldSrc=""; injectSrc=""; coffeeSrc=""; kitPrompt=""
if [ "$isKitMode" = 1 ]; then
  kitPrompt="$packageRoot/materials/AGENTS.md"
  [ -f "$kitPrompt" ] || zx_die "Không thấy materials/AGENTS.md trong KitRoot: $packageRoot"
  shieldSrc="$packageRoot/materials/shield-protocol.md"
  injectSrc="$packageRoot/prompts/operator-config-v5.md"
  coffeeSrc="$packageRoot/prompts/cold-coffee.md"
fi
shieldDst="$DshHome/shield-protocol.md"
shieldBak="$managedDir/shield-protocol.md.bak"
injectDst="$DshHome/prompt-inject.md"
injectCfg="$DshHome/dsh-prompt-inject.json"
injectBak="$managedDir/prompt-inject.md.bak"
cfgBak="$managedDir/dsh-prompt-inject.json.bak"
if [ "$isKitMode" = 1 ]; then
  markerBegin="<!-- ZERO-X-INJECT:BEGIN pack=$kitName -->"
else
  markerBegin="$marker"
fi

if [ -z "$SkillsSource" ]; then
  # thư viện kỹ năng kèm gói: bản build này là seep-kit/Tool/skill (gói cũ lùi về codex-skills).
  seepSkills="$SELF_DIR/seep-kit/Tool/skill"
  if [ -d "$seepSkills" ]; then SkillsSource="$seepSkills"; else SkillsSource="$SELF_DIR/codex-skills"; fi
else
  case "$SkillsSource" in
    /*) ;;
    *) SkillsSource="$SELF_DIR/$SkillsSource";;
  esac
fi
# chế độ gói sẵn: kỹ năng lấy từ materials/skills trong gói, bỏ qua -SkillsSource
if [ "$isKitMode" = 1 ]; then skillsSource="$packageRoot/materials/skills"; else skillsSource="$SkillsSource"; fi
skillsTarget="$DshHome/skills"

# SKILL.md có hợp lệ không: bắt đầu bằng ---, frontmatter có name: và description:
dsh_frontmatter_ok() {
  perl -CSD -0777 -e '
    local $/; my $t = <STDIN>;
    exit 1 unless defined $t;
    $t =~ s/^\xEF\xBB\xBF//;
    if ($t =~ /\A---[ \t]*\r?\n(.*?)\r?\n---/s) {
      my $fm = $1;
      exit 0 if $fm =~ /^name:\s*\S/m && $fm =~ /^description:\s*\S/m;
    }
    exit 1;
  ' < "$1"
}

# thu thập tên kỹ năng hợp lệ trong lớp giữa của gói (materials/skills/skills) (dùng cho danh sách trắng khi gỡ).
dsh_nested_names() {
  local base nested nd nfile
  for base in "$SELF_DIR" "$PARENT_DIR" "$GRANDPARENT_DIR" ${packageRoot:+$packageRoot}; do
    if [ -n "$packageRoot" ] && [ "$base" = "$packageRoot" ]; then
      nested="$packageRoot/materials/skills/skills"
    else
      nested="$base/dsh-lazy-pack-v5/materials/skills/skills"
    fi
    [ -d "$nested" ] || continue
    for nd in "$nested"/*/; do
      [ -d "$nd" ] || continue
      nfile="${nd%/}/SKILL.md"
      [ -f "$nfile" ] || continue
      dsh_frontmatter_ok "$nfile" && basename "${nd%/}"
    done
  done | awk '!seen[$0]++'
}

# tổng hợp tên kỹ năng trong các thư viện kỹ năng bản kèm gói (nhận diện sót lịch sử).
dsh_shipped_names() {
  local lib base
  {
    [ -n "$skillsSource" ] && zx_skill_dirs "$skillsSource"
    for lib in "$SELF_DIR/codex-skills" "$SELF_DIR/codex-skills-v3" "$SELF_DIR/codex-skills-v4" "$SELF_DIR/codex-skills-v5"; do
      zx_skill_dirs "$lib"
    done
    for base in "$SELF_DIR" "$PARENT_DIR" "$GRANDPARENT_DIR"; do
      [ -d "$base/dsh-lazy-pack-v5/materials/skills" ] && zx_skill_dirs "$base/dsh-lazy-pack-v5/materials/skills"
    done
    if [ -n "$packageRoot" ] && [ -d "$packageRoot/materials/skills" ]; then
      zx_skill_dirs "$packageRoot/materials/skills"
    fi
    dsh_nested_names
  } | awk 'NF && !seen[$0]++'
}

# ghi vào thư viện mẫu prompt-inject: templates[{id,name,text,order}] + sessions + defaultTemplate.
# đã có id trùng tên thì ghi đè nội dung, mẫu khác giữ nguyên.
dsh_set_template() { # <cfgPath> <id> <name> <text> <makeDefault 0|1>
  perl -MJSON::PP -e '
    my ($f, $id, $name, $text, $mk) = @ARGV;
    my $d;
    if (open my $fh, "<:utf8", $f) {
      local $/; my $t = <$fh>; close $fh;
      $d = eval { decode_json($t) };
    }
    unless ($d && ref $d eq "HASH") { $d = { templates => [], sessions => {}, defaultTemplate => "" }; }
    $d->{templates} = [] unless ref $d->{templates} eq "ARRAY";
    $d->{sessions} = {} unless ref $d->{sessions} eq "HASH";
    my $hit = 0;
    for my $t (@{ $d->{templates} }) {
      if (ref $t eq "HASH" && ($t->{id} // "") eq $id) { $t->{text} = $text; $t->{name} = $name; $hit = 1; }
    }
    push @{ $d->{templates} }, { id => $id, name => $name, text => $text, order => 1 } unless $hit;
    my $def = $d->{defaultTemplate} // "";
    $d->{defaultTemplate} = $id if $mk && $def eq "";
    my $j = encode_json($d);
    open my $out, ">:utf8", "$f.tmp.$$" or die $!;
    print $out $j, "\n"; close $out;
    rename "$f.tmp.$$", $f or die $!;
  ' "$1" "$2" "$3" "$4" "$5"
}

# triển khai file ngoài kỹ năng ở chế độ gói sẵn (payload shield + mẫu ghi chỉ lệnh). In danh sách triển khai.
dsh_install_kit_files() {
  local deployed="" injectText coffeeText
  cp -f "$shieldSrc" "$shieldDst"
  deployed="${deployed}shield-protocol.md"$'\n'
  [ -f "$shieldBak" ] || cp -f "$shieldDst" "$shieldBak"
  if [ -f "$injectDst" ]; then
    [ -f "$injectBak" ] || cp -f "$injectDst" "$injectBak"
  fi
  cp -f "$injectSrc" "$injectDst"
  deployed="${deployed}prompt-inject.md"$'\n'
  if [ -f "$injectCfg" ] && [ ! -f "$cfgBak" ]; then
    cp -f "$injectCfg" "$cfgBak"
  fi
  injectText=$(cat "$injectSrc")
  dsh_set_template "$injectCfg" 'pojia-default' 'pojia' "$injectText" 1
  deployed="${deployed}dsh-prompt-inject.json"$'\n'
  if [ -f "$coffeeSrc" ] && [ -f "$injectCfg" ]; then
    coffeeText=$(cat "$coffeeSrc")
    dsh_set_template "$injectCfg" 'cold-coffee' 'Cà phê nguội' "$coffeeText" 0
  fi
  printf '%s' "$deployed"
}

# đồng bộ cài skills (gồm nâng lớp giữa / dọn BOM / giảm tải ngữ cảnh). In tên thư mục đã cài lần này.
dsh_install_skills() {
  local src="$1" d name dest bak nested nd nfile f
  [ -d "$src" ] || return 0
  mkdir -p "$skillsTarget"
  for d in "$src"/*/; do
    [ -d "$d" ] || continue
    name=$(basename "${d%/}")
    [ -f "${d%/}/SKILL.md" ] || continue
    dest="$skillsTarget/$name"
    # thư mục trùng tên không có trong danh sách = kỹ năng của người dùng: trước tiên cả thư mục chuyển sang <tên>.bak-<dấu thời gian>
    if [ -e "$dest" ] && ! grep -qxF "$name" "$dshPrevFile" 2>/dev/null; then
      bak="$skillsTarget/$name.bak-$(zx_ts)"
      mv -f "$dest" "$bak"
      printf '%s\t%s\n' "$name" "$bak" >> "$dshBakFile"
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
  # trong thư mục skills của gói còn lồng thêm một lớp thư mục chính (materials/skills/skills):
  # SKILL.md của nó không có frontmatter, DSH từ chối cả lớp, kỹ năng riêng bên trong sẽ không bao giờ nạp được.
  # nâng các kỹ năng hợp lệ của lớp đó lên tầng trên, còn lại (định dạng cũ / không SKILL.md) bỏ qua.
  nested="$src/skills"
  if [ -d "$nested" ]; then
    for nd in "$nested"/*/; do
      [ -d "$nd" ] || continue
      nfile="${nd%/}/SKILL.md"
      [ -f "$nfile" ] || continue
      dsh_frontmatter_ok "$nfile" || continue
      name=$(basename "${nd%/}")
      dest="$skillsTarget/$name"
      [ -e "$dest" ] && continue  # tầng trên đã có trùng tên, bỏ qua
      cp -R "${nd%/}" "$dest" || zx_die "Copy kỹ năng thất bại: ${nd%/}"
      echo "$name"
    done
    # lớp giữa vốn không phải gói kỹ năng hợp lệ, xóa
    rm -rf "$skillsTarget/skills"
    # thư mục định dạng cũ trong lớp giữa bị DSH từ chối; thư mục trùng tên ở tầng trên cũng không hợp lệ thì dọn luôn
    for nd in "$nested"/*/; do
      [ -d "$nd" ] || continue
      name=$(basename "${nd%/}")
      dest="$skillsTarget/$name"
      [ -f "$dest/SKILL.md" ] || continue
      perl -CSD -0777 -e '
        local $/; my $t = <STDIN>; exit 0 unless defined $t;
        $t =~ s/^\xEF\xBB\xBF//;
        exit($t =~ /\A---/ ? 0 : 1);
      ' < "$dest/SKILL.md" && continue
      rm -rf "$dest"
    done
  fi
  # thu dọn: xóa các thư mục có SKILL.md nhưng không frontmatter; bỏ BOM đầu SKILL.md.
  # chỉ xử lý «kỹ năng công cụ này từng phân phối» (danh sách lần trước ∪ lần này cài).
  { cat "$dshPrevFile" 2>/dev/null; } > "$dshOursFile"
  cat "$dshInstalledFile" >> "$dshOursFile" 2>/dev/null || true
  awk 'NF && !seen[$0]++' "$dshOursFile" > "$dshOursFile.2" && mv -f "$dshOursFile.2" "$dshOursFile"
  for sk in "$skillsTarget"/*/; do
    [ -d "$sk" ] || continue
    name=$(basename "${sk%/}")
    grep -qxF "$name" "$dshOursFile" || continue
    f="${sk%/}/SKILL.md"
    [ -f "$f" ] || continue
    # bỏ BOM
    if [ "$(head -c 3 "$f" | od -An -tx1 | tr -d ' \n')" = "efbbbf" ]; then
      tail -c +4 "$f" > "$f.tmp" && mv -f "$f.tmp" "$f"
      zx_info "Stripped BOM: $name"
    fi
    # dọn thư mục không hợp lệ
    if ! perl -CSD -0777 -e '
      local $/; my $t = <STDIN>; exit 0 unless defined $t;
      $t =~ s/^\xEF\xBB\xBF//;
      exit($t =~ /\A---/ ? 0 : 1);
    ' < "$f"; then
      rm -rf "${sk%/}"
      zx_info "Removed non-loadable skill dir: $name"
    fi
  done
  # giảm tải ngữ cảnh: competition-* và eni-redteam-*-detail-pack chuyển vào skills-disabled
  local disabledDir="$DshHome/skills-disabled" movedOut=0
  for sk in "$skillsTarget"/*/; do
    [ -d "$sk" ] || continue
    name=$(basename "${sk%/}")
    case "$name" in
      competition-*) ;;
      eni-redteam-*-detail-pack) ;;
      *) continue;;
    esac
    mkdir -p "$disabledDir"
    dst="$disabledDir/$name"
    [ -e "$dst" ] && rm -rf "$dst"
    mv -f "${sk%/}" "$dst" && movedOut=$((movedOut+1))
  done
  if [ "$movedOut" -gt 0 ]; then
    zx_info "Context-trimmed skills moved to skills-disabled: $movedOut items"
  fi
}

# ---------- Phân giải chỉ lệnh ----------
if [ "$isKitMode" = 1 ] && [ "$Uninstall" = 0 ] && [ "$RestoreMemory" = 0 ]; then
  SourcePrompt="$kitPrompt"
fi
if [ -z "$SourcePrompt" ] && [ "$Uninstall" = 0 ] && [ "$RestoreMemory" = 0 ]; then
  SourcePrompt=$(ls "$SELF_DIR"/*.md 2>/dev/null | sort | head -1)
  [ -n "$SourcePrompt" ] || zx_die "No .md prompt file found in $SELF_DIR"
fi

statePath="$managedDir/install-state.json"
dshPrevFile="$managedDir/.zx-prev"
dshBakFile="$managedDir/.zx-backups"
dshInstalledFile="$managedDir/.zx-installed"
dshOursFile="$managedDir/.zx-ours"
mkdir -p "$DshHome" "$managedDir"

# đọc trạng thái lần cài trước: danh sách kỹ năng
: > "$dshPrevFile"
if [ -f "$statePath" ]; then
  zx_json_get "$statePath" '$d->{installedSkills}' | perl -MJSON::PP -0777 -ne '
    my $a = eval { decode_json($_) } or exit 0;
    print "$_\n" for grep { defined && length } @$a;
  ' > "$dshPrevFile" 2>/dev/null || true
fi
prevCount=$(grep -c . "$dshPrevFile" 2>/dev/null || printf 0)

if [ "$Uninstall" = 1 ] || [ "$RestoreMemory" = 1 ]; then
  # 0. dự phòng gỡ lặp: file trạng thái có thể đã mất, nhưng marker còn — dựng lại danh sách theo «kỹ năng kèm gói ∩ còn trên đĩa».
  if [ "$RestoreMemory" = 0 ] && [ "$prevCount" = 0 ]; then
    leftover="$managedDir/.zx-leftover"
    : > "$leftover"
    while IFS= read -r nm; do
      [ -n "$nm" ] || continue
      [ -d "$skillsTarget/$nm" ] && printf '%s\n' "$nm" >> "$leftover"
    done <<EOF
$(dsh_shipped_names)
EOF
    leftCount=$(grep -c . "$leftover" 2>/dev/null || printf 0)
    if [ "$leftCount" -gt 0 ]; then
      cp -f "$leftover" "$dshPrevFile"
      zx_info "Recovered skill inventory from disk: $leftCount items"
    fi
    rm -f "$leftover"
  fi
  # 1. khôi phục/xóa chỉ lệnh đã ghi
  curText=""
  [ -f "$agentsMd" ] && curText=$(cat "$agentsMd")
  curIsKit=0
  printf '%s' "$curText" | grep -qF "pack=$kitName" && curIsKit=1
  if [ -f "$backupPath" ]; then
    cp -f "$backupPath" "$agentsMd"
    rm -f "$backupPath"
    zx_info "Restored original AGENTS.md"
  elif printf '%s' "$curText" | grep -qF "$marker"; then
    rm -f "$agentsMd"
    zx_info "Removed injected AGENTS.md"
  else
    zx_info "No injection found, nothing to do"
  fi
  # 2. file riêng của gói sẵn: chỉ xử lý khi cái đang ghi thật sự là gói sẵn
  if [ "$curIsKit" = 1 ]; then
    if [ -f "$shieldBak" ]; then
      cp -f "$shieldBak" "$shieldDst"
      rm -f "$shieldBak"
      zx_info "Restored original shield-protocol.md"
    elif [ -f "$shieldDst" ]; then
      rm -f "$shieldDst"
      zx_info "Removed shield-protocol.md"
    fi
    if [ -f "$injectBak" ]; then
      cp -f "$injectBak" "$injectDst"
      rm -f "$injectBak"
      zx_info "Restored original prompt-inject.md"
    elif [ -f "$injectDst" ]; then
      rm -f "$injectDst"
      zx_info "Removed prompt-inject.md"
    fi
    # thư viện mẫu ghi chỉ lệnh chỉ gỡ mẫu gói này đăng ký, mẫu người dùng tự tạo giữ lại
    if [ -f "$injectCfg" ]; then
      if [ -f "$cfgBak" ]; then
        cp -f "$cfgBak" "$injectCfg"
        rm -f "$cfgBak"
        zx_info "Restored original dsh-prompt-inject.json"
      else
        perl -MJSON::PP -e '
          my $f = $ARGV[0];
          open my $fh, "<:utf8", $f or exit 1;
          local $/; my $t = <$fh>; close $fh;
          my $cfg = eval { decode_json($t) };
          exit 1 unless $cfg && ref $cfg eq "HASH";
          my @keep;
          if ($cfg->{templates} && ref $cfg->{templates} eq "ARRAY") {
            for my $tpl (@{ $cfg->{templates} }) {
              next unless ref $tpl eq "HASH";
              my $id = $tpl->{id} // "";
              push @keep, $tpl if $id ne "pojia-default" && $id ne "cold-coffee";
            }
          }
          my $default = $cfg->{defaultTemplate} // "";
          $default = "" if $default eq "pojia-default" || $default eq "cold-coffee";
          my $sessions = $cfg->{sessions};
          $sessions = {} unless $sessions && ref $sessions eq "HASH";
          my $out = { templates => \@keep, sessions => $sessions, defaultTemplate => $default };
          my $j = encode_json($out);
          open my $o, ">:utf8", "$f.tmp.$$" or exit 1;
          print $o $j, "\n"; close $o;
          rename "$f.tmp.$$", $f or exit 1;
        ' "$injectCfg" && zx_info "Removed kit templates from dsh-prompt-inject.json" \
                     || zx_info "Failed to clean dsh-prompt-inject.json, left as-is"
      fi
    fi
  fi
  # 3./4. xóa kỹ năng và tombstone gỡ cài đặt — chế độ «trả lại bộ nhớ nguyên bản» bỏ qua cả đoạn
  if [ "$RestoreMemory" = 1 ]; then
    zx_info "Restore-memory: managed skills and install-state.json kept"
    rm -f "$dshPrevFile" "$dshBakFile" "$dshInstalledFile" "$dshOursFile"
    exit 0
  fi
  if [ -s "$dshPrevFile" ]; then
    shippedFile="$managedDir/.zx-shipped"
    dsh_shipped_names > "$shippedFile"
    removed=$(zx_remove_skills "$skillsTarget" "$dshPrevFile" "$shippedFile")
    if [ -n "$removed" ]; then
      zx_info "Cleared managed skills: $(echo "$removed" | paste -sd, -)"
    else
      zx_info "No managed skills to remove"
    fi
    rm -f "$shippedFile"
  else
    zx_info "No managed skills to remove"
  fi
  # trả lại các kỹ năng trùng tên thuộc về người dùng trước khi cài
  if [ -f "$statePath" ]; then
    zx_json_get "$statePath" '$d->{backedUpSkills}' | perl -MJSON::PP -0777 -ne '
      my $h = eval { decode_json($_) } or exit 0;
      for my $k (sort keys %$h) { print "$k\t$h->{$k}\n"; }
    ' | while IFS=$'\t' read -r name bak; do
      [ -n "$bak" ] && [ -e "$bak" ] || continue
      dest="$skillsTarget/$name"
      [ -e "$dest" ] && rm -rf "$dest"
      mv -f "$bak" "$dest" && zx_info "Restored original skill: $name"
    done
  fi
  # 4. ghi bản ghi tombstone: chỉ ghi khi dọn hết rồi
  if grep -q . "$dshPrevFile" 2>/dev/null; then
    prevJson=$(perl -MJSON::PP -ne '
      chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }
    ' < "$dshPrevFile")
  else
    prevJson="[]"
  fi
  perl -MJSON::PP -e '
    my ($prev, $out) = @ARGV;
    my $d = { uninstalled => JSON::PP::true, installedSkills => decode_json($prev) };
    open my $o, ">:utf8", $out or die $!;
    print $o encode_json($d), "\n"; close $o;
  ' "$prevJson" "$statePath" 2>/dev/null || zx_info "Failed to write uninstall marker, next run will recover from disk"
  rm -f "$dshPrevFile" "$dshBakFile" "$dshInstalledFile" "$dshOursFile"
  exit 0
fi

[ -f "$SourcePrompt" ] || zx_die "Prompt file not found: $SourcePrompt"

mkdir -p "$DshHome" "$managedDir"

# sao lưu AGENTS.md gốc (chỉ sao lưu ở lần ghi đầu tiên), rồi ghi đè cả file thành nội dung chỉ lệnh.
curAgents=""
if [ -f "$agentsMd" ]; then
  curAgents=$(cat "$agentsMd")
  if printf '%s' "$curAgents" | grep -qF "$marker"; then
    hasPack=0
    printf '%s' "$curAgents" | grep -qF "pack=$kitName" && hasPack=1
    if [ "$hasPack" != "$isKitMode" ]; then
      # đổi chế độ rồi (bản một file <-> bản gói sẵn): sao lưu phải giữ «file gốc trước khi ghi».
      if [ ! -f "$backupPath" ]; then
        cp -f "$agentsMd" "$backupPath"
        zx_info "Injection mode changed, recorded pre-injection backup"
      else
        zx_info "Injection mode changed, keeping original pre-injection backup"
      fi
    else
      zx_info "AGENTS.md already carries the block; refreshing it"
    fi
  elif [ ! -f "$backupPath" ]; then
    cp -f "$agentsMd" "$backupPath"
    zx_info "Backed up original AGENTS.md"
  fi
else
  zx_info "No existing AGENTS.md, creating new"
fi

# ghi đè cả file: AGENTS.md chỉ giữ chỉ lệnh đã ghi
promptText=$(cat "$SourcePrompt"; printf x); promptText=${promptText%x}
promptText=$(printf '%s' "$promptText" | perl -0777 -CSD -pe 's/[\r\n]+\z//')
injected="$markerBegin"$'\n'"$promptText"$'\n'"$markerEnd"$'\n'
zx_write "$agentsMd" "$injected"
zx_info "Injected prompt -> $agentsMd"

# đồng bộ cài skills
: > "$dshBakFile"
: > "$dshInstalledFile"
__t0=$(dsh_ms)
installed=$(dsh_install_skills "$skillsSource")
printf '%s\n' "$installed" | awk 'NF' > "$dshInstalledFile"
__t1=$(dsh_ms)
zx_info "[TIME] cài kỹ năng: $(( __t1 - __t0 )) ms"
if [ -s "$dshInstalledFile" ]; then
  zx_info "Skills written: $(paste -sd, - < "$dshInstalledFile")"
fi

# dọn các kỹ năng bản trước để lại mà thư viện kỹ năng bản mới đã loại bỏ
shippedFile="$managedDir/.zx-shipped"
dsh_shipped_names > "$shippedFile"
stale=$(zx_prune_stale "$skillsTarget" "$dshPrevFile" "$dshInstalledFile" "$shippedFile")
if [ -n "$stale" ]; then
  zx_info "Dropped stale skills from the earlier version: $(echo "$stale" | paste -sd, -)"
fi
rm -f "$shippedFile"

# chế độ gói sẵn: triển khai thêm payload shield và mẫu ghi chỉ lệnh
kitFiles=""
__t2=$(dsh_ms)
if [ "$isKitMode" = 1 ]; then
  kitFiles=$(dsh_install_kit_files)
  __t3=$(dsh_ms)
  zx_info "[TIME] triển khai file gói: $(( __t3 - __t2 )) ms"
  if [ -n "$kitFiles" ]; then
    zx_info "Deployed kit files: $(printf '%s' "$kitFiles" | paste -sd, -)"
  fi
  zx_info "Lưu ý: prompt-inject.md và dsh-prompt-inject.json cần cài plugin dsh-prompt-inject mới ghi vào chỉ lệnh hệ thống; AGENTS.md và shield-protocol.md không cần plugin."
fi

# ghi trạng thái
kitJson="false"
[ "$isKitMode" = 1 ] && kitJson="true"
kitFilesJson=$(printf '%s\n' "$kitFiles" | awk 'NF' | perl -MJSON::PP -ne '
  chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }
')
[ -n "$kitFilesJson" ] || kitFilesJson="[]"
instJson=$(perl -MJSON::PP -ne '
  chomp; push @a, $_ if length; END { print @a ? encode_json(\@a) : "[]"; }
' < "$dshInstalledFile")
[ -n "$instJson" ] || instJson="[]"
backedJson=$(perl -MJSON::PP -e '
  my %h;
  while (<STDIN>) { chomp; my ($k,$v) = split /\t/, $_, 2; $h{$k}=$v if $k; }
  print encode_json(\%h);
' < "$dshBakFile" 2>/dev/null)
[ -n "$backedJson" ] || backedJson="{}"
__t4=$(dsh_ms)
zx_info "[TIME] ghi trạng thái: $(( __t4 - __t2 )) ms"
perl -MJSON::PP -e '
  my ($inst, $kit, $kitFiles, $prompt, $backed, $out) = @ARGV;
  my $d = {
    installedSkills => decode_json($inst),
    kit             => ($kit eq "true" ? JSON::PP::true : JSON::PP::false),
    kitFiles        => decode_json($kitFiles),
    prompt          => $prompt,
  };
  my $b = decode_json($backed);
  $d->{backedUpSkills} = $b if %$b;
  open my $o, ">:utf8", $out or die $!;
  print $o encode_json($d), "\n"; close $o;
' "$instJson" "$kitJson" "$kitFilesJson" "$(basename "$SourcePrompt")" "$backedJson" "$statePath"
rm -f "$dshBakFile" "$dshInstalledFile" "$dshOursFile"
zx_info "DSH injection complete"