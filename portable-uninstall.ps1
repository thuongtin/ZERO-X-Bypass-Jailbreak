# =============================================================================
#  ZERO-X ArmorBreak · Gỡ hoàn toàn bản portable
#
#  Bản portable không có installer, xóa thư mục là gỡ luôn — nhưng xóa thẳng thư mục sẽ để lại:
#    %APPDATA%\zerox-free          (chạy là sinh ra, dữ liệu người dùng Chromium)
#    %LOCALAPPDATA%\zerox-free-updater
#    ~/.codex\fj_desktop_state.json / fj_settings.json (file trạng thái riêng của công cụ này)
#    shortcut Desktop / Start menu, khóa registry AppUserModelId
#  Script này dọn hết những thứ đó, cuối cùng xóa chính thư mục chứa nó, không còn sót gì.
#
#  Cách dùng chuẩn là double-click uninstall-portable.bat cùng thư mục, đừng chạy thẳng file này bằng chuột phải
#  (file này nằm ngay trong thư mục sắp bị xóa, bắt buộc bat phải copy sang %TEMP% rồi mới thực thi).
#
#  Tham số:
#    -AppDir   thư mục bản portable (bat tự truyền vào)
#    -KeepData chỉ xóa thư mục chương trình, giữ dữ liệu người dùng và file trạng thái
# =============================================================================
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string]$AppDir,
  [switch]$KeepData,
  [switch]$NoPause
)

$ErrorActionPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$AppDir = (Resolve-Path -LiteralPath $AppDir).Path.TrimEnd('\')
Write-Host '============================================' -ForegroundColor Cyan
Write-Host '  ZERO-X ArmorBreak · Gỡ hoàn toàn bản portable' -ForegroundColor Cyan
Write-Host ("  Thư mục: {0}" -f $AppDir) -ForegroundColor Cyan
Write-Host '============================================' -ForegroundColor Cyan
Write-Host ''

$removed = 0
$failed = New-Object System.Collections.Generic.List[string]

function Remove-Target([string]$kind, [string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return }
  try {
    Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
    Write-Host ("  OK   [{0}] {1}" -f $kind, $path) -ForegroundColor Green
    $script:removed++
  } catch {
    Write-Host ("  FAIL [{0}] {1} :: {2}" -f $kind, $path, $_.Exception.Message) -ForegroundColor Red
    $script:failed.Add($path)
  }
}

# **Mọi vị trí ứng viên** của thư mục cấu hình Codex. Không thể chỉ nhận ~/.codex:
#   * Người dùng có thể trỏ CODEX_HOME sang ổ khác (cách thường gặp khi ổ C cạn chỗ, Codex chính thức hỗ trợ)
#   * Cũng có thể đã di chuyển thư mục dữ liệu, vị trí cũ còn để lại file trạng thái của công cụ này
# Nên khi dọn duyệt qua mọi vị trí ứng viên, .codex ở gốc mỗi ổ cũng là ứng viên.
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

# --- 1. Kết thúc các chương trình đang chạy ------------------------------------
Write-Host '[1/6] Kết thúc các chương trình đang chạy'
foreach ($exe in 'ZERO-X破甲.exe', 'ZERO-X破甲 Pro.exe') {
  $procs = Get-Process | Where-Object { $_.ProcessName + '.exe' -eq $exe }
  if ($procs) {
    $procs | Stop-Process -Force -ErrorAction SilentlyContinue
  Write-Host ("  Đã kết thúc process: {0}" -f $exe)
  }
}
Start-Sleep -Seconds 2

# --- 2. Chỉ lệnh đã tiêm -------------------------------------------------------
# Bắt buộc xếp trước khi xóa thư mục chương trình: bản thân script dọn nằm dưới <AppDir>\resources\scripts\.
# Bản portable không có installer, "gỡ" chính là script này, nên bước này chỉ làm được ở đây —
# thiếu nó, chỉ lệnh tiêm vào Codex / Claude / ZCode / DSH / WorkBuddy / Cursor sẽ còn hết.
# Script xét theo nội dung, chỉ xóa chỉ lệnh; AGENTS.md / CLAUDE.md / config.toml của người dùng /
# backup riêng đều không động (xem chú thích đầu script). Thất bại không chặn việc dọn sau.
Write-Host '[2/6] Xóa chỉ lệnh đã tiêm vào các công cụ AI'
$clearScript = Join-Path $AppDir 'resources\scripts\clear-injected-prompts.ps1'
if (Test-Path -LiteralPath $clearScript) {
  & powershell -NoProfile -ExecutionPolicy Bypass -File $clearScript -Apply
  Write-Host ("  Exit code script dọn: {0} (0=đã xong)" -f $LASTEXITCODE)
} else {
  Write-Host ("  Không thấy script dọn, bỏ qua: {0}" -f $clearScript) -ForegroundColor Yellow
}

# --- 3. Dữ liệu người dùng và cache --------------------------------------------
Write-Host '[3/6] Dọn dữ liệu người dùng và cache'
if ($KeepData) {
  Write-Host '  (-KeepData: giữ dữ liệu người dùng)' -ForegroundColor Yellow
} else {
  # Chỉ nhận mấy cái tên chính xác này, không khớp mờ "chứa ZERO-X/phá giáp", tránh xóa nhầm thư mục không liên quan
  $names = @('zerox-free', 'zerox-pro', 'zerox-desktop', 'ZERO-X破甲', 'ZERO-X破甲 Pro')
  foreach ($root in @($env:APPDATA, $env:LOCALAPPDATA, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    foreach ($n in $names) {
    Remove-Target 'thư mục dữ liệu' (Join-Path $root $n)
      Remove-Target 'thư mục cache' (Join-Path $root ($n + '-updater'))
    }
  }
  # Thư mục dữ liệu Codex có thể ở ổ khác (CODEX_HOME hoặc đã di chuyển), duyệt qua mọi vị trí ứng viên
  foreach ($codexHome in Get-CodexHomes) {
    foreach ($f in 'fj_desktop_state.json', 'fj_settings.json') {
    Remove-Target 'file trạng thái' (Join-Path $codexHome $f)
    }
  }
}

# --- 3. Shortcut ---------------------------------------------------------------
Write-Host '[4/6] Dọn shortcut'
$lnkRoots = @(
  (Join-Path $env:USERPROFILE 'Desktop'),
  (Join-Path $env:PUBLIC 'Desktop'),
  (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
  (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs')
)
$shortcutNames = @('ZERO-X破甲.lnk', 'ZERO-X破甲 Pro.lnk', 'zerox-free.lnk', 'zerox-pro.lnk')
foreach ($r in $lnkRoots) {
  foreach ($n in $shortcutNames) { Remove-Target 'shortcut' (Join-Path $r $n) }
}

# --- 4. Dấu vết registry (bản portable thường không có, cài bản installer mới có) ---
Write-Host '[5/6] Dọn dấu vết registry'
foreach ($k in @(
    'HKCU:\Software\Classes\AppUserModelId\com.zerox.desktop',
    'HKCU:\Software\Classes\AppUserModelId\com.zerox.desktop.pro',
    'HKCU:\Software\Classes\com.zerox.desktop',
    'HKCU:\Software\Classes\com.zerox.desktop.pro',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\ZERO-X破甲.exe',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\ZERO-X破甲 Pro.exe')) {
  Remove-Target 'khóa registry' $k
}
# Mục gỡ zombie trỏ vào uninstaller đã không còn (dấu vết bug gỡ của bản cũ)
Get-ChildItem 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' | ForEach-Object {
  $p = Get-ItemProperty $_.PSPath
  if ($p.DisplayName -notmatch '^(ZERO-X破甲|zerox-(free|pro|desktop))(\s.*)?$') { return }
  $target = ''
  if ($p.UninstallString -match '"([^"]+)"') { $target = $Matches[1] }
  if (-not $target -or -not (Test-Path -LiteralPath $target)) {
  Remove-Target 'mục gỡ zombie' $_.PSPath
  }
}

# --- 5. Thư mục chương trình ---------------------------------------------------
Write-Host '[6/6] Xóa thư mục chương trình'
Remove-Target 'thư mục chương trình' $AppDir

# --- Kết quả -------------------------------------------------------------------
Write-Host ''
$code = 0
if ($failed.Count -eq 0) {
  Write-Host ("Hoàn tất: đã dọn {0} mục, không còn sót." -f $removed) -ForegroundColor Green
} else {
  Write-Host ("Hoàn tất, nhưng còn {0} mục không xóa được (phần lớn do bị chiếm):" -f $failed.Count) -ForegroundColor Yellow
  $failed | ForEach-Object { Write-Host ("  " + $_) }
  Write-Host 'Tắt các chương trình đang chiếm mấy file này rồi chạy lại lần nữa.'
  $code = 1
}

if (-not $NoPause) {
  Write-Host ''
  Read-Host 'Nhấn Enter để đóng cửa sổ' | Out-Null
}

# Tự xóa bản sao trong %TEMP% (do .bat copy sang để thực thi).
# PowerShell đang thực thi file này chưa chắc nhả tay, nên xóa thẳng một lần trước, không được thì giao cho
# một cmd tách biệt xóa sau khi thoát — nếu không %TEMP% còn sót một bản sao script, vẫn là residue.
if ($PSCommandPath -like (Join-Path $env:TEMP '*')) {
  Remove-Item -LiteralPath $PSCommandPath -Force -ErrorAction SilentlyContinue
  if (Test-Path -LiteralPath $PSCommandPath) {
    Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" `
      -ArgumentList '/c', "ping -n 3 127.0.0.1 >nul & del /f /q `"$PSCommandPath`"" `
      -WindowStyle Hidden
  }
}
exit $code
