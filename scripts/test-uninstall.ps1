# =============================================================================
#  ZERO-X ArmorBreak - Test hồi quy residue sau gỡ
#
#  Quy trình: cài im lặng -> chạy một lần (sinh userData) -> gỡ im lặng -> so sánh danh sách residue.
#  Chuẩn so sánh là trạng thái máy "trước khi cài", nên mấy bản có sẵn trên máy không làm nhiễu kết luận.
#
#  Cách dùng:
#    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\test-uninstall.ps1 `
#      -Installer 'release\ZERO-X破甲-安装版-4.4.0.exe' `
#      -InstallDir 'E:\hs-test' `
#      -Label before
# =============================================================================
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$Installer,
  [Parameter(Mandatory = $true)][string]$InstallDir,
  [Parameter(Mandatory = $true)][string]$Label,
  [int]$AppRunSeconds = 20,
  # Việc gỡ có xóa %APPDATA%\zerox-free hay không là một trong những cốt lõi của bug này. Máy vốn
  # đã cài bản khác thì thư mục đó vốn đã tồn tại, so sánh chênh sẽ che nó đi, nên trước test dọn sạch nó và
  # cache updater, để "sau gỡ còn residue không" thành phán định trắng đen rõ.
  # Bên trong chỉ có cache Chromium, lần chạy sau app tự dựng lại; tắt switch này dùng -PurgeUserData:$false.
  [bool]$PurgeUserData = $true
)

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$root = Split-Path -Parent $PSScriptRoot
$verify = Join-Path $PSScriptRoot 'verify-uninstall.ps1'
$outDir = Join-Path $root "release\uninstall-test"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$before = Join-Path $outDir "$Label.before.txt"
$after = Join-Path $outDir "$Label.after.txt"
$log = Join-Path $outDir "$Label.log.txt"

function Say($msg) {
  $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg
  Write-Host $line
  Add-Content -LiteralPath $log -Value $line -Encoding UTF8
}

Set-Content -LiteralPath $log -Value "=== Test residue sau gỡ label=$Label ===" -Encoding UTF8
Say "Gói cài: $Installer"
Say "Thư mục cài: $InstallDir"

# --- 0. Baseline -------------------------------------------------------------
Say 'Bước 0/5 Thu baseline trước cài'
& powershell -NoProfile -ExecutionPolicy Bypass -File $verify -InstallDir $InstallDir -OutFile $before | Out-Null

$userDataDir = Join-Path $env:APPDATA 'zerox-free'
$updaterDir = Join-Path $env:LOCALAPPDATA 'zerox-free-updater'
if ($PurgeUserData) {
  Say 'Bước 0.5/5 Dọn userData và cache updater của mục tiêu test (chỉ cache Chromium, dựng lại được)'
  foreach ($d in @($userDataDir, $updaterDir)) {
    if (Test-Path -LiteralPath $d) {
      Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue
    Say ("  Đã dọn: {0}" -f $d)
    }
  }
  # Thu baseline lại một lần, trạng thái sau dọn mới là chuẩn so sánh thật
  & powershell -NoProfile -ExecutionPolicy Bypass -File $verify -InstallDir $InstallDir -OutFile $before | Out-Null
}

# --- 1. Cài im lặng -----------------------------------------------------------
Say 'Bước 1/5 Cài im lặng'
if (Test-Path -LiteralPath $InstallDir) {
  Say "  Thư mục đã tồn tại, dọn trước: $InstallDir"
  Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
}
# Máy này installer NSIS thỉnh thoảng 0xC0000005 (trong %TEMP% từ 9/14 đã có thư mục ns*.tmp
# do kết thúc bất thường để lại, là hiện tượng có sẵn). Thử lại và ghi từng lần, không che số lần thất bại.
$p = $null
for ($i = 1; $i -le 4; $i++) {
  if (Test-Path -LiteralPath $InstallDir) { Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue }
  $p = Start-Process -FilePath $Installer -ArgumentList '/S', "/D=$InstallDir" -Wait -PassThru
  Say ("  Installer lần {0} mã thoát: {1} (0x{2:X8})" -f $i, $p.ExitCode, $p.ExitCode)
  if (Test-Path -LiteralPath (Join-Path $InstallDir 'ZERO-X破甲.exe')) { break }
  Say '  Lần cài này chưa thành công, thử lại'
  Start-Sleep -Seconds 2
}

$exe = Join-Path $InstallDir 'ZERO-X破甲.exe'
if (-not (Test-Path -LiteralPath $exe)) {
  Say "Cài thất bại: không thấy $exe"
  exit 2
}
Say "  Đã cài: $exe"

# --- 2. Chạy một lần, sinh userData ------------------------------------------
Say "Bước 2/5 Chạy app ${AppRunSeconds}s để sinh userData"
$app = Start-Process -FilePath $exe -PassThru
Start-Sleep -Seconds $AppRunSeconds
Say ("  %APPDATA%\zerox-free đã sinh: {0}" -f (Test-Path -LiteralPath $userDataDir))
& taskkill /F /T /IM 'ZERO-X破甲.exe' 2>&1 | Out-Null
Start-Sleep -Seconds 3

# --- 3. Gỡ im lặng -----------------------------------------------------------
Say 'Bước 3/5 Gỡ im lặng'
$uninst = Join-Path $InstallDir 'Uninstall ZERO-X破甲.exe'
if (-not (Test-Path -LiteralPath $uninst)) {
  Say "Gỡ thất bại: không thấy $uninst"
  exit 3
}
Start-Process -FilePath $uninst -ArgumentList '/currentuser', '/S' | Out-Null

# Bộ gỡ copy chính nó sang %TEMP% rồi mới thực thi, Start-Process trả về ngay, phải vòng poll chờ
$deadline = (Get-Date).AddSeconds(180)
while ((Get-Date) -lt $deadline) {
  Start-Sleep -Seconds 3
  $stillRunning = Get-Process | Where-Object { $_.ProcessName -like 'Uninstall*' }
  $dirGone = -not (Test-Path -LiteralPath $InstallDir)
  if (-not $stillRunning -and $dirGone) { break }
}
Say ("  Sau gỡ thư mục cài vẫn tồn tại: {0}" -f (Test-Path -LiteralPath $InstallDir))

# --- 4. Kiểm tra lại ---------------------------------------------------------
Say 'Bước 4/5 Thu trạng thái sau gỡ'
& powershell -NoProfile -ExecutionPolicy Bypass -File $verify -InstallDir $InstallDir -OutFile $after | Out-Null

Say 'Bước 5/5 So sánh chênh + kiểm cứng các mục then chốt'
$b = Get-Content -LiteralPath $before -ErrorAction SilentlyContinue
$a = Get-Content -LiteralPath $after -ErrorAction SilentlyContinue
$new = Compare-Object -ReferenceObject $b -DifferenceObject $a | Where-Object { $_.SideIndicator -eq '=>' } | ForEach-Object { $_.InputObject }

# Mục then chốt kiểm cứng từng mục: bất kỳ mục nào còn residue là phán thất bại thẳng, không dựa so sánh chênh
$checks = [ordered]@{
  'Thư mục cài đã xóa'      = -not (Test-Path -LiteralPath $InstallDir)
  'userData đã xóa'     = -not (Test-Path -LiteralPath $userDataDir)
  'Cache updater đã xóa'  = -not (Test-Path -LiteralPath $updaterDir)
  'Shortcut Start menu đã xóa' = -not (Test-Path -LiteralPath (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\ZERO-X破甲.lnk'))
  'Shortcut desktop đã xóa'  = -not (Test-Path -LiteralPath (Join-Path $env:USERPROFILE 'Desktop\ZERO-X破甲.lnk'))
  'Mục gỡ đã xóa'        = -not (Get-ChildItem 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' |
      Where-Object { (Get-ItemProperty $_.PSPath).UninstallString -like "*$InstallDir*" })
}
$bad = 0
foreach ($k in $checks.Keys) {
  $ok = [bool]$checks[$k]
  if (-not $ok) { $bad++ }
  Say ("  {0} {1}" -f $(if ($ok) { '[OK]  ' } else { '[FAIL]' }), $k)
}
Say ("  Số mục residue mới thêm: {0}" -f @($new).Count)
$new | ForEach-Object { Say ("    " + $_) }

if ($bad -eq 0 -and -not $new) {
  Say 'Kết luận: gỡ sạch, không residue.'
  exit 0
}
Say ("Kết luận: thất bại — {0} mục then chốt không đạt, {1} mục residue mới." -f $bad, @($new).Count)
exit 1
