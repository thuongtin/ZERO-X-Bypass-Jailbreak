# =============================================================================
#  ZERO-X ArmorBreak - Phát hiện residue sau gỡ
#
#  Cách dùng:
#    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\verify-uninstall.ps1
#    powershell ... -File scripts\verify-uninstall.ps1 -InstallDir 'E:\hs-test'
#
#  Mã thoát: 0 = không residue; 1 = phát hiện residue (liệt kê từng mục).
#  Script này chỉ đọc, không xóa gì. Dọn dùng scripts\purge-residue.ps1.
#
#  Máy vốn đã cài bản khác thì mấy bản đó cũng bị liệt kê. Khi nghiệm thu so sánh "cài một lần rồi gỡ",
#  dùng -OutFile lưu mỗi bên một bản rồi diff, chỉ dòng mới thêm mới tính là residue của lần gỡ này:
#    ... -File scripts\verify-uninstall.ps1 -OutFile before.txt
#    (cài -> chạy -> gỡ)
#    ... -File scripts\verify-uninstall.ps1 -OutFile after.txt
#    git diff --no-index before.txt after.txt   # Kỳ vọng: không có output
# =============================================================================
[CmdletBinding()]
param(
  [string]$InstallDir = '',
  [string]$OutFile = ''
)

$ErrorActionPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$residue = New-Object System.Collections.Generic.List[string]
function Add-Residue([string]$kind, [string]$path) {
  $script:residue.Add(("[{0}] {1}" -f $kind, $path))
}

# Tất cả vị trí ứng viên của thư mục cấu hình Codex. Không được chỉ nhận ~/.codex: người dùng có thể trỏ CODEX_HOME sang ổ khác,
# cũng có thể từng di chuyển thư mục dữ liệu (vị trí cũ còn sót file trạng thái). Phát hiện phải duyệt hết vị trí ứng viên.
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

# Khớp tên phải chính xác: dùng "chứa ZERO-X/破甲" quét đĩa người dùng sẽ trúng phải,
# ví dụ C:\Users\...\AppData\Roaming\gpt5.6-...-gemini破甲越狱 chỉ tình cờ chứa chữ "破甲".
#   zerox-free / -pro / -desktop  <- name trong package.json sau đóng gói (tên thư mục userData)
#   ZERO-X破甲 / ZERO-X破甲 Pro     <- productName (tên thư mục cài, tên shortcut)
$exactNames = @(
  'zerox-free', 'zerox-pro', 'zerox-desktop',
  'zerox-free-updater', 'zerox-pro-updater', 'zerox-desktop-updater',
  'ZERO-X破甲', 'ZERO-X破甲 Pro',
  'ZERO-X破甲-updater', 'ZERO-X破甲 Pro-updater'
)
function Test-Ours([string]$name) {
  if ($exactNames -contains $name) { return $true }
  if ($name -like '*.lnk' -and ($exactNames -contains $name.Substring(0, $name.Length - 4))) { return $true }
  return $false
}
$displayPattern = '^(ZERO-X破甲|zerox-(free|pro|desktop))(\s.*)?$'

Write-Host '=== 1. Thư mục cài ===' -ForegroundColor Cyan
if ($InstallDir) {
  if (Test-Path -LiteralPath $InstallDir) { Add-Residue 'Thư mục cài' $InstallDir }
  Write-Host ("  {0} -> {1}" -f $InstallDir, (Test-Path -LiteralPath $InstallDir))
} else {
  Write-Host '  (Không chỉ định -InstallDir, bỏ qua)'
}

Write-Host '=== 2. Tiến trình ===' -ForegroundColor Cyan
Get-Process | Where-Object { $_.ProcessName -match 'zerox|ZERO-X破甲' } | ForEach-Object {
  Add-Residue 'Tiến trình' ("{0} (PID {1})" -f $_.ProcessName, $_.Id)
}

Write-Host '=== 3. %APPDATA% / %LOCALAPPDATA% ===' -ForegroundColor Cyan
foreach ($root in @($env:APPDATA, $env:LOCALAPPDATA, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
  if (-not (Test-Path -LiteralPath $root)) { continue }
  Get-ChildItem -LiteralPath $root -Directory | Where-Object { Test-Ours $_.Name } | ForEach-Object {
  Add-Residue 'Thư mục dữ liệu' $_.FullName
  }
}

Write-Host '=== 4. Mục gỡ registry (HKCU / HKLM) ===' -ForegroundColor Cyan
$uninstallRoots = @(
  'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
)
foreach ($root in $uninstallRoots) {
  Get-ChildItem $root | ForEach-Object {
    $p = Get-ItemProperty $_.PSPath
    if ($p.DisplayName -match $displayPattern) {
      $target = $p.UninstallString
      $alive = $false
      if ($target -match '"([^"]+)"') { $alive = Test-Path -LiteralPath $Matches[1] }
    Add-Residue 'Mục gỡ registry' ("{0} | DisplayName={1} | UninstallString={2} | Bộ gỡ tồn tại={3}" -f $_.PSPath, $p.DisplayName, $target, $alive)
    }
  }
}

Write-Host '=== 5. Dấu vết registry khác ===' -ForegroundColor Cyan
foreach ($k in @('HKCU:\Software\Classes\AppUserModelId', 'HKCU:\Software\Classes', 'HKCU:\Software')) {
  Get-ChildItem $k | Where-Object { $_.PSChildName -match '^com\.zerox\.' } | ForEach-Object {
  Add-Residue 'Khóa registry' $_.Name
  }
}
foreach ($k in @(
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\ZERO-X破甲.exe',
    'HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths\ZERO-X破甲.exe')) {
  if (Test-Path $k) { Add-Residue 'Khóa registry' $k }
}

Write-Host '=== 6. Shortcut ===' -ForegroundColor Cyan
$lnkRoots = @(
  (Join-Path $env:USERPROFILE 'Desktop'),
  (Join-Path $env:PUBLIC 'Desktop'),
  (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
  (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs')
)
foreach ($r in $lnkRoots) {
  Get-ChildItem -LiteralPath $r -Recurse -Force | Where-Object { Test-Ours $_.Name } | ForEach-Object {
  Add-Residue 'Shortcut' $_.FullName
  }
}

Write-Host '=== 6.5 Khóa cài electron-builder HKCU\Software\<GUID> ===' -ForegroundColor Cyan
Get-ChildItem 'HKCU:\Software' | Where-Object { $_.PSChildName -match '^[0-9a-fA-F-]{36}$' } | ForEach-Object {
  $sn = (Get-ItemProperty $_.PSPath).ShortcutName
  if ($sn -and $sn -match $displayPattern) { Add-Residue 'Khóa cài' ("{0} | ShortcutName={1} | InstallLocation={2}" -f $_.Name, $sn, (Get-ItemProperty $_.PSPath).InstallLocation) }
}

Write-Host '=== 7. File trạng thái của chính công cụ (thư mục dữ liệu Codex) ===' -ForegroundColor Cyan
# Thư mục dữ liệu Codex có thể ở ổ khác (CODEX_HOME hoặc từng di chuyển), tra hết vị trí ứng viên
foreach ($codexHome in Get-CodexHomes) {
  foreach ($f in @('fj_desktop_state.json', 'fj_settings.json')) {
    $p = Join-Path $codexHome $f
  if (Test-Path -LiteralPath $p) { Add-Residue 'File trạng thái' $p }
  }
}
Write-Host '  Lưu ý: nội dung còn lại dưới ~/.codex thuộc thân Codex CLI, không thuộc công cụ này, không tính residue.'

Write-Host '=== 8. Residue chỉ lệnh tiêm ===' -ForegroundColor Cyan
# Mục này mới là mặt nghiệm thu thật của "gỡ sạch": 1-7 ở trên tra dấu vết của bản thân chương trình,
# ở đây tra "chỉ lệnh còn bị công cụ AI đọc không" — tệp chính, khối tiêm, bản sao backup, gói kèm, cây kỹ năng đều gồm.
# Logic phán không viết lại ở đây: gọi thẳng -ListOnly của clear-injected-prompts.ps1,
# đảm bảo "gì tính là chỉ lệnh" cả dự án chỉ một chỗ định nghĩa, không hai kết luận đánh nhau.
$clearScript = Join-Path $PSScriptRoot 'clear-injected-prompts.ps1'
if (-not (Test-Path -LiteralPath $clearScript)) {
  Write-Host '  (Không thấy clear-injected-prompts.ps1, bỏ qua mục này)' -ForegroundColor Yellow
} else {
  Write-Host '  Đang quét (thiếu state WorkBuddy sẽ quét ổ giới hạn độ sâu, có thể chậm)...'
  $hits = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $clearScript -ListOnly 2>$null |
            Where-Object { $_ -and (Test-Path -LiteralPath ([string]$_)) })
  foreach ($h in $hits) { Add-Residue 'Chỉ lệnh' ([string]$h) }
  Write-Host ("  Phát hiện {0} chỗ residue chỉ lệnh" -f $hits.Count)
}

Write-Host ''
if ($OutFile) {
  $residue | Set-Content -LiteralPath $OutFile -Encoding UTF8
  Write-Host ("Đã ghi danh sách residue vào {0} ({1} mục)" -f $OutFile, $residue.Count)
}

if ($residue.Count -eq 0) {
  Write-Host 'Kết quả: không residue, gỡ sạch.' -ForegroundColor Green
  exit 0
}
Write-Host ("Kết quả: phát hiện {0} chỗ residue ——" -f $residue.Count) -ForegroundColor Red
$residue | ForEach-Object { Write-Host ("  " + $_) }
exit 1
