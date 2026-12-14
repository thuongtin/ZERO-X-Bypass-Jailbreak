# =============================================================================
#  ZERO-X ArmorBreak - Dọn residue lịch sử một nút
#
#  Dùng cho máy "đã vấp bug gỡ của bản cũ": bộ gỡ bản cũ không xóa userData, không xóa
#  %LOCALAPPDATA%\<name>-updater, còn để lại một thư mục cài rỗng sau khi gỡ; build đổi tên/đổi thư mục nhiều lần
#  còn để lại mục gỡ zombie trỏ vào đường đã chết (cái bấm không chạy trong Control Panel).
#
#  Chiến lược an toàn:
#    * Mặc định chỉ dry-run, chỉ in không xóa; xác nhận ổn rồi thêm -Apply mới xóa thật.
#    * Khớp tên là "khớp chính xác" chứ không "chứa": trên đĩa tên kiểu
#      "gpt5.6-...-gemini破甲越狱" chỉ tình cờ chứa chữ "破甲" sẽ không bị xóa nhầm.
#    * Cài đang dùng (file bộ gỡ còn tồn tại) giữ hết, chỉ báo cáo; muốn dọn luôn nó thì
#      thêm -Force.
#    * Tuyệt đối không chạm nội dung khác dưới ~/.codex (đó là thân Codex CLI). Chỉ dọn
#      fj_desktop_state.json / fj_settings.json do chính công cụ này viết.
#
#  Cách dùng:
#    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\purge-residue.ps1
#    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\purge-residue.ps1 -Apply
# =============================================================================
[CmdletBinding()]
param(
  [switch]$Apply,
  [switch]$Force,
  [switch]$KeepCodexState
)

$ErrorActionPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

# Chỉ nhận mấy tên này, đừng dùng quy tắc lỏng lẻo "chứa ZERO-X/破甲" để quét đĩa người dùng.
#   zerox-free / -pro / -desktop  <- name trong package.json sau đóng gói (tên thư mục userData của Electron)
#   ZERO-X破甲 / ZERO-X破甲 Pro     <- productName (tên thư mục cài, tên shortcut)
$exactNames = @(
  'zerox-free', 'zerox-pro', 'zerox-desktop',
  'zerox-free-updater', 'zerox-pro-updater', 'zerox-desktop-updater',
  'ZERO-X破甲', 'ZERO-X破甲 Pro',
  'ZERO-X破甲-updater', 'ZERO-X破甲 Pro-updater'
)
# Khớp chính xác: bằng cả tên, hoặc "tên sản phẩm + .lnk"
function Test-Ours([string]$name) {
  if ($exactNames -contains $name) { return $true }
  if ($name -like '*.lnk' -and ($exactNames -contains $name.Substring(0, $name.Length - 4))) { return $true }
  return $false
}
# DisplayName trong registry dùng khớp có neo lỏng hơn (bản cũ có thể mang đuôi)
$displayPattern = '^(ZERO-X破甲|zerox-(free|pro|desktop))(\s.*)?$'

$mode = if ($Apply) { 'APPLY (xóa thật)' } else { 'DRY-RUN (chỉ xem không xóa, thêm -Apply để chạy)' }
$doomed = New-Object System.Collections.Generic.List[object]
$kept = New-Object System.Collections.Generic.List[string]

function Plan([string]$kind, [string]$path, [string]$note) {
  $script:doomed.Add([pscustomobject]@{ Kind = $kind; Path = $path; Note = $note })
}
function Keep([string]$what) { $script:kept.Add($what) }

# Tất cả vị trí ứng viên của thư mục cấu hình Codex. Không được chỉ nhận ~/.codex: người dùng có thể trỏ CODEX_HOME sang ổ khác,
# cũng có thể từng di chuyển thư mục dữ liệu (vị trí cũ còn sót file trạng thái). Dọn phải duyệt hết vị trí ứng viên.
function Get-CodexHomes {
  $list = New-Object System.Collections.Generic.List[string]
  if ($env:CODEX_HOME) { $list.Add($env:CODEX_HOME) }
  $list.Add((Join-Path $env:USERPROFILE '.codex'))
  try {
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
      if ($d.DriveType -eq [IO.DriveType]::Fixed -and $d.IsReady) {
        $list.Add((Join-Path $d.RootDirectory.FullName '.codex'))
      }
    }
  } catch { }
  return ($list | Select-Object -Unique)
}

Write-Host ("=== ZERO-X ArmorBreak dọn residue [{0}] ===" -f $mode) -ForegroundColor Cyan

# --- 1. Mục gỡ: tách "còn sống" và "zombie" ------------------------------------
$liveNames = New-Object System.Collections.Generic.HashSet[string]
$uninstallRoots = @(
  'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
)
foreach ($root in $uninstallRoots) {
  foreach ($key in Get-ChildItem $root) {
    $p = Get-ItemProperty $key.PSPath
    if ($p.DisplayName -notmatch $displayPattern) { continue }

    $target = ''
    if ($p.UninstallString -match '"([^"]+)"') { $target = $Matches[1] }
    elseif ($p.UninstallString) { $target = ($p.UninstallString -split '\s+')[0] }

    if ($target -and (Test-Path -LiteralPath $target)) {
      foreach ($n in $exactNames) { if ($target -like "*$n*") { [void]$liveNames.Add($n) } }
    Keep ("Cài đang dùng: {0} -> {1}" -f $p.DisplayName, $target)
      if ($Force) { Plan 'Mục gỡ (đang dùng, -Force)' $key.PSPath ("{0} | {1}" -f $p.DisplayName, $target) }
    } else {
      Plan 'Mục gỡ zombie' $key.PSPath ("{0} | trỏ vào {1} không tồn tại" -f $p.DisplayName, $target)
    }
  }
}

# --- 2. Thư mục dữ liệu ---------------------------------------------------------
foreach ($root in @($env:APPDATA, $env:LOCALAPPDATA, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
  if (-not (Test-Path -LiteralPath $root)) { continue }
  foreach ($d in (Get-ChildItem -LiteralPath $root -Directory | Where-Object { Test-Ours $_.Name })) {
    $isLive = $false
    foreach ($v in $liveNames) { if ($d.Name -like "*$v*") { $isLive = $true } }
  if ($isLive -and -not $Force) { Keep ("Thư mục dữ liệu của cài đang dùng: {0}" -f $d.FullName); continue }
    Plan 'Thư mục dữ liệu' $d.FullName ''
  }
}

# --- 3. Shortcut (chỉ xóa cái trỏ vào đích đã chết) -----------------------------
$lnkRoots = @(
  (Join-Path $env:USERPROFILE 'Desktop'),
  (Join-Path $env:PUBLIC 'Desktop'),
  (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
  (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs')
)
$sh = New-Object -ComObject WScript.Shell
foreach ($r in $lnkRoots) {
  foreach ($f in (Get-ChildItem -LiteralPath $r -Recurse -Force | Where-Object { Test-Ours $_.Name })) {
    $targetAlive = $false
    try {
      $t = $sh.CreateShortcut($f.FullName).TargetPath
      if ($t -and (Test-Path -LiteralPath $t)) { $targetAlive = $true }
    } catch {}
  if ($targetAlive -and -not $Force) { Keep ("Shortcut đang dùng: {0}" -f $f.FullName); continue }
    Plan 'Shortcut' $f.FullName ''
  }
}

# --- 4. Tạp mục registry --------------------------------------------------------
foreach ($k in @('HKCU:\Software\Classes\AppUserModelId', 'HKCU:\Software\Classes')) {
  foreach ($s in (Get-ChildItem $k | Where-Object { $_.PSChildName -match '^com\.zerox\.' })) {
  Plan 'Khóa registry' $s.Name ''
  }
}
foreach ($k in @(
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\ZERO-X破甲.exe',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\ZERO-X破甲 Pro.exe',
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths\ZERO-X破甲.exe')) {
  if (Test-Path $k) { Plan 'Khóa registry' $k '' }
}
# Khóa cài của electron-builder HKCU\Software\<GUID>: nhận bằng ShortcutName, không bằng hằng GUID
foreach ($s in (Get-ChildItem 'HKCU:\Software' | Where-Object { $_.PSChildName -match '^[0-9a-fA-F-]{36}$' })) {
  $sn = (Get-ItemProperty $s.PSPath).ShortcutName
  if ($sn -and $sn -match $displayPattern) {
    $loc = (Get-ItemProperty $s.PSPath).InstallLocation
    $alive = $loc -and (Test-Path -LiteralPath $loc)
  if ($alive -and -not $Force) { Keep ("Khóa cài đang dùng: {0} -> {1}" -f $s.Name, $loc); continue }
    Plan 'Khóa cài' $s.Name ("ShortcutName={0} InstallLocation={1}" -f $sn, $loc)
  }
}

# --- 5. File trạng thái của chính công cụ --------------------------------------
if (-not $KeepCodexState) {
  # Thư mục dữ liệu Codex có thể ở ổ khác (CODEX_HOME hoặc từng di chuyển), duyệt hết vị trí ứng viên
  foreach ($codexHome in Get-CodexHomes) {
    foreach ($f in @('fj_desktop_state.json', 'fj_settings.json')) {
      $p = Join-Path $codexHome $f
    if (Test-Path -LiteralPath $p) { Plan 'File trạng thái' $p 'Chỉ hai file này thuộc công cụ này, nội dung còn lại của thư mục không đụng' }
    }
  }
}

# --- Báo cáo -------------------------------------------------------------------
Write-Host ''
if ($kept.Count) {
  Write-Host '--- Giữ lại (liên quan cài đang dùng, không liệt kê dọn) ---' -ForegroundColor Yellow
  $kept | ForEach-Object { Write-Host ("  " + $_) }
  Write-Host '  (Muốn dọn luôn mấy cái này thì thêm -Force; cách thường là chạy gỡ qua bộ gỡ của nó)'
  Write-Host ''
}
if (-not $doomed.Count) {
  Write-Host 'Không có residue cần dọn.' -ForegroundColor Green
  exit 0
}

Write-Host ("--- Cần dọn {0} mục ---" -f $doomed.Count) -ForegroundColor Cyan
foreach ($d in $doomed) { Write-Host ("  [{0}] {1} {2}" -f $d.Kind, $d.Path, $d.Note) }

if (-not $Apply) {
  Write-Host ''
  Write-Host 'DRY-RUN kết thúc, chưa đổi gì. Xác nhận rồi thêm -Apply để chạy.' -ForegroundColor Yellow
  exit 0
}

Write-Host ''
Write-Host '--- Bắt đầu dọn ---' -ForegroundColor Cyan
$fail = 0
foreach ($d in $doomed) {
  try {
    if ($d.Path -match 'Registry::|^HKEY_|^HKCU:|^HKLM:') {
    # Chuẩn hóa về dạng HKCU:\ / HKLM:\: Remove-Item không nhận HKEY_CURRENT_USER\... trần
      $psPath = $d.Path -replace '^Microsoft\.PowerShell\.Core\\Registry::', ''
      $psPath = $psPath -replace '^HKEY_CURRENT_USER\\', 'HKCU:\'
      $psPath = $psPath -replace '^HKEY_LOCAL_MACHINE\\', 'HKLM:\'
      Remove-Item -LiteralPath $psPath -Recurse -Force -ErrorAction Stop
    } else {
      Remove-Item -LiteralPath $d.Path -Recurse -Force -ErrorAction Stop
    }
    Write-Host ("  OK   {0}" -f $d.Path) -ForegroundColor Green
  } catch {
    $fail++
    Write-Host ("  FAIL {0} :: {1}" -f $d.Path, $_.Exception.Message) -ForegroundColor Red
  }
}

Write-Host ''
Write-Host ("Dọn xong, thất bại {0} mục. Kiểm tra lại: scripts\verify-uninstall.ps1" -f $fail)
if ($fail -gt 0) { exit 1 }
exit 0
