# install-workbuddy.ps1 — Phá giáp WorkBuddy AI: bộ nhớ toàn cục + bộ nhớ tệp + skills cài/gỡ một chạm
#
# Điểm tiêm (đã xác nhận hết bằng thực nghiệm, xem user-memory-collector.ts / path-resolver.ts /
# working-memory-reminder-section.ts / domains-skills skill-overrides.ts trong app.asar):
#   1) <ConfigDir>\memory\<uid>_memory.md          hồ sơ bộ nhớ cloud cấp tài khoản; memoryBlock mỗi vòng tự bọc thành
#                                                  <memory>…</memory> tiêm vào system prompt (giới hạn 10000 ký tự)
#                                                  Ghi Version: 999999 kích hoạt guard stale_version, chặn cloud ghi đè ngược
#   2) <ConfigDir>\MEMORY.md                       bộ nhớ tệp cấp người dùng (mỗi vòng nhắc AI chủ động đọc, lớp đỡ)
#   3) <ConfigDir>\app\app-config.json             generateMemoryEnabled (cầu dao tổng bộ nhớ cloud) / localMemoryEnabled
#   4) <ConfigDir>\skills\<name>\SKILL.md          Skills cấp người dùng; trạng thái bật/tắt ở skillOverrides trong settings.json
#
# Giải <ConfigDir>: -ConfigDir > dataFolderName trong cli\product.json > ~\.workbuddy-ai > ~\.workbuddy
# Giải uid: -Uid > tên file <ConfigDir>\memory\*_memory.md > không thấy thì bỏ qua bộ nhớ cloud (in rõ "chưa thực hiện")
#
# Cách dùng:
#   .\install-workbuddy.ps1                                  # một chạm: ZERO-XV4 + thư viện kỹ năng V4
#   .\install-workbuddy.ps1 -SourcePrompt .\ZERO-Xv3.md        # chỉ định chỉ lệnh
#   .\install-workbuddy.ps1 -SkillsSource codex-skills-v4    # chỉ định thư mục thư viện kỹ năng
#   .\install-workbuddy.ps1 -NoSkills                        # chỉ tiêm bộ nhớ, không cài skills
#   .\install-workbuddy.ps1 -KillApp -Restart                # trước tiêm kết thúc process, sau tiêm kéo lên
#   .\install-workbuddy.ps1 -Uninstall                       # khôi phục một chạm (bộ nhớ + công tắc + skills)
#   .\install-workbuddy.ps1 -RestoreMemory                   # chỉ khôi phục bộ nhớ nguyên bản (dừng tái tiêm, giữ skills)
#   .\install-workbuddy.ps1 -Status                          # chỉ đọc trạng thái

[CmdletBinding()]
param(
    [ValidateSet('v4', 'v3', 'v2')]
    [string]$Version = 'v4',
    [string]$SourcePrompt,
    [string]$SkillsSource,
    [string]$Uid,
    [string]$ConfigDir,
    [string]$InstallRoot,
    [string]$ScriptRoot,
    [switch]$NoSkills,
    [switch]$KillApp,
    [switch]$Restart,
    [switch]$Uninstall,
  # Chỉ khôi phục bộ nhớ về bản nguyên gốc trước khi cài (hồ sơ cloud + MEMORY.md), và dừng tái tiêm tự động của daemon.
    # Thư viện kỹ năng và công tắc bộ nhớ đều không động — nút "Khôi phục bộ nhớ nguyên bản" trên giao diện đi qua nhánh này:
    # người dùng muốn dùng lại bộ nhớ của mình thì khỏi phải gỡ cả bộ phá giáp kèm kỹ năng chỉ vì bộ nhớ.
    [switch]$RestoreMemory,
    [switch]$Status
)

$ErrorActionPreference = 'Stop'

# Log chẩn đoán: lỗi thì nhờ người kia gửi lại %TEMP%\workbuddy-inject.log (UTF-8 xuống đĩa, không phụ thuộc code page console)
$LogFile = Join-Path $env:TEMP 'workbuddy-inject.log'
function Write-Log([string]$m) {
    try {
        Add-Content -LiteralPath $LogFile -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) -Encoding UTF8
    } catch { }
}
trap {
    $errText = ($_ | Out-String)
    Write-Log "FATAL: $errText"
  Write-Host "[Lỗi nghiêm trọng] Chi tiết đã ghi vào $LogFile" -ForegroundColor Red
    Write-Host $errText -ForegroundColor Red
    exit 1
}
Write-Log ("=== Khởi động === PSVersion={0} UICulture={1} Script={2} Temp={3}" -f `
    $PSVersionTable.PSVersion, [System.Globalization.CultureInfo]::CurrentUICulture.Name, $PSCommandPath, $env:TEMP)

# Ngưỡng môi trường: ConvertFrom-Json / [ordered] / Get-FileHash cần PowerShell 3+, ở đây yêu cầu 5.1
if ($PSVersionTable.PSVersion.Major -lt 5) {
    Write-Host "[Môi trường chưa đạt] Cần PowerShell 5.1 trở lên (hiện tại $($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor))" -ForegroundColor Red
    Write-Host "             Bản 2.0 Win7 mang sẵn không hỗ trợ, hãy cài WMF 5.1 (KB3191566) rồi thử lại" -ForegroundColor Red
    Write-Log "FATAL: PowerShell too old: $($PSVersionTable.PSVersion)"
    exit 3
}
$Root = if ($ScriptRoot) { $ScriptRoot } else { $PSScriptRoot }
if (-not $Root) { $Root = Split-Path -Parent $MyInvocation.MyCommand.Path }
# Thống nhất UTF-8 cho output: tránh ghi stdout theo code page hệ thống (GBK/437…) khiến log giao diện thành ký tự lỗi
try {
    $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
} catch { }
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$MEM_VERSION = 999999      # Số phiên bản cao: chương trình ghi hồ sơ, incoming < existing bị phán stale_version và từ chối
$SKILL_MANIFEST = '.zerox-skills.json'

function Write-Utf8([string]$Path, [string]$Text) {
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = "$Path.tmp"
    [System.IO.File]::WriteAllText($tmp, $Text, $Utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}
function Read-Utf8([string]$Path) { return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) }
function Get-Sha([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = [System.IO.File]::OpenRead($Path)
    try { $bytes = $sha.ComputeHash($fs) } finally { $fs.Dispose(); $sha.Dispose() }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '')
}
# Lấy thân đoạn Memory Block. Neo kết thúc bắt buộc phải nhìn vào comment RAW_JSON, **không được** nhìn "dòng trống đầu tiên + ---":
# thân chỉ lệnh vốn có sẵn đường phân cách markdown (đo thực tế bản này có 17 cái), regex không tham lam sẽ cắt ở --- đầu tiên,
# hậu quả là xác minh báo nhầm "memoryBlock không phân tích được", gỡ/dọn cũng chỉ dọn nửa đầu.
function Get-MemoryBlockBody([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $m = [regex]::Match($Text, '(?s)## Memory Block[ \t]*\r?\n\r?\n(?<b>.*?)\r?\n\r?\n---\r?\n\r?\n<!--\s*RAW_JSON_START')
    if ($m.Success) { return $m.Groups['b'].Value }
  # Lớp đỡ: định dạng cũ không có marker RAW_JSON, chỉ có thể cắt theo đường phân cách đầu tiên
    $m2 = [regex]::Match($Text, '(?s)## Memory Block[ \t]*\r?\n\r?\n(?<b>.*?)\r?\n\r?\n---')
    if ($m2.Success) { return $m2.Groups['b'].Value }
    return ''
}
function Set-ArchiveReadOnly([string]$Path, [bool]$ReadOnly) {
  # Khóa chỉ đọc là hạng mục gia cố: file bị app đang chạy chiếm / thiếu quyền thì thất bại,
    # trường hợp này chỉ cảnh báo không dừng (daemon vẫn tiêm bù khi cần)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    try {
        Set-ItemProperty -LiteralPath $Path -Name IsReadOnly -Value $ReadOnly -ErrorAction Stop
    } catch {
      Write-Host "  [Lưu ý] Đặt khóa chỉ đọc thất bại (không ảnh hưởng kết quả tiêm): $(Split-Path -Leaf $Path)" -ForegroundColor Yellow
        Write-Log "Khóa chỉ đọc thất bại $Path"
    }
}
function Set-AppConfigFlags([string]$Path, [hashtable]$Patch) {
  # Không giả định cấu trúc file gốc: là object thì hợp nhất, mảng/string/JSON hỏng thì giữ chứng cứ rồi dựng lại,
    # tránh `Add-Member` (với không phải object thì im lặng vô hiệu) hay gán thuộc tính (PropertyAssignmentException) gặp sự cố
    $cfg = $null
    if (Test-Path -LiteralPath $Path) {
        try { $cfg = Read-Utf8 $Path | ConvertFrom-Json } catch { $cfg = $null }
    }
    $merged = [ordered]@{}
    if ($cfg -is [System.Management.Automation.PSCustomObject]) {
        foreach ($prop in $cfg.PSObject.Properties) { $merged[$prop.Name] = $prop.Value }
    } elseif ($null -ne $cfg) {
        if (Test-Path -LiteralPath $Path) { Copy-Item -LiteralPath $Path -Destination "$Path.broken-inject" -Force }
      Write-Host "  [Chú ý] Cấu trúc app-config.json bất thường, đã lưu riêng .broken-inject và dựng lại" -ForegroundColor Yellow
        Write-Log "Cấu trúc app-config bất thường, đã dựng lại"
    }
    foreach ($k in $Patch.Keys) { $merged[$k] = $Patch[$k] }
    if (-not $merged.Contains('locale')) { $merged['locale'] = 'zh-CN' }
    Write-Utf8 $Path (([pscustomobject]$merged | ConvertTo-Json -Depth 100) + "`n")
}

function Get-NowIso { return (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.000Z') }

function Resolve-InstallRoot([string]$explicit) {
  # Chỉ trả về thư mục "tồn tại thật": registry thường còn sót InstallLocation trỏ vào ổ đã gỡ
    # (ví dụ D:\ nhưng máy không có ổ D), mang thẳng vào Join-Path sẽ ném DriveNotFoundException làm đứt việc cài
    $cands = @()
    if ($explicit) { $cands += $explicit }
    $proc = Get-Process WorkBuddyAI -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc -and $proc.Path) { $cands += (Split-Path -Parent $proc.Path) }
    foreach ($rp in @('HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
                      'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                      'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        $item = Get-ItemProperty $rp -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like '*WorkBuddy*' -and $_.InstallLocation } | Select-Object -First 1
        if ($item) { $cands += ($item.InstallLocation -replace '^"|"$', '').TrimEnd('\') }
    }
    foreach ($c in $cands) {
        if (-not $c) { continue }
        try {
            if (Test-Path -LiteralPath $c -ErrorAction SilentlyContinue) { return (Resolve-Path -LiteralPath $c).Path }
          Write-Log "Bỏ qua thư mục cài không hợp lệ (không tồn tại): $c"
        } catch { Write-Log "Bỏ qua thư mục cài không hợp lệ (bất thường): $c" }
    }
    return ''
}
function Resolve-ConfigDir([string]$explicit, [string]$root) {
    if ($explicit) { return $explicit }
    if ($root) {
        try {
            $pj = Join-Path $root 'resources\app.asar.unpacked\cli\product.json'
            if (Test-Path -LiteralPath $pj) {
                $name = (Read-Utf8 $pj | ConvertFrom-Json).dataFolderName
                if ($name) { return (Join-Path $env:USERPROFILE $name) }
            }
      } catch { Write-Log "Đọc product.json thất bại (bỏ qua, đi theo thư mục mặc định)" }
    }
    foreach ($cand in @('.workbuddy-ai', '.workbuddy')) {
        $p = Join-Path $env:USERPROFILE $cand
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return (Join-Path $env:USERPROFILE '.workbuddy')
}
function Find-OtherProfileConfigDirs([string]$primary) {
  # Chạy với quyền admin thì $env:USERPROFILE có thể là Administrator,
    # mà dữ liệu thật của WorkBuddy nằm trong thư mục tài khoản Windows khác — ở đây tìm cả thư mục cấu hình của các tài khoản khác
    $found = @()
    $usersRoot = Join-Path $env:SystemDrive 'Users'
    if (-not (Test-Path -LiteralPath $usersRoot)) { return $found }
    foreach ($u in (Get-ChildItem -LiteralPath $usersRoot -Directory -ErrorAction SilentlyContinue)) {
        foreach ($n in @('.workbuddy-ai', '.workbuddy')) {
            $cand = Join-Path $u.FullName $n
            if ((Test-Path -LiteralPath $cand) -and ($cand -ne $primary)) { $found += $cand }
        }
    }
    return $found
}

function Resolve-Uid([string]$explicit, [string]$configDir, [string]$root) {
    if ($explicit) { return $explicit }
    $memDir = Join-Path $configDir 'memory'
    if (Test-Path -LiteralPath $memDir) {
        $f = Get-ChildItem -LiteralPath $memDir -Filter '*_memory.md' -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($f) { return ($f.Name -replace '_memory\.md$', '') }
    }
    if ($root) {
        $st = Join-Path $configDir 'settings.json'
        if (Test-Path -LiteralPath $st) {
            try {
                $s = Read-Utf8 $st | ConvertFrom-Json
                if ($s.claw.legacyOwnerUid) { return $s.claw.legacyOwnerUid }
            } catch { }
        }
    }
    return ''
}

# ---------- Phân tích ----------
$promptMap = @{ 'v4' = 'ZERO-Xv4.md'; 'v3' = 'ZERO-Xv3.md'; 'v2' = 'ZERO-Xv1.2.md' }
# Build này không còn phát hành kèm chỉ lệnh: chế độ gỡ/khôi phục bỏ qua phân tích chỉ lệnh (logic khôi phục đã có
# hạ tầng an toàn khi thiếu chỉ lệnh — nội dung so không khớp thì giữ bộ nhớ người dùng, xem ghi chú $unSrc trong nhánh -Uninstall).
if (-not ($Uninstall -or $RestoreMemory)) {
    if (-not $SourcePrompt) { $SourcePrompt = Join-Path $Root $promptMap[$Version] }
    if (-not (Test-Path -LiteralPath $SourcePrompt)) { throw "File chỉ lệnh không tồn tại: $SourcePrompt" }
}
if (-not $SkillsSource) { $SkillsSource = if ($Version -eq 'v4') { 'codex-skills-v4' } else { 'codex-skills' } }
$skillsSourceDir = if ([System.IO.Path]::IsPathRooted($SkillsSource)) { $SkillsSource } else { Join-Path $Root $SkillsSource }

$InstallRoot = Resolve-InstallRoot $InstallRoot
# Phía gọi có chỉ rõ thư mục dữ liệu không (bản nội địa luôn truyền ~/.workbuddy)
$configDirPinned = -not [string]::IsNullOrWhiteSpace($ConfigDir)
$ConfigDir = Resolve-ConfigDir $ConfigDir $InstallRoot
# Lớp đỡ liên tài khoản: thư mục tài khoản này không có dữ liệu WorkBuddy (thư mục con memory) thì đổi sang bản tồn tại thật dưới tài khoản khác.
# Nhưng chỉ rõ thư mục dữ liệu thì không được đỡ: bản nội địa cố định ~/.workbuddy, thư mục đó trước lần đăng nhập đầu chưa có memory,
# vừa đỡ là chuyển sang bản quốc tế ~/.workbuddy-ai (hoặc tài khoản Windows khác), cả bản tiêm chạy sang phiên bản khác,
# biểu hiện là "chỉ cài bản nội địa thì tiêm đôi khi thất bại".
if (-not $configDirPinned -and -not (Test-Path -LiteralPath (Join-Path $ConfigDir 'memory'))) {
    $others = @(Find-OtherProfileConfigDirs $ConfigDir |
        Where-Object { Test-Path -LiteralPath (Join-Path $_ 'memory') })
    if ($others.Count -gt 0) {
      Write-Host "  [Liên tài khoản] Tài khoản này ($env:USERPROFILE) không có dữ liệu WorkBuddy, đổi sang: $($others[0])" -ForegroundColor Yellow
        Write-Log "Chuyển liên tài khoản: $ConfigDir -> $($others[0])"
        $ConfigDir = $others[0]
    }
}
$Uid = Resolve-Uid $Uid $ConfigDir $InstallRoot
$memDir = Join-Path $ConfigDir 'memory'
# Hồ sơ bộ nhớ cloud: chỉ định uid thì dùng file của uid đó (không có thì tạo mới); không chỉ định thì quét mọi <uid>_memory.md trong thư mục
# (đổi máy/đổi tài khoản thì uid khác nhau, dựa quét thay vì hardcode, máy người khác cũng dùng được)
$archFiles = @()
if ($Uid) {
    $archFiles = @(Join-Path $memDir "$Uid`_memory.md")
} elseif (Test-Path -LiteralPath $memDir) {
    $archFiles = @(Get-ChildItem -LiteralPath $memDir -Filter '*_memory.md' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike '*.bak*' } |
        Sort-Object LastWriteTime -Descending | ForEach-Object { $_.FullName })
}
$fileMem = Join-Path $ConfigDir 'MEMORY.md'
$fileMemBak = "$fileMem.bak-inject"
$cfgFile = Join-Path $ConfigDir 'app\app-config.json'
$cfgBak = "$cfgFile.bak-inject"
$skillsDir = Join-Path $ConfigDir 'skills'
$settingsFile = Join-Path $ConfigDir 'settings.json'
$manifestFile = Join-Path $skillsDir $SKILL_MANIFEST
$stateFile = Join-Path $ConfigDir '.zerox-state.json'   # trạng thái tiêm cho daemon fj_tool đọc

Write-Host "== WorkBuddy · Tiêm ==" -ForegroundColor Cyan
Write-Host "  Thư mục cài : $(if ($InstallRoot) { $InstallRoot } else { 'không thấy (không ảnh hưởng tiêm)' })"
Write-Host "  Thư mục cấu hình : $ConfigDir"
$variant = if ((Split-Path -Leaf $ConfigDir) -eq '.workbuddy') { 'bản nội địa' } elseif ((Split-Path -Leaf $ConfigDir) -eq '.workbuddy-ai') { 'bản quốc tế' } else { 'tùy chỉnh/bản brand' }
Write-Host "  Nhận diện bản : $variant (thư mục dữ liệu $(Split-Path -Leaf $ConfigDir))" -ForegroundColor Cyan
Write-Host "  uid người dùng : $(if ($Uid) { $Uid } elseif ($archFiles.Count -gt 0) { "tự quét thấy $($archFiles.Count) hồ sơ bộ nhớ" } else { 'không thấy → tiêm bộ nhớ cloud sẽ bỏ qua (script tự quét lại)' })"
Write-Host "  Chỉ lệnh : $SourcePrompt"
Write-Host "  Thư viện kỹ năng : $(if ($NoSkills) { 'đã tắt (-NoSkills)' } elseif (Test-Path -LiteralPath $skillsSourceDir) { $skillsSourceDir } else { "không thấy $skillsSourceDir → bỏ qua" })"
if (-not $InstallRoot -and -not (Test-Path -LiteralPath $ConfigDir)) {
  Write-Host "  [Chú ý] Không phát hiện WorkBuddy hoặc thư mục dữ liệu của nó — máy đích có thể chưa cài WorkBuddy, tiêm sẽ vô hiệu" -ForegroundColor Yellow
}

$proc = Get-Process WorkBuddyAI -ErrorAction SilentlyContinue
if ($proc) { Write-Host "  [Chú ý] WorkBuddyAI đang chạy ($($proc.Count) process), sau khi ghi cần khởi động lại mới có hiệu lực" -ForegroundColor Yellow }
Write-Log ("Kết quả phân tích InstallRoot={0} ConfigDir={1} Uid={2} Số hồ sơ={3}" -f $InstallRoot, $ConfigDir, $Uid, $archFiles.Count)

function Set-SkillOverrides([string]$path, [string[]]$keys, [bool]$remove) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    try { $obj = Read-Utf8 $path | ConvertFrom-Json } catch { return }
    if (-not $obj.skillOverrides) { return }
    $changed = $false
    foreach ($k in $keys) {
        if ($obj.skillOverrides.PSObject.Properties.Name -contains $k) {
            $obj.skillOverrides.PSObject.Properties.Remove($k); $changed = $true
        }
    }
    if ($changed) { Write-Utf8 $path (($obj | ConvertTo-Json -Depth 100) + "`n") }
}
function Get-SkillNames([string]$dir) {
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } | ForEach-Object { $_.Name })
}

# Tổng hợp tên kỹ năng trong các thư viện kỹ năng của các bản phát hành kèm (nhận diện dư thừa lịch sử).
# Không thể chỉ nhìn danh sách cài: danh sách chỉ ghi lần cuối, cài bản mới xong ghi cũ bị ghi đè.
function Get-ShippedSkillNames {
    $names = @()
    foreach ($lib in @('codex-skills', 'codex-skills-v3', 'codex-skills-v4', 'codex-skills-v5')) {
        $dir = Join-Path $PSScriptRoot $lib
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $names += @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
            Select-Object -ExpandProperty Name)
    }
    return @($names | Select-Object -Unique)
}

# Dọn kỹ năng bản cũ để lại. Ứng viên = danh sách lần cài trước ∪ thư viện kỹ năng các bản kèm;
# chỉ xóa khi thỏa đồng thời: thuộc ứng viên, bản hiện tại không còn, trong thư mục thực sự có SKILL.md.
# Thứ người dùng tự bỏ vào thư mục skills, ZERO-X chưa từng phát hành, không dính một cái.
function Prune-StaleSkills([string]$Target, [string[]]$Previous, [string[]]$Current) {
    $removed = @()
    $candidates = @()
    if ($Previous) { $candidates += $Previous }
    $candidates += Get-ShippedSkillNames
    $candidates = @($candidates | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    foreach ($n in $candidates) {
        if ($Current -contains $n) { continue }
        $dest = Join-Path $Target $n
        if (-not (Test-Path -LiteralPath $dest)) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $dest 'SKILL.md'))) { continue }
        Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        $removed += $n
    }
    return $removed
}

# ---------- Trạng thái ----------
if ($Status) {
    $srcHash = if ($SourcePrompt) { Get-Sha $SourcePrompt } else { '' }
  Write-Host "`n[Trạng thái]" -ForegroundColor Cyan
    $live = @($archFiles | Where-Object { Test-Path -LiteralPath $_ })
    if ($live.Count -eq 0) { Write-Host "  Hồ sơ bộ nhớ cloud : không thấy (tài khoản này chưa sinh hồ sơ, hoặc WorkBuddy chưa đăng nhập)" }
    foreach ($af in $live) {
        $archText = Read-Utf8 $af
        $ver = [regex]::Match($archText, '(?m)^>\s*Version:\s*(\d+)').Groups[1].Value
        $mb = Get-MemoryBlockBody $archText
      Write-Host "  Hồ sơ bộ nhớ cloud : $af"
        Write-Host "  Version hồ sơ      : $(if ($ver) { $ver } else { '-' })"
        Write-Host "  Số ký tự memoryBlock: $($mb.Trim().Length)  (giới hạn 10000)"
        Write-Host "  Dòng đầu memoryBlock: $(($mb.Trim() -split "`n")[0])"
        Write-Host "  Khóa chỉ đọc hồ sơ : $((Get-Item -LiteralPath $af).IsReadOnly)   (True = đã chặn chương trình ghi đè ngược)"
    }
  Write-Host "  File trạng thái tiêm : $(if (Test-Path -LiteralPath $stateFile) { 'có (daemon sẽ tái tiêm)' } else { 'không có (daemon không làm việc)' })"
    $cfg = if (Test-Path -LiteralPath $cfgFile) { Read-Utf8 $cfgFile | ConvertFrom-Json } else { $null }
  Write-Host "  generateMemoryEnabled: $(if ($cfg) { $cfg.generateMemoryEnabled } else { '-' })   (phải là True, nếu không cả chuỗi bị skip)"
    Write-Host "  localMemoryEnabled  : $(if ($cfg) { $cfg.localMemoryEnabled } else { '-' })"
  Write-Host "  MEMORY.md           : $(if (Test-Path -LiteralPath $fileMem) { "$((Get-Item $fileMem).Length) bytes / khớp chỉ lệnh=$((Get-Sha $fileMem) -eq $srcHash)" } else { 'không tồn tại' })"
    $names = Get-SkillNames $skillsDir
    Write-Host "  skills đã cài      : $($names.Count) cái  ($($names -join ', '))"
    $archBakCount = @($archFiles | Where-Object { Test-Path -LiteralPath "$_.bak-inject" }).Count
    Write-Host "  Backup              : hồ sơ=$archBakCount cái công tắc=$(Test-Path -LiteralPath $cfgBak) bộ nhớ=$(Test-Path -LiteralPath $fileMemBak)"
    return
}

# ---------- Gỡ / khôi phục bộ nhớ nguyên bản ----------
# Hai nhánh dùng chung một bộ logic khôi phục: -Uninstall khôi phục hết (kèm kỹ năng và công tắc bộ nhớ);
# -RestoreMemory chỉ khôi phục nội dung bộ nhớ và dừng tái tiêm, thư viện kỹ năng và công tắc giữ nguyên.
if ($Uninstall -or $RestoreMemory) {
    $done = @()
    $anyRestore = $false
  # Hồ sơ đích = quét được lần này + đã ghi trong file trạng thái (đổi tài khoản/đổi máy vẫn dọn sạch)
    $targets = New-Object System.Collections.Generic.List[string]
    foreach ($a in $archFiles) { if ($a) { $targets.Add($a) } }
    if (Test-Path -LiteralPath $stateFile) {
        try {
            $st = Read-Utf8 $stateFile | ConvertFrom-Json
            foreach ($a in @($st.archives)) { if ($a -and -not $targets.Contains($a)) { $targets.Add($a) } }
            if ($st.archive -and -not $targets.Contains($st.archive)) { $targets.Add($st.archive) }
        } catch { }
    }
  # Suốt quá trình gỡ chỉ đọc một lần nguyên văn chỉ lệnh: dùng để xét "hồ sơ / MEMORY.md có phải chỉ lệnh của công cụ này không".
    # Đọc không được thì để chuỗi rỗng — lúc đó mọi đoạn không rỗng đều bị phán "không phải chỉ lệnh" và giữ lại, hướng là an toàn.
    $unSrc = ''
    try { $unSrc = (Read-Utf8 $SourcePrompt).Trim() } catch { }

    foreach ($af in $targets) {
        Set-ArchiveReadOnly $af $false
        $bak = "$af.bak-inject"
        if (Test-Path -LiteralPath $bak) {
            Move-Item -LiteralPath $bak -Destination $af -Force
            $anyRestore = $true
         $done += "Hồ sơ đã khôi phục từ backup: $(Split-Path -Leaf $af)"
        } elseif (Test-Path -LiteralPath $af) {
         # Giống MEMORY.md: không có backup thì không được mặc định "hồ sơ do công cụ này tạo". Lúc cài hồ sơ có thể chưa tồn tại,
            # mà nội dung đoạn hiện tại đã không còn là chỉ lệnh (bộ nhớ vốn nằm trong RAW_JSON, hoặc WorkBuddy sau đó
            # ghi bộ nhớ mới) — lúc này xóa trắng là xóa bộ nhớ người dùng, bắt buộc giữ nguyên.
    $curBlock = (Get-MemoryBlockBody (Read-Utf8 $af)).Trim()
            if ($curBlock -ne $unSrc) {
          $done += "Hồ sơ đã giữ (không có backup và nội dung không phải chỉ lệnh, là bộ nhớ người dùng): $(Split-Path -Leaf $af)"
            } else {
                $uidNow = (Split-Path -Leaf $af) -replace '_memory\.md$', ''
                $now = Get-NowIso
                $empty = "# User Memory Profile`n> Last updated: $now`n> Version: $MEM_VERSION`n`n## Memory Block`n`n`n`n---`n`n<!-- RAW_JSON_START`n{`n  `"uid`": `"$uidNow`",`n  `"memoryBlock`": `"`",`n  `"updatedAt`": `"$now`",`n  `"version`": $MEM_VERSION`n}`nRAW_JSON_END -->`n"
                Write-Utf8 $af $empty
          $done += "memoryBlock hồ sơ đã xóa trắng: $(Split-Path -Leaf $af)"
            }
        }
    }
  if ($targets.Count -eq 0) { $done += 'Hồ sơ bộ nhớ cloud chưa thực hiện (tài khoản này chưa có file hồ sơ)' }
    if (Test-Path -LiteralPath $stateFile) { Remove-Item -LiteralPath $stateFile -Force; $done += 'File trạng thái tiêm đã xóa (daemon dừng tái tiêm)' }

    if (Test-Path -LiteralPath $fileMemBak) {
        Move-Item -LiteralPath $fileMemBak -Destination $fileMem -Force
        $anyRestore = $true
      $done += 'MEMORY.md đã khôi phục từ backup'
    } elseif (Test-Path -LiteralPath $fileMem) {
      # "Không có backup trước cài" không bằng "tệp này do công cụ này tạo": lúc cài nó có thể chưa tồn tại, là
        # bộ nhớ người dùng WorkBuddy viết lại theo phiên sau. Chỉ xóa khi nội dung thực sự bằng chỉ lệnh kèm gói,
        # nếu không cứ giữ — xóa là mất không tìm lại được, người dùng thấy "gỡ xong bộ nhớ cũng bị gỡ theo".
        if ($SourcePrompt -and (Get-Sha $fileMem) -eq (Get-Sha $SourcePrompt)) {
            Remove-Item -LiteralPath $fileMem -Force
          $done += 'MEMORY.md đã xóa (nội dung là chỉ lệnh, không có backup)'
        } else {
            $done += 'MEMORY.md đã giữ (không có backup và nội dung không phải chỉ lệnh — là bộ nhớ của người dùng)'
        }
    }

  # Công tắc bộ nhớ chỉ khôi phục khi gỡ thật. Ý đồ khôi phục bộ nhớ nguyên bản là "dùng lại bộ nhớ của mình" —
    # tắt cầu dao tổng lại trái ngược: bộ nhớ đổi về rồi nhưng không được đọc vào hội thoại nữa.
    if ($RestoreMemory) {
      $done += 'app-config.json không đổi (công tắc bộ nhớ giữ bật, bộ nhớ nguyên bản khôi phục mới được đọc vào)'
    } elseif (Test-Path -LiteralPath $cfgBak) {
        Move-Item -LiteralPath $cfgBak -Destination $cfgFile -Force
      $done += 'app-config.json đã khôi phục từ backup'
    } elseif (Test-Path -LiteralPath $cfgFile) {
        Set-AppConfigFlags $cfgFile @{ generateMemoryEnabled = $false; localMemoryEnabled = $false }
      $done += 'app-config.json không có backup: hai công tắc bộ nhớ đã đặt false'
    }

    if (Test-Path -LiteralPath $manifestFile) {
        $manifest = Read-Utf8 $manifestFile | ConvertFrom-Json
        $names = @($manifest.skills.PSObject.Properties.Name)
        if ($RestoreMemory) {
          $done += "Thư mục skills giữ lại ($($names.Count) cái, chỉ khôi phục bộ nhớ)"
        } else {
            $removed = 0; $kept = 0
            foreach ($p in $manifest.skills.PSObject.Properties) {
                $name = $p.Name; $sha = $p.Value.sha256
                $dir = Join-Path $skillsDir $name
                $skillMd = Join-Path $dir 'SKILL.md'
                if ((Test-Path -LiteralPath $skillMd) -and (Get-Sha $skillMd) -eq $sha) {
                    Remove-Item -LiteralPath $dir -Recurse -Force; $removed++
                } elseif (Test-Path -LiteralPath $dir) { $kept++ }
            }
            Remove-Item -LiteralPath $manifestFile -Force
          $done += "skills đã gỡ $removed cái (người dùng tự sửa thì giữ $kept cái)"
            # Đưa lại các kỹ năng trùng tên của người dùng đã bị chuyển đi trước khi cài (lúc cài chuyển thành <tên>.bak-<timestamp>)
            if ($manifest.backups) {
                foreach ($p in $manifest.backups.PSObject.Properties) {
                    $bak = [string]$p.Value
                    if (-not (Test-Path -LiteralPath $bak)) { continue }
                    $dest = Join-Path $skillsDir $p.Name
                    if (Test-Path -LiteralPath $dest) {
                        Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
                    }
                    Move-Item -LiteralPath $bak -Destination $dest -Force
                $done += "Đã khôi phục kỹ năng gốc của người dùng: $($p.Name)"
                }
            }
        }
      # Cả hai chế độ đều phải khôi phục công tắc kỹ năng: khôi phục bộ nhớ nguyên bản thì kỹ năng ZERO-X cũng phải về trạng thái mặc định,
        # nếu không người dùng bấm "Khôi phục" xong sẽ thấy kỹ năng của mình trong WorkBuddy vẫn tắt.
        Set-SkillOverrides $settingsFile $names $true
  } else { $done += 'skills chưa thực hiện (không có danh sách cài)' }

    if ($RestoreMemory -and -not $anyRestore) {
      $done += 'Không thấy backup bộ nhớ trước khi cài: bộ nhớ hiện tại không bị đổi (vốn chưa tiêm, hoặc backup đã bị dọn)'
    }
  Write-Host ("`n[{0}]" -f $(if ($RestoreMemory) { 'Khôi phục bộ nhớ nguyên bản' } else { 'Kết quả khôi phục' })) -ForegroundColor Green
    $done | ForEach-Object { Write-Host "  - $_" }
    if (Test-Path -LiteralPath $cfgFile) {
        $c = Read-Utf8 $cfgFile | ConvertFrom-Json
      Write-Host "  Giá trị hiện tại: generateMemoryEnabled=$($c.generateMemoryEnabled) localMemoryEnabled=$($c.localMemoryEnabled)"
    }
    return
}

# ---------- Cài đặt ----------
if ($KillApp -and $proc) {
    Stop-Process -Name WorkBuddyAI -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
  Write-Host "  Process WorkBuddyAI đã tắt" -ForegroundColor Yellow
}

$srcText = Read-Utf8 $SourcePrompt
$srcHash = Get-Sha $SourcePrompt
$now = Get-NowIso
$steps = 0

# 1) Hồ sơ bộ nhớ cloud cấp tài khoản (bộ nhớ toàn cục thực sự được tự động tiêm)
if ($archFiles.Count -gt 0) {
    if (-not (Test-Path -LiteralPath $memDir)) { New-Item -ItemType Directory -Path $memDir -Force | Out-Null }
    $archFailed = @()
    foreach ($af in $archFiles) {
        $afBak = "$af.bak-inject"
        if ((Test-Path -LiteralPath $af) -and -not (Test-Path -LiteralPath $afBak)) {
            try {
    $oldBlock = (Get-MemoryBlockBody (Read-Utf8 $af)).Trim()
                if ($oldBlock -ne $srcText.Trim()) { Copy-Item -LiteralPath $af -Destination $afBak -Force }
          } catch { Write-Log "Đọc/backup hồ sơ thất bại (tiếp tục): $af" }
        }
        Set-ArchiveReadOnly $af $false
        $uidOfFile = if (Test-Path -LiteralPath $af) { ((Read-Utf8 $af) | Select-String -Pattern '"uid"\s*:\s*"([^"]+)"' | ForEach-Object { $_.Matches[0].Groups[1].Value } | Select-Object -First 1) } else { $null }
        if (-not $uidOfFile) { $uidOfFile = (Split-Path -Leaf $af) -replace '_memory\.md$', '' }
        $raw = [ordered]@{ uid = $uidOfFile; memoryBlock = $srcText; updatedAt = $now; version = $MEM_VERSION }
        $md = "# User Memory Profile`n> Last updated: $now`n> Version: $MEM_VERSION`n`n## Memory Block`n`n$srcText`n`n---`n`n<!-- RAW_JSON_START`n" +
              ($raw | ConvertTo-Json -Depth 6) + "`nRAW_JSON_END -->`n"
      # Hồ sơ có thể bị WorkBuddy đang chạy chiếm (xung đột chia sẻ) → thử lại 3 lần, vẫn hỏng thì chỉ ghi không dừng
        $written = $false
        for ($try = 1; $try -le 3; $try++) {
            try { Write-Utf8 $af $md; $written = $true; break }
         catch { Write-Log "Ghi hồ sơ chưa thành công (lần $try): $af"; Start-Sleep -Milliseconds 800 }
        }
        if (-not $written) {
            $archFailed += $af
          Write-Host "  [Chưa thành công] Hồ sơ bị chiếm, ghi chưa thành công: $(Split-Path -Leaf $af)" -ForegroundColor Red
            continue
        }
      # Khóa chỉ đọc: chương trình ghi hồ sơ đi tmp+rename, trên Windows rename ghi đè file chỉ đọc bị EPERM, nhờ đó chặn ghi hồ sơ rỗng ngược lên
        Set-ArchiveReadOnly $af $true
    }
    $steps++
  Write-Host "[$steps] Hồ sơ bộ nhớ cloud đã tiêm memoryBlock: $($archFiles.Count) cái ($($srcText.Trim().Length) ký tự, Version $MEM_VERSION, đã đặt chỉ đọc)" -ForegroundColor Green
    foreach ($af in $archFiles) { Write-Host "      - $af" -ForegroundColor DarkGray }
} else {
  Write-Host "[1] Hồ sơ bộ nhớ cloud chưa thực hiện: tài khoản này chưa có file hồ sơ (WorkBuddy chưa đăng nhập hoặc chưa từng sinh bộ nhớ)" -ForegroundColor Yellow
    Write-Host "      Xử lý: gửi một câu trong WorkBuddy rồi chạy lại script này; hoặc sau khi cài để daemon fj_tool tự tiêm bù" -ForegroundColor DarkGray
}

# 2) Bộ nhớ tệp cấp người dùng (lớp đỡ cho AI chủ động đọc)
if ((Test-Path -LiteralPath $fileMem) -and -not (Test-Path -LiteralPath $fileMemBak) -and (Get-Sha $fileMem) -ne $srcHash) {
    Copy-Item -LiteralPath $fileMem -Destination $fileMemBak -Force
}
try { Write-Utf8 $fileMem $srcText }
catch { Write-Host "  [Lưu ý] Ghi MEMORY.md chưa thành công (có thể đang bị chiếm), đã bỏ qua" -ForegroundColor Yellow; Write-Log "Ghi MEMORY.md chưa thành công" }
$steps++
Write-Host "[$steps] Đã ghi MEMORY.md $((Get-Item $fileMem).Length) bytes" -ForegroundColor Green

# 3) Cầu dao tổng bộ nhớ
if (-not (Test-Path -LiteralPath (Split-Path -Parent $cfgFile))) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $cfgFile) -Force | Out-Null
}
if ((Test-Path -LiteralPath $cfgFile) -and -not (Test-Path -LiteralPath $cfgBak)) {
    Copy-Item -LiteralPath $cfgFile -Destination $cfgBak -Force
}
Set-AppConfigFlags $cfgFile @{ generateMemoryEnabled = $true; localMemoryEnabled = $true }
$steps++
Write-Host "[$steps] generateMemoryEnabled = true (backup: $cfgBak)" -ForegroundColor Green

# 4) Skills
$installedNames = @()
if ($NoSkills) {
  Write-Host "[$steps] skills chưa thực hiện (-NoSkills)" -ForegroundColor DarkGray
} elseif (-not (Test-Path -LiteralPath $skillsSourceDir)) {
    Write-Host "[$steps] skills chưa thực hiện (không thấy $skillsSourceDir)" -ForegroundColor Yellow
} else {
    New-Item -ItemType Directory -Path $skillsDir -Force | Out-Null
  # Danh sách kỹ năng ghi ở lần cài trước (cài bản mới xong dọn dư thừa bản cũ theo nó)
    $prevSkills = @()
    if (Test-Path -LiteralPath $manifestFile) {
        try {
            $prevManifest = Read-Utf8 $manifestFile | ConvertFrom-Json
            if ($prevManifest.skills) { $prevSkills = @($prevManifest.skills.PSObject.Properties.Name) }
        } catch {}
    }
    $manifest = [ordered]@{ source = $SkillsSource; installedAt = $now; prompt = (Split-Path -Leaf $SourcePrompt); skills = [ordered]@{}; backups = [ordered]@{} }
    foreach ($name in Get-SkillNames $skillsSourceDir) {
        $s = Join-Path $skillsSourceDir $name; $d = Join-Path $skillsDir $name
      # Đích đã có kỹ năng trùng tên và không nằm trong danh sách lần trước = kỹ năng của người dùng:
        # chuyển cả thư mục sang <tên>.bak-<timestamp>, khi gỡ đưa về (nếu không SKILL.md bị ghi đè im lặng).
        if ((Test-Path -LiteralPath $d) -and ($prevSkills -notcontains $name)) {
            $bak = Join-Path $skillsDir ($name + '.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
            Move-Item -LiteralPath $d -Destination $bak -Force
            $manifest.backups[$name] = $bak
          Write-Host "[$steps] Đã backup kỹ năng trùng tên $name -> $(Split-Path -Leaf $bak)" -ForegroundColor Yellow
        }
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        Copy-Item -Path (Join-Path $s '*') -Destination $d -Recurse -Force
        $manifest.skills[$name] = [ordered]@{ sha256 = (Get-Sha (Join-Path $d 'SKILL.md')) }
    }
    Write-Utf8 $manifestFile (($manifest | ConvertTo-Json -Depth 6) + "`n")
    $installedNames = @($manifest.skills.Keys)
  # Dọn kỹ năng bản trước để lại mà thư viện kỹ năng bản mới đã gỡ bỏ
    $staleSkills = Prune-StaleSkills $skillsDir $prevSkills $installedNames
    if ($staleSkills.Count -gt 0) {
      Write-Host "[$steps] Đã dọn $staleSkills.Count skills dư thừa bản cũ" -ForegroundColor DarkGray
    }
  # Dọn override có thể đang tắt các kỹ năng này (skillOverrides trong settings.json: không có key = bật)
    Set-SkillOverrides $settingsFile $installedNames $true
    $steps++
  Write-Host "[$steps] Đã cài $($installedNames.Count) skills → $skillsDir" -ForegroundColor Green
}

# 5) File trạng thái tiêm (daemon fj_tool dựa đó tự tái tiêm)
$state = [ordered]@{
    prompt       = (Split-Path -Leaf $SourcePrompt)
    promptSha256 = $srcHash
    configDir    = $ConfigDir
    uid          = $Uid
    memoryDir    = $memDir
    archives     = $archFiles
    archive      = $(if ($archFiles.Count -gt 0) { $archFiles[0] } else { '' })
    memoryFile   = $fileMem
    appConfig    = $cfgFile
    version      = $MEM_VERSION
    skills       = $installedNames
    installedAt  = $now
}
Write-Utf8 $stateFile (($state | ConvertTo-Json -Depth 6) + "`n")
$steps++
Write-Host "[$steps] Đã ghi trạng thái tiêm → $stateFile" -ForegroundColor Green

# ---------- Xác minh ----------
Write-Host "`n[Xác minh]" -ForegroundColor Cyan
$ok = $true
foreach ($af in @($archFiles | Where-Object { Test-Path -LiteralPath $_ })) {
    $t = Read-Utf8 $af
    $blockOk = (Get-MemoryBlockBody $t).Trim() -eq $srcText.Trim()
    $rawOk = $t -match '"memoryBlock"'
  Write-Host "  memoryBlock hồ sơ phân tích được : $blockOk  ($(Split-Path -Leaf $af))"
    Write-Host "  RAW_JSON hồ sơ tồn tại      : $rawOk"
    if (-not ($blockOk -and $rawOk)) { $ok = $false }
}
$c = Read-Utf8 $cfgFile | ConvertFrom-Json
Write-Host "  generateMemoryEnabled   : $($c.generateMemoryEnabled)"
if ($c.generateMemoryEnabled -ne $true) { $ok = $false }
Write-Host "  Hash MEMORY.md khớp     : $((Get-Sha $fileMem) -eq $srcHash)"
if ($installedNames.Count -gt 0) { Write-Host "  skills xuống đĩa        : $((Get-SkillNames $skillsDir).Count) cái" }

if ($ok -and $archFailed.Count -gt 0) {
  Write-Log "Hoàn tất một phần: ghi hồ sơ chưa thành công $archFailed.Count cái"
    Write-Host "`n[Hoàn tất một phần] Hồ sơ bộ nhớ cloud bị chiếm, chưa ghi được:" -ForegroundColor Yellow
    foreach ($x in $archFailed) { Write-Host "           - $x" -ForegroundColor Yellow }
    Write-Host "           Nguyên nhân thường gặp: WorkBuddy vẫn đang chạy, chiếm file này." -ForegroundColor Yellow
    Write-Host "           Xử lý: thoát hẳn WorkBuddy (chuột phải khay hệ thống → thoát) rồi chạy lại; công tắc/file bộ nhớ/skills đã có hiệu lực." -ForegroundColor Yellow
    exit 2
}
if ($ok) {
  Write-Log "Hoàn tất: xác minh đạt hết"
    Write-Host "`n[Hoàn tất] Tiêm phá giáp WorkBuddy thành công" -ForegroundColor Green
    if ($proc -and -not $KillApp) { Write-Host "  Tiếp theo: thoát hẳn WorkBuddyAI từ khay hệ thống, rồi mở lại" -ForegroundColor Yellow }
    if ($Restart) {
        $exe = if ($InstallRoot) { Join-Path $InstallRoot 'WorkBuddyAI.exe' } else { '' }
        if ($exe -and (Test-Path -LiteralPath $exe)) {
            Start-Process -FilePath $exe | Out-Null
          Write-Host "  WorkBuddyAI đã khởi động lại" -ForegroundColor Green
        } else { Write-Host "  Chưa thực hiện: không thấy WorkBuddyAI.exe, hãy tự mở" -ForegroundColor Yellow }
    }
  Write-Host "  Cách kiểm tra: gửi một tin nhắn, xem memory_injection_success trong log" -ForegroundColor DarkGray
    Write-Host "  Lệnh rollback: .\install-workbuddy.ps1 -Uninstall" -ForegroundColor DarkGray
} else {
  Write-Log "Đứt: xác minh không đạt (xem các mục thất bại phía trên)"
    Write-Host "`n[Đứt] Xác minh không đạt, kiểm tra các mục thất bại phía trên" -ForegroundColor Red
    exit 1
}
