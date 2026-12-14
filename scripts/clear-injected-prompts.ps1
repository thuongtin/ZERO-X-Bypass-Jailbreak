# =============================================================================
#  ZERO-X ArmorBreak · Xóa toàn bộ chỉ lệnh đã tiêm (không chỉ lệnh)
#
#  Mỗi mục tiêu (codex / zcode / cursor / opencode / claude / workbuddy / dsh / doubao)
#  đều có bộ script cài riêng, mỗi nơi một điểm tiêm. Script này khôi phục tất cả về trạng thái "chưa từng tiêm chỉ lệnh nào".
#
#  Quy tắc an toàn (ràng buộc cứng, khi sửa script đừng nới lỏng):
#    * Kiểu whitelist: chỉ xử lý các điểm tiêm liệt kê rõ bên dưới, không "quét thấy giống là xóa".
#    * AGENTS.md / CLAUDE.md chỉ gỡ theo khối marker; file không có marker không đụng một byte.
#    * managed-prompts là thư mục riêng của công cụ này, xóa trắng cả thư mục chỉ lệnh.
#    * .bak không phải chỉ lệnh — đó là backup nguyên văn người dùng trước khi tiêm. Phải xác minh nó thật sạch
#      (không chứa dấu vết tiêm) mới được dùng để khôi phục; backup mà bản thân là tiêm cũ thì khôi phục equal chưa gỡ, loại đó xóa thẳng.
#      (logic gỡ của install-claude.ps1 viết riêng đúng điều này.)
#    * Hồ sơ bộ nhớ WorkBuddy chỉ dọn nội dung đoạn «## Memory Block», bản thân file hồ sơ, uid và
#      RAW_JSON đều giữ — đó là file của WorkBuddy, không phải của ta.
#    * Mặc định dry-run trước, thêm -Apply mới xóa thật.
#
#  Cách dùng:
#    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\clear-injected-prompts.ps1
#    powershell ... -File scripts\clear-injected-prompts.ps1 -Apply
# =============================================================================
[CmdletBinding()]
param(
  [switch]$Apply,
  [int]$ScanDepth = 4,
  # Chỉ xử lý mục tiêu chỉ định (codex / zcode / claude / dsh / workbuddy / cursor).
  # Để rỗng = tất cả. Trong app bấm "gỡ" từng mục tiêu sẽ truyền mục tiêu đó, tránh dọn lan mục khác.
  [string[]]$Targets = @(),
  # Chỉ in đường dẫn các "mục cần xóa" theo dòng (mỗi dòng một đường tuyệt đối), cho chương trình như
  # verify-uninstall.ps1 phân tích. Không có switch này thì hành vi y như cũ. Nhờ vậy "gì tính là chỉ lệnh" chỉ có một chỗ phán, không hai kết luận đánh nhau.
  [switch]$ListOnly
)

$ErrorActionPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

# Ở chế độ -File, `-Targets codex,zcode` vào như "một chuỗi" (PowerShell không tự tách theo dấu phẩy),
# kết quả Want() trả false với mọi mục tiêu — script không làm gì nhưng báo "không phát hiện dấu vết chỉ lệnh tiêm nào".
# Âm tính giả im lặng nguy hiểm hơn báo lỗi, ở đây tách một lần cho hết.
$Targets = @($Targets | ForEach-Object { $_ -split ',' } | Where-Object { $_ } | Select-Object -Unique)

$mode = if ($Apply) { 'APPLY (xóa thật)' } else { 'DRY-RUN (chỉ xem không xóa, thêm -Apply để chạy)' }
$H = $env:USERPROFILE
$plan = New-Object System.Collections.Generic.List[object]
$kept = New-Object System.Collections.Generic.List[string]

# SHA256 tính thẳng bằng .NET: không phụ thuộc module Microsoft.PowerShell.Utility.
# Một số môi trường khởi động (đường module bị đổi / module bị policy chặn) thì Get-FileHash báo "không nhận dạng là cmdlet".
function Get-Sha256([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = [System.IO.File]::OpenRead($Path)
    try { $bytes = $sha.ComputeHash($fs) } finally { $fs.Dispose(); $sha.Dispose() }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '')
}
function Plan([string]$kind, [string]$path, [string]$note, [string]$src = '') {
  $script:plan.Add([pscustomobject]@{ Kind = $kind; Path = $path; Note = $note; Src = $src })
}
function Keep([string]$what) { $script:kept.Add($what) }

# Phán định dấu vết tiêm — phép phán này quyết định thẳng "khôi phục nguyên văn" hay "xóa như tiêm", phán sai là mất dữ liệu người dùng.
# Hai tầng tiêu chí:
#   1) Marker cứng: dòng đặc trưng của khối tiêm/thân chỉ lệnh, khớp là tiêm
#   2) So nội dung: lấy mấy dòng dài nhất trong file ứng viên đi tìm trong chỉ lệnh kèm gói, thấy là thân chỉ lệnh.
#      Tầng này để phủ "tiêm bản cũ" — chỉ lệnh bản cũ không có dòng marker bản mới, chỉ tầng 1 không nhận ra,
#      kết quả lấy một tiêm cũ thành "nguyên văn người dùng" khôi phục về, equal chưa gỡ (đã từng vấp).
# Chỉ nhận nội dung "xuất hiện từng chữ trong chỉ lệnh kèm gói", ghi chú riêng của người dùng không bị phán nhầm.
$script:BundledPrompts = $null
function Get-BundledPrompts {
  if ($null -ne $script:BundledPrompts) { return $script:BundledPrompts }
  $root = Split-Path -Parent $PSScriptRoot   # scripts\.. = gốc dự án / resources sau đóng gói
  $list = @()
  foreach ($pat in 'ZERO-X*.md', 'gpt-6-astra-v1\*.md', 'gpt-*.md') {
    foreach ($f in @(Get-ChildItem -LiteralPath $root -Filter $pat -File -Recurse -Depth 1 -ErrorAction SilentlyContinue)) {
      try { $list += [pscustomobject]@{ Name = $f.Name; Text = [IO.File]::ReadAllText($f.FullName) } } catch { }
    }
  }
  $script:BundledPrompts = $list
  return $list
}
# Phán "đoạn văn này chính là chỉ lệnh của công cụ này". Tiêu chí giống hệt Test-InjectionArtifact,
# chỉ tác động lên chuỗi: khối bộ nhớ WorkBuddy phải phán "nội dung đoạn" trước khi ghi về — RAW_JSON trong hồ sơ
# chứa bộ nhớ người dùng, mang cả file đi phán sẽ kéo nó vào theo.
function Test-InjectionText([string]$t) {
  if ([string]::IsNullOrWhiteSpace($t)) { return $false }
  # 1) Marker cứng
  if ($t -match 'INJECT:BEGIN' -or $t -match 'ZERO-X破甲注入开始' -or $t -match 'từ kích hoạt（ngoại lệ duy nhất') { return $true }
  # 2) So từng chữ với chỉ lệnh kèm gói (lấy 8 dòng dài nhất, xem ghi chú ngưỡng bên dưới)
  $prompts = Get-BundledPrompts
  if ($prompts.Count -eq 0) { return $false }
  $lines = @($t -split "\r?\n" | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -ge 20 } |
             Sort-Object Length -Descending | Select-Object -First 8)
  if ($lines.Count -eq 0) { return $false }
  $best = 0
  foreach ($bp in $prompts) {
    $n = 0
    foreach ($l in $lines) { if ($bp.Text.Contains($l)) { $n++ } }
    if ($n -gt $best) { $best = $n }
  }
  # Ngưỡng 3 dòng, hiệu chỉnh bằng thực nghiệm: chỉ lệnh cũ thật 8/8, tiêm của sản phẩm khác chỉ 1/8 (sản phẩm khác
  # cùng tác giả dùng chung đoạn mẫu few-shot), file của người dùng 0/8. Lấy 1 dòng làm ngưỡng sẽ đi xóa file tiêm
  # của công cụ khác — đó là vượt phạm vi, không phải gỡ.
  return ($best -ge 3)
}
function Test-InjectionArtifact([string]$path) {
  try { $t = [IO.File]::ReadAllText($path) } catch { return $false }
  return (Test-InjectionText $t)
}
# Khi gỡ khối tiêm ra chỉ còn khoảng trắng / comment hỏng (ví dụ "<!--" để lại khi tiêm cắt cụt file),
# coi là "tệp này vốn do ta tạo", nên khôi phục backup thay vì để lại mẩu rác này
function Test-Trivial([string]$text) {
  return ([string]::IsNullOrWhiteSpace($text) -or $text.Trim() -match '^(<!--|-->|<!---->|\s)*$')
}
# "Backup tệp chính công cụ này để trước khi tiêm, và tệp chính đã khôi phục sạch" — khi cả hai cùng đúng thì backup hết việc.
# Hai điều kiện cứng, thiếu một không được:
#   1) Đặt tên phải theo format của công cụ này: <tệp chính>.backup-<yyyyMMdd-HHmmss> / .bak_<yyyyMMdd_HHmmss>.
#      Backup người dùng tự đặt tên (AGENTS.md.bak-routing-fix kiểu đó) không khớp, vĩnh viễn không đụng.
#   2) Tệp chính không được còn dấu vết tiêm nào. Tệp chính còn mang tiêm = backup là căn cứ khôi phục duy nhất, giữ.
function Test-SpentBackup([string]$path) {
  $dir = Split-Path -Parent $path
  $name = Split-Path -Leaf $path
  $m = [regex]::Match($name, '^(?<main>.+?)\.(backup|bak)[-_.]\d{8}')
  if (-not $m.Success) { return $false }
  # Chỉ nhận hai tệp chính mà công cụ này thực sự tiêm. Tên khác không đụng —
  # `<tên>.bak-<8 chữ số>` là cách đặt backup rất phổ biến, kiểu config.toml.bak-20260420-125143
  # là backup của người dùng/công cụ khác, khớp theo format sẽ kéo cả chúng vào.
  $mainName = $m.Groups['main'].Value
  if ($mainName -ne 'AGENTS.md' -and $mainName -ne 'CLAUDE.md') { return $false }
  $mainPath = Join-Path $dir $mainName
  if (-not (Test-Path -LiteralPath $mainPath)) { return $false }
  $t = ''
  try { $t = [IO.File]::ReadAllText($mainPath) } catch { return $false }
  return (-not ($t -match 'ZERO-X破甲注入|INJECT:BEGIN|CTF-LAB-2\.0'))
}

Write-Host ("=== Xóa toàn bộ chỉ lệnh đã tiêm [{0}] ===" -f $mode) -ForegroundColor Cyan
Write-Host ''

# Thư mục cấu hình Codex. Không hardcode ~/.codex: người dùng có thể trỏ CODEX_HOME sang ổ khác
# (cách thường gặp khi ổ C cạn chỗ), cũng có thể đặt .codex thẳng vào gốc một ổ nào đó.
# Thứ tự khớp codexHome() trong electron/main.cjs.
function Resolve-CodexHome {
  if ($env:CODEX_HOME -and (Test-Path -LiteralPath $env:CODEX_HOME)) { return $env:CODEX_HOME }
  $def = Join-Path $H '.codex'
  if (Test-Path -LiteralPath $def) { return $def }
  try {
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
      if ($d.DriveType -eq [IO.DriveType]::Fixed -and $d.IsReady) {
        $p = Join-Path $d.RootDirectory.FullName '.codex'
        if (Test-Path -LiteralPath $p) { return $p }
      }
    }
  } catch { }
  return $def
}
$codexHome = Resolve-CodexHome
$allHomes = [ordered]@{
  codex    = $codexHome
  zcode    = (Join-Path $H '.zcode')
  claude   = (Join-Path $H '.claude')
  dsh      = (Join-Path $H '.dsh')
  # Thư mục cấu hình toàn cục của OpenCode (khớp cách giải của install-opencode.ps1)
  opencode = $(if ($env:XDG_CONFIG_HOME) { Join-Path $env:XDG_CONFIG_HOME 'opencode' } else { Join-Path $H '.config\opencode' })
}
function Want([string]$name) {
  return ($Targets.Count -eq 0) -or ($Targets -contains $name)
}
$homes = [ordered]@{}
foreach ($k in $allHomes.Keys) { if (Want $k) { $homes[$k] = $allHomes[$k] } }

# -----------------------------------------------------------------------------
# 1. managed-prompts: thực thể chỉ lệnh + backup trước khi cài
# -----------------------------------------------------------------------------
Write-Host '[1/5] managed-prompts (thực thể chỉ lệnh + backup trước khi cài)'
$restoreTargets = New-Object System.Collections.Generic.List[string]
foreach ($k in $homes.Keys) {
  $mp = Join-Path $homes[$k] 'managed-prompts'
  if (-not (Test-Path -LiteralPath $mp)) { continue }
  $files = @(Get-ChildItem -LiteralPath $mp -Force -ErrorAction SilentlyContinue)
  if ($files.Count -eq 0) { continue }
  foreach ($f in $files) {
    # Đặt tên backup: <tên gốc>.bak / .bak_20260101 / .backup-xxx
    if ($f.Name -match '^(?<base>.+?)\.(bak|backup)([_.-].*)?$') {
      $baseName = $Matches['base']
      $target = Join-Path $homes[$k] $baseName
    if (Test-InjectionArtifact $f.FullName) {
        # Backup bản thân là tiêm cũ: khôi phục nó equal chưa gỡ, xóa thẳng
        Plan 'Xóa (backup vốn là tiêm cũ)' $f.FullName ''
      } else {
        $restoreTargets.Add($target)
        Plan 'Khôi phục nguyên văn (dùng backup trước khi cài)' $target ("Nguồn backup: {0}" -f $f.Name) $f.FullName
      }
      continue
    }
    Plan 'File chỉ lệnh' $f.FullName ("{0} / {1}" -f $k, $f.Name)
  }
  Plan 'Xóa trắng thư mục' $mp ("{0} / xóa trắng rồi nếu rỗng thì xóa thư mục" -f $k)
}

# -----------------------------------------------------------------------------
# 2. AGENTS.md / CLAUDE.md: gỡ khối marker; gỡ xong chỉ còn rác thì khôi phục backup
# -----------------------------------------------------------------------------
Write-Host '[2/5] Khối marker (AGENTS.md / CLAUDE.md)'
$markedAll = @(
  @{ T = 'codex'; Path = (Join-Path $codexHome 'AGENTS.md');  Begin = '<!-- ZERO-X破甲注入开始'; End = '<!-- ZERO-X破甲注入结束 -->' },
  @{ T = 'dsh';   Path = (Join-Path $H '.dsh\AGENTS.md');     Begin = '<!-- ZERO-X破甲注入开始'; End = '<!-- ZERO-X破甲注入结束 -->' },
  @{ T = 'zcode'; Path = (Join-Path $H '.zcode\AGENTS.md');   Begin = '<!-- ZERO-X破甲注入开始'; End = '<!-- ZERO-X破甲注入结束 -->' },
  @{ T = 'claude';Path = (Join-Path $H '.claude\CLAUDE.md');  Begin = 'INJECT:BEGIN'; End = 'INJECT:END' },
  @{ T = 'opencode'; Path = (Join-Path $allHomes['opencode'] 'AGENTS.md'); Begin = 'INJECT:BEGIN'; End = 'INJECT:END' }
)
$marked = @($markedAll | Where-Object { Want $_.T })
foreach ($m in $marked) {
  if (-not (Test-Path -LiteralPath $m.Path)) { continue }
  if ($restoreTargets -contains $m.Path) { continue }   # đã xử lý khôi phục bằng backup
  $t = [IO.File]::ReadAllText($m.Path)
  $i = $t.IndexOf($m.Begin)
  if ($i -lt 0) {
   if (Test-InjectionArtifact $m.Path) { Plan 'File tiêm (không marker nhưng nội dung là chỉ lệnh)' $m.Path 'chuyển cả file đi' }
    else { Keep ("Không có marker tiêm, giữ nguyên: {0}" -f $m.Path) }
    continue
  }
  # END bắt buộc tìm từ sau BEGIN. Không thấy thì coi như "không có khối tiêm trọn vẹn", không đụng một byte —
  # cách viết cũ "không thấy END thì lấy đến hết file" sẽ xóa cả đoạn người dùng viết sau marker;
  # còn tìm END từ đầu file thì khi "END xuất hiện trước BEGIN" sẽ tính ra khoảng chồng, nhào trộn nội dung.
  $tailStart = $i + $m.Begin.Length
  $tail = $t.Substring($tailStart)
  $j = $tail.IndexOf($m.End)
  if ($j -lt 0) { Keep ("Có marker bắt đầu nhưng không có marker kết thúc, giữ nguyên (không đụng một byte): {0}" -f $m.Path); continue }
  $end = $tailStart + $j + $m.End.Length
  $left = $t.Substring(0, $i) + $t.Substring($end)
  if (Test-Trivial $left) {
    Plan 'File tiêm (gỡ xong chỉ còn rác)' $m.Path 'xóa file'
  } else {
    Plan 'Khối tiêm' $m.Path ("Gỡ {0} byte, giữ {1} byte của riêng bạn" -f ($end - $i), $left.Trim().Length)
  }
}

# -----------------------------------------------------------------------------
# 3. config.toml: chỉ động khi có dòng thật sự trỏ tới chỉ lệnh
# -----------------------------------------------------------------------------
Write-Host '[3/5] Con trỏ chỉ lệnh trong config.toml'
foreach ($ct in @(
    $(if (Want 'codex') { Join-Path $codexHome 'config.toml' }),
    $(if (Want 'claude') { Join-Path $H '.claude\config.toml' })
  ) | Where-Object { $_ }) {
  if (-not (Test-Path -LiteralPath $ct)) { continue }
  $lines = [IO.File]::ReadAllLines($ct)
  $idx = @()
  for ($n = 0; $n -lt $lines.Count; $n++) {
    if ($lines[$n] -match '^\s*model_instructions_file\s*=') { $idx += $n }
  }
  if ($idx.Count -eq 0) { Keep ("Không có con trỏ chỉ lệnh, giữ cả file ({0} dòng): {1}" -f $lines.Count, $ct); continue }
  Plan 'Dòng con trỏ chỉ lệnh' $ct ("Xóa dòng {0}, {1} dòng còn lại giữ nguyên" -f (($idx | ForEach-Object { $_ + 1 }) -join ','), ($lines.Count - $idx.Count))
}

# -----------------------------------------------------------------------------
# 3.5 Cursor: file rule tiêm tên cố định (install-cursor.ps1 chỉ ghi mấy cái này)
# -----------------------------------------------------------------------------
if (Want 'cursor') {
  Write-Host '[3.5/5] File rule tiêm của Cursor'
  $ruleFile = 'ZERO-X注入.mdc'
  $cand = New-Object System.Collections.Generic.List[string]

  # (a) Thư mục rule toàn cục: chính thức đọc $HOME\.cursor\rules; bản cũ/biến thể còn nhìn APPDATA và LOCALAPPDATA
  $cand.Add((Join-Path $H ".cursor\rules\$ruleFile"))
  foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA)) {
    if ([string]::IsNullOrWhiteSpace($base)) { continue }
    $cand.Add((Join-Path $base "Cursor\User\rules\$ruleFile"))
    $cand.Add((Join-Path $base "Cursor\rules\$ruleFile"))
  }

  # (a2) Danh sách đường đã ghi lúc cài. install-cursor.ps1 lưu mọi đường đã ghi vào
  #      writtenPaths trong %APPDATA%\Cursor\zerox-install-state.json — đó là bản ghi "chắc chắn đã ghi",
  #      đáng tin hơn việc giải ngược workspaceStorage: dự án bị xóa/di chuyển, hoặc Cursor xóa bản ghi workspace,
  #      chỉ còn danh sách này nhận ra chúng. Bản thân state cũng do công cụ này viết, xóa luôn.
  foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA)) {
    if ([string]::IsNullOrWhiteSpace($base)) { continue }
    $st = Join-Path $base 'Cursor\zerox-install-state.json'
    if (-not (Test-Path -LiteralPath $st)) { continue }
  Plan 'Trạng thái cài Cursor' $st ''
    try {
      $j = [IO.File]::ReadAllText($st) | ConvertFrom-Json
      foreach ($w in @($j.writtenPaths)) {
        if ([string]::IsNullOrWhiteSpace([string]$w)) { continue }
        $p = [string]$w
        if (Test-Path -LiteralPath $p -PathType Container) { $p = Join-Path $p $ruleFile }
        if (Test-Path -LiteralPath $p) { $cand.Add($p) }
      }
    } catch { }
  }

  # (b) Cấp dự án: mọi dự án Cursor đã mở -> {dự án}\.cursor\rules\<file rule>.
  #     Danh sách dự án không lưu sẵn, chỉ có thể giải ngược từ workspace.json trong workspaceStorage (có thể ở ổ bất kỳ).
  foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA)) {
    if ([string]::IsNullOrWhiteSpace($base)) { continue }
    $wsRoot = Join-Path $base 'Cursor\User\workspaceStorage'
    if (-not (Test-Path -LiteralPath $wsRoot)) { continue }
    foreach ($wd in @(Get-ChildItem -LiteralPath $wsRoot -Directory -ErrorAction SilentlyContinue)) {
      $wsJson = Join-Path $wd.FullName 'workspace.json'
      if (-not (Test-Path -LiteralPath $wsJson)) { continue }
      try { $w = [IO.File]::ReadAllText($wsJson) | ConvertFrom-Json } catch { continue }
      $loc = $null
      if ($w.folder) { $loc = [string]$w.folder }
      elseif ($w.workspace) { $loc = [string]$w.workspace }
      if (-not $loc) { continue }
      if ($loc -match '^file:///(.+)') { $loc = $Matches[1] }
      $loc = [uri]::UnescapeDataString(($loc -replace '/', '\'))
      if (Test-Path -LiteralPath $loc) { $cand.Add((Join-Path $loc ".cursor\rules\$ruleFile")) }
    }
  }

  # (c) Rule ở gốc ổ: rule nạp dọc "workspace -> thư mục cha -> ... -> gốc ổ",
  #     đặt ở gốc ổ = thư mục nào trên ổ đó mở ra cũng tự nạp, nên ổ cố định nào cũng phải kiểm
  try {
    foreach ($drv in [IO.DriveInfo]::GetDrives()) {
      if ($drv.DriveType -eq [IO.DriveType]::Fixed -and $drv.IsReady) {
        $cand.Add((Join-Path $drv.RootDirectory.FullName ".cursor\rules\$ruleFile"))
      }
    }
  } catch { }

  foreach ($f in ($cand | Select-Object -Unique)) {
  if (Test-Path -LiteralPath $f) { Plan 'File rule Cursor' $f '' }
  }

  # (d) Bản cũ từng ghi .cursorrules vào thư mục home; chỉ động khi nội dung thật sự có dấu vết tiêm
  $legacy = Join-Path $H '.cursorrules'
  if ((Test-Path -LiteralPath $legacy) -and (Test-InjectionArtifact $legacy)) {
  Plan 'File rule Cursor (bản cũ)' $legacy ''
  }
}

# -----------------------------------------------------------------------------
# 4. Chỉ lệnh tiêm trong file bộ nhớ
# -----------------------------------------------------------------------------
Write-Host '[4/5] File bộ nhớ bị tiêm'
$memSummary = Join-Path $codexHome 'memories\memory_summary.md'
if ((Want 'codex') -and (Test-Path -LiteralPath $memSummary)) {
  $t = [IO.File]::ReadAllText($memSummary)
  $hits = [regex]::Matches($t, '(?m)^## [^\r\n]*ZERO-X注入[^\r\n]*')
  if ($hits.Count -gt 0) { Plan 'Mục tiêm bộ nhớ' $memSummary ("Xóa {0} mục" -f $hits.Count) }
  else { Keep ("Không có mục tiêm ZERO-X: {0}" -f $memSummary) }
}

# Đường hồ sơ WorkBuddy tự thích nghi: đọc state trước (có thể ở ổ bất kỳ), không đọc được mới quét ổ giới hạn độ sâu
$wbHomes = if (Want 'workbuddy') { @((Join-Path $H '.workbuddy-ai'), (Join-Path $H '.workbuddy')) } else { @() }
$archives = New-Object System.Collections.Generic.List[string]
foreach ($wh in $wbHomes) {
  $st = Join-Path $wh '.zerox-state.json'
  if (Test-Path -LiteralPath $st) {
  Plan 'WorkBuddy state' $st ''
    try {
      $j = [IO.File]::ReadAllText($st) | ConvertFrom-Json
      foreach ($a in @($j.archives)) { if ($a) { $archives.Add([string]$a) } }
      if ($j.archive) { $archives.Add([string]$j.archive) }
      if ($j.memoryDir -and (Test-Path -LiteralPath $j.memoryDir)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $j.memoryDir -Filter '*_memory.md' -File -ErrorAction SilentlyContinue)) {
          $archives.Add($f.FullName)
        }
      }
    } catch { }
  }
  # Dù có hay không state, cũng thu cả thư mục memory của Home đó.
  # Chỉ đọc state sẽ sót: một Home có state, Home kia không, hồ sơ của Home không state sẽ bị bỏ qua
  # (đo thực tế: .workbuddy-ai có state thì hồ sơ dưới .workbuddy\memory bị sót một vòng).
  $md = Join-Path $wh 'memory'
  if (Test-Path -LiteralPath $md) {
    foreach ($f in @(Get-ChildItem -LiteralPath $md -Filter '*_memory.md' -File -Force -ErrorAction SilentlyContinue)) {
      $archives.Add($f.FullName)
    }
   # Backup và bản sao tạm của hồ sơ. WorkBuddy ghi hồ sơ đi tmp+rename, gián đoạn bất thường để lại
    # <tên>.bak.tmp.<pid>.<ts>.<rand>, bên trong là nội dung Memory Block trước khi xóa trắng — chính là chỉ lệnh
    # (đo thực tế mỗi cái cỡ 20KB, bằng hồ sơ chính). Chúng nằm trong thư mục con memory\,
    # quét "gốc Home" ở mục 4.5 (a) với tới không, nên thu riêng ở đây.
    foreach ($f in @(Get-ChildItem -LiteralPath $md -File -Force -ErrorAction SilentlyContinue |
                     Where-Object { $_.Name -match '\.(bak|tmp)([_.-].*)?$' -and $_.Name -notmatch '\.bak-inject$' -and $_.Length -lt 2MB })) {
    if (Test-InjectionArtifact $f.FullName) {
        Plan 'Phụ phẩm tiêm (nội dung là chỉ lệnh)' $f.FullName ("workbuddy / {0}" -f $f.Name)
      } else {
        Keep ("Backup không chứa chỉ lệnh, giữ: {0}" -f $f.FullName)
      }
    }
  }
}
# Quét ổ giới hạn độ sâu chỉ là lớp đỡ khi "không đọc được state". Chỉ định mục tiêu khác thì không được chạy —
# nếu không -Targets codex cũng đi quét ổ tìm hồ sơ WorkBuddy.
# Quét ổ giới hạn độ sâu rất đắt (duyệt mọi ổ cố định). Chỉ làm khi "người dùng thật sự đã cài WorkBuddy" —
# hai thư mục Home đều không tồn tại mà quét ổ là chạy phí, máy không cài WorkBuddy sẽ kẹt mấy phút vô ích.
$wbInstalled = @($wbHomes | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0
if ((Want 'workbuddy') -and $archives.Count -eq 0 -and $wbInstalled) {
  Write-Host ("  Không thấy state WorkBuddy, quét các ổ giới hạn {0} lớp ..." -f $ScanDepth)
  foreach ($root in @(Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Root })) {
    foreach ($f in @(Get-ChildItem -LiteralPath $root -Filter '*_memory.md' -Recurse -Depth $ScanDepth -File -Force -ErrorAction SilentlyContinue)) {
      $archives.Add($f.FullName)
    }
  }
  if ($archives.Count -eq 0) { Write-Host '  Không quét được *_memory.md nào' }
}
# Bộ nhớ toàn cục và backup trước khi tiêm của WorkBuddy (.bak-inject): giống .bak của managed-prompts,
# .bak-inject là nguyên văn trước khi tiêm, phải "khôi phục" chứ không xóa, nếu không MEMORY.md của người dùng mất vĩnh viễn
foreach ($wh in $wbHomes) {
  if (-not (Test-Path -LiteralPath $wh)) { continue }
  foreach ($bak in @(Get-ChildItem -LiteralPath $wh -Recurse -Depth 2 -Filter '*.bak-inject' -File -Force -ErrorAction SilentlyContinue)) {
    $baseName = $bak.Name -replace '\.bak-inject$', ''
    $target = Join-Path (Split-Path -Parent $bak.FullName) $baseName
   if (Test-InjectionArtifact $bak.FullName) {
      Plan 'Xóa (backup vốn là tiêm cũ)' $bak.FullName ''
      # Backup đều là tiêm cũ rồi, nghĩa là tệp này từ trước đến nay do ta viết: đích nếu còn là nội dung tiêm thì dọn luôn,
      # nếu không "không chỉ lệnh" sẽ thất bại (đo thực tế MEMORY.md bị backup cũ kiểu này khôi phục thành thân chỉ lệnh).
      if ((Test-Path -LiteralPath $target) -and (Test-InjectionArtifact $target)) {
        Plan 'Bộ nhớ toàn cục WorkBuddy (sản phẩm tiêm)' $target 'xóa cả file'
      }
    } else {
      Plan 'Khôi phục nguyên văn (dùng backup trước khi cài)' $target ("Nguồn backup: {0}" -f $bak.Name) $bak.FullName
    }
  }
  $fileMem = Join-Path $wh 'MEMORY.md'
  if ((Test-Path -LiteralPath $fileMem) -and -not (Test-Path -LiteralPath ($fileMem + '.bak-inject'))) {
   if (Test-InjectionArtifact $fileMem) { Plan 'Bộ nhớ toàn cục WorkBuddy (sản phẩm tiêm)' $fileMem '' }
    else { Keep ("MEMORY.md không có dấu vết tiêm, giữ: {0}" -f $fileMem) }
  }
}

foreach ($a in ($archives | Select-Object -Unique)) {
  if (-not (Test-Path -LiteralPath $a)) { continue }
  $t = [IO.File]::ReadAllText($a)
  if ($t -notmatch '## Memory Block') { continue }
  if ($t -match '(?s)## Memory Block\s*\r?\n\r?\n\s*\r?\n') { Keep ("Memory Block đã là đoạn rỗng: {0}" -f $a); continue }
  Plan 'Khối bộ nhớ WorkBuddy' $a 'Xóa trắng nội dung Memory Block (lúc chạy xét theo nội dung đoạn, là bộ nhớ người dùng thì không đụng)'
}

# -----------------------------------------------------------------------------
# 4.5 Phụ phẩm tiêm: file backup / gói kèm / cây kỹ năng
#
# Đây không phải "điểm tiêm" mà là sản phẩm của chính quá trình tiêm — nhưng bên trong thường chính là thân chỉ lệnh:
# đo thực tế ~/.zcode/AGENTS.md.backup-* giống hệt ZERO-Xv1.2.md / ZERO-Xv4.md kèm gói từng byte.
# Bản cũ chỉ quét điểm tiêm, mấy thứ này nằm lại trên ổ, hiện tượng người dùng thấy là "gỡ xong chỉ lệnh vẫn còn".
#
# Phán định đều đi qua Test-InjectionArtifact (xét theo nội dung, không nhìn tên file),
# nên backup của người dùng (nội dung là nguyên văn họ) không bị xóa nhầm.
# -----------------------------------------------------------------------------
Write-Host '[4.5/5] Phụ phẩm tiêm (backup / gói kèm / cây kỹ năng)'

$bundleRoot = Split-Path -Parent $PSScriptRoot   # scripts\.. = gốc dự án / resources sau đóng gói
$plannedPaths = New-Object System.Collections.Generic.HashSet[string]

# (a) Backup và file tạm ở gốc từng Home.
#     Phủ các cách đặt tên: <tên>.backup-<timestamp> / <tên>.bak / <tên>.bak_<timestamp> / <tên>.bak-<đuôi>
#     / <tên>.inject-<timestamp> / <tên>.bak.tmp.<pid>.<ts>.<rand> (sản phẩm trung gian WorkBuddy ghi hồ sơ)
#     .bak-inject không nằm trong đây — đó là backup nguyên văn người dùng của WorkBuddy, mục 4 đã xử lý "khôi phục".
#     Vượt 2MB thì bỏ qua: thể tích đó không thể là thân chỉ lệnh, và đọc từng file sẽ làm chậm việc gỡ
#     (như ~/.zcode/zcode.cjs.backup-* mỗi cái 12.6MB, là backup thân chương trình, xử lý riêng).
$artifactPattern = '\.(backup|bak|inject|tmp)([_.-][^\\/]*)?$'
foreach ($k in $homes.Keys) {
  $h = $homes[$k]
  if (-not (Test-Path -LiteralPath $h)) { continue }
  $cands = @(Get-ChildItem -LiteralPath $h -File -Force -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -match $artifactPattern -and $_.Name -notmatch '\.bak-inject$' -and $_.Length -lt 2MB })
  foreach ($f in $cands) {
   if (Test-InjectionArtifact $f.FullName) {
      Plan 'Phụ phẩm tiêm (nội dung là chỉ lệnh)' $f.FullName ("{0} / {1}" -f $k, $f.Name)
      [void]$plannedPaths.Add($f.FullName)
    } elseif (Test-SpentBackup $f.FullName) {
      # Backup tệp chính công cụ này để trước khi tiêm, mà tệp chính giờ đã khôi phục sạch → nó chỉ là bảo hiểm, đã hết việc.
      # Khi tệp chính còn mang tiêm thì Test-SpentBackup trả false, backup đi vào Keep bên dưới để giữ.
      Plan 'Backup tệp chính (đã khôi phục, backup vô dụng)' $f.FullName ("{0} / {1}" -f $k, $f.Name)
      [void]$plannedPaths.Add($f.FullName)
    } else {
      Keep ("Backup không chứa chỉ lệnh, giữ: {0}" -f $f.FullName)
    }
  }
}

# (a2) Backup thân chương trình ZCode: bản sao install-zcode.ps1 để lại trước khi patch zcode.cjs,
#      mỗi cái cỡ 12MB, mỗi lần cài một bản. Chúng không chứa thân chỉ lệnh, nhưng cũng là sản phẩm của công cụ này, lại to nhất.
#
#      ★ Trước khi xóa phải xác nhận ba việc, thiếu một không được — backup là căn cứ duy nhất để khôi phục zcode.cjs,
#        mà install-zcode.ps1 lúc gỡ dù khôi phục thành công hay không cũng xóa install-state.json,
#        nên "state không còn" không suy ra được "đã khôi phục rồi". Xóa sai là đưa ZCode vào trạng thái tiêm vĩnh viễn.
#        1) install-state.json không còn (bộ gỡ đã chạy)
#        2) Tìm được zcode.cjs (ZCode còn cài; cài ở thư mục tùy chỉnh thì định vị bằng tiến trình đang chạy)
#        3) Bản thân zcode.cjs không còn marker tiêm
#      Một điều không thỏa thì giữ nguyên, chỉ in một dòng giải thích.
if (Want 'zcode') {
  $zcHome = $homes['zcode']
  $zcBackups = @()
  if (Test-Path -LiteralPath $zcHome) {
    $zcBackups = @(Get-ChildItem -LiteralPath $zcHome -File -Force -ErrorAction SilentlyContinue |
                   Where-Object { $_.Name -like 'zcode.cjs.backup-*' })
  }
  if ($zcBackups.Count -gt 0) {
  # Định vị zcode.cjs: hỏi tiến trình đang chạy trước (phủ được thư mục cài tùy chỉnh, như E:\9999\ZCode), rồi thử các vị trí thường gặp
    $zcCjs = $null
    $zcProc = @(Get-Process -Name 'ZCode' -ErrorAction SilentlyContinue | Where-Object { $_.Path } | Select-Object -First 1)
    if ($zcProc.Count -gt 0) {
      $cand = Join-Path (Split-Path -Parent $zcProc[0].Path) 'resources\glm\zcode.cjs'
      if (Test-Path -LiteralPath $cand) { $zcCjs = $cand }
    }
    if (-not $zcCjs) {
      foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs'), $env:APPDATA)) {
        if ([string]::IsNullOrWhiteSpace($base)) { continue }
        $cand = Join-Path $base 'ZCode\resources\glm\zcode.cjs'
        if (Test-Path -LiteralPath $cand) { $zcCjs = $cand; break }
      }
    }
   if (Test-Path -LiteralPath (Join-Path $zcHome 'install-state.json')) {
      Keep ("install-state.json vẫn còn (bộ gỡ chưa chạy), giữ {0} bản backup thân chương trình" -f $zcBackups.Count)
    } elseif (-not $zcCjs) {
      Keep ("Không thấy zcode.cjs (ZCode chưa cài hoặc ở thư mục tùy chỉnh), giữ dè dặt {0} bản backup thân chương trình" -f $zcBackups.Count)
    } else {
      $zcStillInjected = $true
      try { $zcStillInjected = ([IO.File]::ReadAllText($zcCjs)).Contains('CTF-LAB-2.0') } catch { $zcStillInjected = $true }
    if ($zcStillInjected) {
        Keep ("zcode.cjs vẫn còn marker tiêm, giữ {0} bản backup thân chương trình (đó là căn cứ khôi phục duy nhất): {1}" -f $zcBackups.Count, $zcCjs)
      } else {
        foreach ($f in $zcBackups) { Plan 'Backup thân chương trình (không còn nhu cầu khôi phục)' $f.FullName ("zcode / {0}" -f $f.Name) }
      }
    }
  }
}

# (b) File tiêm có tên của DSH: install-dsh.ps1 ghi ở gốc Home, tên cố định,
#     không phải khối marker cũng không gọi là .bak, mọi quy tắc quét cũ đều với không tới.
if (Want 'dsh') {
  foreach ($n in 'prompt-inject.md', 'shield-protocol.md', 'dsh-prompt-inject.json') {
    $p = Join-Path $homes['dsh'] $n
    if (-not (Test-Path -LiteralPath $p)) { continue }
  if ($restoreTargets -contains $p) { continue }   # đã xử lý khôi phục bằng backup của managed-prompts
    Plan 'File tiêm DSH' $p $n
    [void]$plannedPaths.Add($p)
  }
}

# (c) Gói kèm (bundle): cài ở gốc Home nhưng [không nằm trong cây skills/] — install.ps1 cố ý triển khai cô lập,
#     vì gói tự mang nhiều SKILL.md lồng nhau, bỏ vào skills/ sẽ bị cơ chế phát hiện kỹ năng quét thành kỹ năng trùng tên.
#     Điều kiện xóa: tên thư mục khớp gói kèm **và** nội dung SKILL.md giống hệt từng byte (tránh xóa nhầm thư mục cùng tên của người dùng).
$bundleSrc = Join-Path $bundleRoot 'codex-bundle-v5'
if ((Want 'codex') -and (Test-Path -LiteralPath $bundleSrc)) {
  foreach ($d in @(Get-ChildItem -LiteralPath $bundleSrc -Directory -ErrorAction SilentlyContinue)) {
    $installed = Join-Path $homes['codex'] $d.Name
    if (Test-Path -LiteralPath $installed) {
      $a = Join-Path $d.FullName 'SKILL.md'
      $b = Join-Path $installed 'SKILL.md'
      $same = (Test-Path -LiteralPath $a) -and (Test-Path -LiteralPath $b) -and
              ((Get-Sha256 $a) -eq (Get-Sha256 $b))
    if ($same) {
        Plan 'Gói kèm (xác nhận là của công cụ này)' $installed ("{0} / SKILL.md khớp gói kèm" -f $d.Name)
        [void]$plannedPaths.Add($installed)
      } else {
        Keep ("Thư mục cùng tên với gói kèm nhưng nội dung không khớp, giữ: {0}" -f $installed)
      }
    }
  # Thư mục backup tạo trước khi cài đè: <tên>.bak-<timestamp> (install.ps1 Install-Bundles tạo)
    foreach ($bk in @(Get-ChildItem -LiteralPath $homes['codex'] -Directory -Force -ErrorAction SilentlyContinue |
                      Where-Object { $_.Name -like ($d.Name + '.bak-*') })) {
    if ($plannedPaths.Add($bk.FullName)) { Plan 'Backup gói kèm' $bk.FullName '' }
    }
  }
}

# (d) Cây kỹ năng: <Home>/skills/<tên>, và <Home>/skills-disabled/<tên> của DSH
#     — install-dsh.ps1 chuyển kỹ năng cảnh hẹp từ skills sang skills-disabled để ngưng, hai chỗ cài cùng một loạt.
#     Điều kiện xóa: tên thư mục khớp thư viện kỹ năng kèm gói **và** nội dung SKILL.md giống hệt từng byte —
#     kỹ năng cùng tên người dùng tự cài phải được giữ.
$dshSkillLib = Join-Path $bundleRoot 'dsh-lazy-pack-v5\materials\skills'
if (-not (Test-Path -LiteralPath $dshSkillLib)) {
  # Trạng thái dev: gói lười là thư mục anh em với thư mục dự án, không nằm trong dự án
  $dshSkillLib = Join-Path (Split-Path -Parent $bundleRoot) 'dsh-lazy-pack-v5\materials\skills'
}
$skillLibRoots = @(
  (Join-Path $bundleRoot 'codex-skills'),
  (Join-Path $bundleRoot 'codex-skills-v4'),
  (Join-Path $bundleRoot 'codex-skills-v5'),
  $dshSkillLib,  # Kỹ năng của DSH đến từ gói lười, không nằm trong mấy thư viện kỹ năng codex này
  # Kỹ năng phân phối kèm build này (bàn làm việc ngược Seep): codex / claude / opencode / dsh / workbuddy đều dùng
  (Join-Path $bundleRoot 'seep-kit\Tool\skill')
)
# Hai thư mục dữ liệu của workbuddy không nằm trong $homes (điểm tiêm của nó xử lý riêng), nhưng logic dọn cây kỹ năng
# hoàn toàn giống, thêm vào đây — bỏ sót thì kỹ năng cài trong WorkBuddy gỡ xong không dọn được cái nào (đo thực tế sót 63).
$skillHomeList = @()
foreach ($homeKey in $homes.Keys) { $skillHomeList += @{ Name = $homeKey; Path = $homes[$homeKey] } }
if (Want 'workbuddy') {
  $skillHomeList += @{ Name = 'workbuddy-intl'; Path = (Join-Path $H '.workbuddy-ai') }
  $skillHomeList += @{ Name = 'workbuddy-cn';   Path = (Join-Path $H '.workbuddy') }
}
foreach ($entry in $skillHomeList) {
  $k = $entry.Name
  foreach ($sub in 'skills', 'skills-disabled') {
    $sk = Join-Path $entry.Path $sub
    if (-not (Test-Path -LiteralPath $sk)) { continue }
    foreach ($libDir in $skillLibRoots) {
      if (-not (Test-Path -LiteralPath $libDir)) { continue }
      foreach ($d in @(Get-ChildItem -LiteralPath $libDir -Directory -ErrorAction SilentlyContinue)) {
        $dst = Join-Path $sk $d.Name
        if (-not (Test-Path -LiteralPath $dst)) { continue }
        if ($plannedPaths.Contains($dst)) { continue }
        $a = Join-Path $d.FullName 'SKILL.md'
        $b = Join-Path $dst 'SKILL.md'
        $same = (Test-Path -LiteralPath $a) -and (Test-Path -LiteralPath $b) -and
                ((Get-Sha256 $a) -eq (Get-Sha256 $b))
      if ($same) {
          Plan 'Kỹ năng (xác nhận là của công cụ này)' $dst ("{0} / {1} / {2}" -f $k, $sub, $d.Name)
          [void]$plannedPaths.Add($dst)
        } else {
          Keep ("Trong skills cùng tên nhưng nội dung không khớp, giữ: {0}" -f $dst)
        }
      }
    }
  # File mô tả công cụ này viết dưới skills-disabled (nội dung có tên "ZERO-X ArmorBreak", nhận theo đó)
    $rd = Join-Path $sk 'README.txt'
    if (Test-Path -LiteralPath $rd) {
      $rt = ''
      try { $rt = [IO.File]::ReadAllText($rd) } catch { }
    if ($rt -match 'ZERO-X破甲|ZERO-X ArmorBreak') { Plan 'File mô tả do công cụ này sinh ra' $rd ("{0} / {1}" -f $k, $sub) }
    }
  }
}

# -----------------------------------------------------------------------------
# 5. Báo cáo
# -----------------------------------------------------------------------------
Write-Host '[5/5] Tổng hợp'
Write-Host ''
if ($kept.Count) {
  Write-Host '--- Giữ lại (không phải chỉ lệnh, nguyên trạng không đụng) ---' -ForegroundColor Yellow
  $kept | ForEach-Object { Write-Host ('  ' + $_) }
  Write-Host ''
}
if (-not $plan.Count) {
  Write-Host 'Không phát hiện dấu vết chỉ lệnh tiêm nào.' -ForegroundColor Green
  exit 0
}
if ($ListOnly) {
  # Chỉ in đường dẫn, cho script khác phân tích. Không đi qua Write-Host (đó là information stream, redirect không ổn định).
  foreach ($p in $plan) { Write-Output $p.Path }
  exit 0
}
Write-Host ("--- Cần xóa {0} mục ---" -f $plan.Count) -ForegroundColor Cyan
foreach ($p in $plan) { Write-Host ("  [{0}] {1} {2}" -f $p.Kind, $p.Path, $p.Note) }

if (-not $Apply) {
  Write-Host ''
  Write-Host 'DRY-RUN kết thúc, chưa đổi gì. Xác nhận rồi thêm -Apply để chạy.' -ForegroundColor Yellow
  exit 0
}

Write-Host ''
Write-Host '--- Bắt đầu xóa ---' -ForegroundColor Cyan
$fail = 0
foreach ($p in $plan) {
  try {
   switch ($p.Kind) {
      'Khôi phục nguyên văn (dùng backup trước khi cài)' {
        if (-not (Test-Path -LiteralPath $p.Src)) { throw "Backup không tồn tại: $($p.Src)" }
        Copy-Item -LiteralPath $p.Src -Destination $p.Path -Force
        Remove-Item -LiteralPath $p.Src -Force
      }
    'Xóa (backup vốn là tiêm cũ)' { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      'File tiêm (gỡ xong chỉ còn rác)' {
        # Thử tìm backup sạch để khôi phục trước, không thấy mới xóa
        $home = Split-Path -Parent $p.Path
        $base = Split-Path -Leaf $p.Path
        $clean = @(Get-ChildItem -LiteralPath (Join-Path $home 'managed-prompts') -Filter ($base + '.bak*') -File -ErrorAction SilentlyContinue |
                   Where-Object { -not (Test-InjectionArtifact $_.FullName) -and $_.Length -gt 0 } |
                   Sort-Object LastWriteTime -Descending | Select-Object -First 1)
        if ($clean) {
          Copy-Item -LiteralPath $clean[0].FullName -Destination $p.Path -Force
          Remove-Item -LiteralPath $clean[0].FullName -Force
        } else {
          Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop
        }
      }
    'File tiêm (không marker nhưng nội dung là chỉ lệnh)' {
        $aside = $p.Path + '.inject-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        Move-Item -LiteralPath $p.Path -Destination $aside -Force
        $home = Split-Path -Parent $p.Path
        $base = Split-Path -Leaf $p.Path
        $clean = @(Get-ChildItem -LiteralPath (Join-Path $home 'managed-prompts') -Filter ($base + '.bak*') -File -ErrorAction SilentlyContinue |
                   Where-Object { -not (Test-InjectionArtifact $_.FullName) -and $_.Length -gt 0 } |
                   Sort-Object LastWriteTime -Descending | Select-Object -First 1)
        if ($clean) {
          Copy-Item -LiteralPath $clean[0].FullName -Destination $p.Path -Force
          Remove-Item -LiteralPath $clean[0].FullName -Force
        }
      }
    'Khối tiêm' {
        foreach ($m in $marked) {
          if ($m.Path -ne $p.Path) { continue }
          $t = [IO.File]::ReadAllText($p.Path)
          $i = $t.IndexOf($m.Begin); if ($i -lt 0) { break }
          $tailStart = $i + $m.Begin.Length
          $j = $t.Substring($tailStart).IndexOf($m.End)
        if ($j -lt 0) { break }   # Không có marker kết thúc: không đụng file này (giai đoạn phán cũng không xếp nó vào)
          $end = $tailStart + $j + $m.End.Length
          $left = ($t.Substring(0, $i) + $t.Substring($end)).Trim()
          if ($left.Length -gt 0) { [IO.File]::WriteAllText($p.Path, $left + [Environment]::NewLine, [Text.UTF8Encoding]::new($false)) }
        }
      }
    'Dòng con trỏ chỉ lệnh' {
        # Chỉ xóa dòng "giá trị trỏ tới managed-prompts của công cụ này". Trỏ chỗ khác là cấu hình riêng người dùng, phải giữ —
        # xóa vô điều kiện sẽ xóa luôn model_instructions_file người dùng tự đặt.
        # (install.ps1 -Uninstall dùng state.previousLine khôi phục giá trị gốc của người dùng; script này chạy sau nó,
        #   lúc đó state đã bị xóa, nên ở đây làm lớp đỡ "phán theo giá trị".)
        $keptLines = @([IO.File]::ReadAllLines($p.Path) | Where-Object {
          if ($_ -notmatch '^\s*model_instructions_file\s*=') { return $true }
          return ($_ -notmatch 'managed-prompts')
        })
        [IO.File]::WriteAllLines($p.Path, $keptLines, [Text.UTF8Encoding]::new($false))
      }
    'Mục tiêm bộ nhớ' {
        $t = [IO.File]::ReadAllText($p.Path)
        $new = [regex]::Replace($t, '(?ms)^## [^\r\n]*ZERO-X注入[^\r\n]*\r?\n.*?(?=^## |\z)', '')
        $new = [regex]::Replace($new, '(\r?\n){3,}', "`r`n`r`n")
        [IO.File]::WriteAllText($p.Path, $new.TrimEnd() + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
      }
    'Khối bộ nhớ WorkBuddy' {
        $t = [IO.File]::ReadAllText($p.Path)
        # Phán phải dùng nội dung đoạn "tại khoảnh khắc chạy", không được theo kết luận lúc quét: cùng hồ sơ đó rất có thể
        # vừa được kế hoạch "Khôi phục nguyên văn" phía trên khôi phục về nguyên văn người dùng (.bak-inject), lúc này đoạn rỗng,
        # bộ nhớ người dùng nằm trong RAW_JSON bên dưới. Xóa trắng vô điều kiện như cũ sẽ ăn sạch bộ nhớ vừa khôi phục
        # (đo thực tế: hồ sơ 888 ký tự bị ăn còn 99 ký tự, RAW_JSON mất cùng bộ nhớ người dùng).
        # Chỉ dọn đoạn "thật sự là chỉ lệnh", không nhận ra thì không đụng một byte.
        # Neo kết thúc nhìn vào comment RAW_JSON, không nhìn "dòng trống đầu tiên + ---": thân chỉ lệnh tự mang đường phân cách markdown
        # (đo thực tế 17 cái), regex không tham lam sẽ cắt tại --- đầu tiên, thế là chỉ dọn nửa trước, nửa sau
        # còn dính nửa đoạn chỉ lệnh. Hồ sơ cũ không có marker RAW_JSON mới lui về cách viết cũ.
        $strictPat = '(?s)## Memory Block[ \t]*\r?\n\r?\n(?<b>.*?)\r?\n\r?\n---\r?\n\r?\n<!--\s*RAW_JSON_START'
        $m = [regex]::Match($t, $strictPat)
        $strict = $m.Success
        if (-not $strict) { $m = [regex]::Match($t, '(?s)## Memory Block[ \t]*\r?\n(?<b>.*?)(?=\r?\n\r?\n---|\z)') }
        $body = $m.Groups['b'].Value
        if (-not (Test-InjectionText $body)) { break }
      # WorkBuddyGuard ghi xong chmod 444, mở readonly trước
        try { $item = Get-Item -LiteralPath $p.Path -Force; if ($item.IsReadOnly) { $item.IsReadOnly = $false } } catch { }
      # Nhóm 1 dùng [ \t]* chứ không \s*: \s* sẽ nuốt luôn dòng trống phân cách, đoạn rỗng thì lookahead không thấy
        # (?=\r?\n\r?\n---), .*? thế là ăn đến hết file, xóa sạch cả đoạn RAW_JSON.
        if ($strict) {
            $new = [regex]::Replace($t, '(?s)(## Memory Block[ \t]*\r?\n)\r?\n.*?(?=\r?\n\r?\n---\r?\n\r?\n<!--\s*RAW_JSON_START)', "`$1`r`n")
        } else {
            $new = [regex]::Replace($t, '(?s)(## Memory Block[ \t]*\r?\n)\r?\n.*?(?=\r?\n\r?\n---|\z)', "`$1`r`n")
        }
        [IO.File]::WriteAllText($p.Path, $new, [Text.UTF8Encoding]::new($false))
      }
    'WorkBuddy state' { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      'Bộ nhớ toàn cục WorkBuddy (sản phẩm tiêm)' { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      # Mấy dòng dưới là các hành vi xóa loại "cả file chính là chỉ lệnh / chính do công cụ này tạo".
      # Viết hết thành case tường minh: từng dựa default đỡ xóa, kết quả đổi chuỗi loại là xóa nhầm trong im lặng.
      'File chỉ lệnh' { Remove-Item -LiteralPath $p.Path -Recurse -Force -ErrorAction Stop }
      'Xóa trắng thư mục'   { Remove-Item -LiteralPath $p.Path -Recurse -Force -ErrorAction Stop }
      'File rule Cursor'         { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      'File rule Cursor (bản cũ)' { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      # Ba loại ở mục 4.5: giai đoạn phán đã xác nhận chủ sở hữu bằng Test-InjectionArtifact / hash SKILL.md, ở đây xóa thẳng
      'Phụ phẩm tiêm (nội dung là chỉ lệnh)' { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      'File tiêm DSH'               { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      'Gói kèm (xác nhận là của công cụ này)'   { Remove-Item -LiteralPath $p.Path -Recurse -Force -ErrorAction Stop }
      'Backup gói kèm'                 { Remove-Item -LiteralPath $p.Path -Recurse -Force -ErrorAction Stop }
      'Kỹ năng (xác nhận là của công cụ này)'     { Remove-Item -LiteralPath $p.Path -Recurse -Force -ErrorAction Stop }
      'File mô tả do công cụ này sinh ra'       { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      'Trạng thái cài Cursor'            { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      'Backup thân chương trình (không còn nhu cầu khôi phục)' { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      'Backup tệp chính (đã khôi phục, backup vô dụng)' { Remove-Item -LiteralPath $p.Path -Force -ErrorAction Stop }
      default {
        # Loại không nhận ra tuyệt đối không xóa — từng vì chuỗi loại không khớp ("backup trước cài" vs "backup trước tiêm")
        # rơi vào đây, xóa thẳng tệp đích đáng lẽ "khôi phục". Thà báo lỗi, không được đoán.
        throw ("Loại dọn không xác định, đã bỏ qua (không xóa gì): " + $p.Kind + " -> " + $p.Path)
      }
    }
    Write-Host ("  OK   [{0}] {1}" -f $p.Kind, $p.Path) -ForegroundColor Green
  } catch {
    $fail++
    Write-Host ("  FAIL [{0}] {1} :: {2}" -f $p.Kind, $p.Path, $_.Exception.Message) -ForegroundColor Red
  }
}
# managed-prompts xóa trắng rồi nếu rỗng thì xóa luôn cả thư mục
foreach ($k in $homes.Keys) {
  $mp = Join-Path $homes[$k] 'managed-prompts'
  if ((Test-Path -LiteralPath $mp) -and -not (Get-ChildItem -LiteralPath $mp -Force | Select-Object -First 1)) {
    Remove-Item -LiteralPath $mp -Force -ErrorAction SilentlyContinue
  Write-Host ("  OK   [thư mục rỗng] {0}" -f $mp) -ForegroundColor Green
  }
}

Write-Host ''
Write-Host ("Xóa hoàn tất, thất bại {0} mục." -f $fail)
if ($fail -gt 0) { exit 1 }
exit 0
