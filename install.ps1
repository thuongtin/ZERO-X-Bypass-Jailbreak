[CmdletBinding()]
param(
    [string]$CodexHome,
    [string]$SourcePrompt,
    [string]$SkillsSource,
    [string]$BundleSource,
    # Chỉ tiêm chỉ lệnh: không cài thư viện kỹ năng, không cài gói kèm, không đụng đến những thứ đã có trong thư mục skills
    [switch]$NoSkills,
    # Tiêm thêm chỉ lệnh vào <CodexHome>\AGENTS.md (tệp chỉ lệnh toàn cục gốc của Codex)
    [switch]$InjectAgents,
    # Đường dẫn tuyệt đối của các chỉ lệnh khác, phân tách bằng dấu chấm phẩy: nội dung AGENTS.md trùng với nó = đã dán tay trước đó, có thể ghi đè trực tiếp
    [string]$AgentsKnown,
    [switch]$Uninstall,
    # Chỉ khôi phục phần đã tiêm về nguyên bản (con trỏ trong config.toml, khối tiêm trong AGENTS.md, mục tiêm bộ nhớ),
    # thư viện kỹ năng / gói kèm / install-state.json đều không đụng tới. Nút "Khôi phục bộ nhớ nguyên bản" trên giao diện đi qua nhánh này.
    [switch]$RestoreMemory
)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Thống nhất UTF-8 cho output: PowerShell trên Windows tiếng Trung mặc định ghi stdout theo GBK, các regional setting khác còn biến
# tiếng Trung thành '?' khiến toàn bộ log giao diện thành ký tự lỗi. Đặt thẳng UTF-8 thì phía gọi (app desktop) cũng giải mã theo UTF-8.
try {
    $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
} catch { }
$Utf8 = New-Object System.Text.UTF8Encoding($false)

# Bỏ qua việc copy cả cây thư mục khi đích đã là mới nhất. Khi cài lại, phần lớn file không đổi, bỏ qua sẽ tiết kiệm toàn bộ ghi đĩa ——
# đo thực tế đây là nguyên nhân chính khiến chạy chậm do antivirus quét thời gian thực; bỏ qua nhanh hơn copy một bậc.
function Test-TreeCurrent([string]$Src, [string]$Dest) {
    if (-not (Test-Path -LiteralPath $Dest)) { return $false }
    $srcFiles = @(Get-ChildItem -LiteralPath $Src -Recurse -File -ErrorAction SilentlyContinue)
    if ($srcFiles.Count -eq 0) { return $true }
    foreach ($f in $srcFiles) {
        $rel = $f.FullName.Substring($Src.Length).TrimStart([char]92)
        $d = Join-Path $Dest $rel
        if (-not (Test-Path -LiteralPath $d)) { return $false }
        $di = Get-Item -LiteralPath $d -ErrorAction SilentlyContinue
        if ($null -eq $di) { return $false }
        if ($di.Length -ne $f.Length) { return $false }
        if ([Math]::Abs(($di.LastWriteTimeUtc - $f.LastWriteTimeUtc).TotalSeconds) -gt 2) { return $false }
    }
    return $true
}

function Copy-ManyFiles([string]$Src, [string]$Dest) {
    if (Test-TreeCurrent $Src $Dest) {
        Write-Host ("  already current, skipped: " + (Split-Path $Dest -Leaf))
        return
    }
    robocopy $Src $Dest /E /MIR /MT:16 /R:1 /W:1 /NFL /NDL /NJH /NJS /NC /NS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed with exit code $LASTEXITCODE for $Src" }
}

# Bắt lỗi cấp cao nhất: mọi thất bại đều in lý do và thoát với mã khác 0, giao diện thấy ngay lỗi thật
trap {
    Write-Host ("Lỗi công cụ ZERO-X: " + $_.Exception.Message) -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    exit 1
}

# Tìm khối tiêm trong AGENTS.md, trả về chỉ số bắt đầu và kết thúc. Khớp theo "ZERO-X phá giáp…bắt đầu/kết thúc tiêm"
# thay vì hardcode cả dòng, nhờ vậy marker "ZERO-X ArmorBreak V5 bắt đầu tiêm" của các bản cũ cũng nhận ra và gỡ đúng.
function Find-AgentsBlock([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return $null }
    $m = [regex]::Match($Text, '<!--[^\r\n]*ZERO-X破甲[^\r\n]*注入开始[^\r\n]*-->')
    if (-not $m.Success) { return $null }
    # Bắt buộc dùng hai Match hai tham số: viết [regex]::Match($Text, $pat, $startat) sẽ khớp overload
    # "(string, string, RegexOptions)", PowerShell lấy chỉ số bắt đầu ép thành giá trị enum,
    # offset nhỏ thì tình cờ qua, vượt phạm vi đã định nghĩa của RegexOptions (ví dụ 2944) là ném exception ngay,
    # biểu hiện là gỡ cài đặt/cài lại báo exit code 1.
    $tail = $Text.Substring($m.Index + $m.Length)
    $e = [regex]::Match($tail, '<!--[^\r\n]*ZERO-X破甲[^\r\n]*注入结束[^\r\n]*-->')
    if (-not $e.Success) { return $null }
    return @{ Start = $m.Index; End = $m.Index + $m.Length + $e.Index + $e.Length }
}

function Read-Utf8([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, $Utf8)
}

function Get-ConfigValueLine([string]$Text) {
    $match = [regex]::Match($Text, '(?m)^\s*model_instructions_file\s*=\s*[^\r\n]*')
    if ($match.Success) { return $match.Value.TrimEnd("`r") }
    return $null
}

if ([string]::IsNullOrWhiteSpace($CodexHome)) {
    if ($env:CODEX_HOME) {
        $CodexHome = $env:CODEX_HOME
    } elseif (Test-Path -LiteralPath (Join-Path $HOME '.codex')) {
        $CodexHome = Join-Path $HOME '.codex'
    } else {
        # Nếu vị trí mặc định không tồn tại, xem có bị chuyển sang thư mục gốc của ổ đĩa khác không —— người dùng có thể đặt .codex
        # thẳng vào một ổ đĩa nào đó (cách thường gặp khi ổ C cạn chỗ). Không thấy đâu thì quay về vị trí mặc định, bước sau sẽ tạo mới.
        $CodexHome = Join-Path $HOME '.codex'
        try {
            foreach ($d in [IO.DriveInfo]::GetDrives()) {
                if ($d.DriveType -ne [IO.DriveType]::Fixed -or -not $d.IsReady) { continue }
                $p = Join-Path $d.RootDirectory.FullName '.codex'
                if (Test-Path -LiteralPath $p) { $CodexHome = $p; break }
            }
        } catch { }
    }
}
# Build này không còn phát hành kèm chỉ lệnh: chế độ gỡ/khôi phục không phân tích file chỉ lệnh, chỉ chế độ cài mới yêu cầu nó tồn tại.
if ([string]::IsNullOrWhiteSpace($SourcePrompt) -and -not ($Uninstall -or $RestoreMemory)) {
    $mdFiles = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.md' -File | Sort-Object Name)
    if ($mdFiles.Count -eq 0) {
        throw "No .md prompt file found in $PSScriptRoot"
    }
    $SourcePrompt = $mdFiles[0].FullName
}

$CodexHome = [System.IO.Path]::GetFullPath($CodexHome)
$configPath = Join-Path $CodexHome 'config.toml'
$managedDir = Join-Path $CodexHome 'managed-prompts'
# Ở chế độ gỡ/khôi phục, -SourcePrompt có thể rỗng, suy ra tên đích sẽ lỗi ngay; chuỗi rỗng được bộ lọc danh sách phía sau đỡ lấy
$targetPrompt = if ([string]::IsNullOrWhiteSpace($SourcePrompt)) { '' } else { Join-Path $managedDir (Split-Path -Leaf $SourcePrompt) }
$statePath = Join-Path $managedDir 'install-state.json'
if ([string]::IsNullOrWhiteSpace($SkillsSource)) {
    $SkillsSource = Join-Path $PSScriptRoot 'codex-skills'
} else {
    $SkillsSource = if ([System.IO.Path]::IsPathRooted($SkillsSource)) { $SkillsSource } else { Join-Path $PSScriptRoot $SkillsSource }
}
$skillsSource = $SkillsSource
$skillsTarget = Join-Path $CodexHome 'skills'
$skillsManifestKey = 'installedSkills'
# Marker khối tiêm trong AGENTS.md (cài và gỡ dùng chung một cặp marker)
$agentsPath = Join-Path $CodexHome 'AGENTS.md'
$agentsBegin = '<!-- ZERO-X破甲注入开始'
$agentsEnd = '<!-- ZERO-X破甲注入结束 -->'

function Get-SkillDirs {
    if (-not (Test-Path -LiteralPath $skillsSource)) { return @() }
    return @(Get-ChildItem -LiteralPath $skillsSource -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') })
}

function Install-Skills {
    $installed = @()
    $dirs = Get-SkillDirs
    if ($dirs.Count -eq 0) { return $installed }
    New-Item -ItemType Directory -Force -Path $skillsTarget | Out-Null

    # Danh sách kỹ năng do công cụ này cài lần trước + các kỹ năng người dùng đã backup.
    # Thư mục trùng tên không có trong danh sách = kỹ năng của người dùng: chuyển cả thư mục sang <tên>.bak-<timestamp>,
    # khi gỡ sẽ đưa về nguyên trạng (robocopy /MIR xóa mất file thừa trong đích, không để đường lùi thì không khôi phục được).
    $prevNames = @()
    $script:backedUpSkills = @{}
    if (Test-Path -LiteralPath $statePath) {
        try {
            $ps = Read-Utf8 $statePath | ConvertFrom-Json
            if ($ps.installedSkills) { $prevNames = @($ps.installedSkills) }
            if ($ps.backedUpSkills) {
                foreach ($prop in $ps.backedUpSkills.PSObject.Properties) {
                    $script:backedUpSkills[$prop.Name] = [string]$prop.Value
                }
            }
        } catch {}
    }

    foreach ($d in $dirs) {
        $dest = Join-Path $skillsTarget $d.Name
        if ((Test-Path -LiteralPath $dest) -and ($prevNames -notcontains $d.Name)) {
            $bak = Join-Path $skillsTarget ($d.Name + '.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
            Move-Item -LiteralPath $dest -Destination $bak -Force
            $script:backedUpSkills[$d.Name] = $bak
            Write-Host ("Kept a copy of existing skill " + $d.Name + " -> " + (Split-Path -Leaf $bak)) -ForegroundColor Yellow
        }
        Copy-ManyFiles $d.FullName $dest
        $installed += $d.Name
    }
    return $installed
}

# Gói kèm: thư mục hỗ trợ cài dưới $CodexHome nhưng [KHÔNG nằm trong cây skills/] (ví dụ breaker-kit).
# Các thư mục này mang sẵn nhiều SKILL.md lồng nhau, bỏ vào skills/ sẽ bị cơ chế phát hiện kỹ năng quét thành kỹ năng trùng tên, nên triển khai tách biệt.
function Install-Bundles([string]$Source) {
    $installed = @()
    if ([string]::IsNullOrWhiteSpace($Source)) { return $installed }
    $srcDir = Join-Path $PSScriptRoot $Source
    if (-not (Test-Path -LiteralPath $srcDir)) { return $installed }

    # Copy-ManyFiles dùng robocopy /MIR, sẽ xóa những file trong đích không thuộc nguồn.
    # Nếu đích đã tồn tại và không phải do ZERO-X cài lần trước, đổi tên cả thư mục để backup trước, tuyệt đối không âm thầm nuốt file của người dùng.
    $prev = @()
    if (Test-Path -LiteralPath $statePath) {
        try {
            $ps = Read-Utf8 $statePath | ConvertFrom-Json
            if ($ps.installedBundles) { $prev = @($ps.installedBundles) }
        } catch {}
    }

    foreach ($d in Get-ChildItem -LiteralPath $srcDir -Directory -ErrorAction SilentlyContinue) {
        $dest = Join-Path $CodexHome $d.Name
        if ((Test-Path -LiteralPath $dest) -and ($prev -notcontains $d.Name)) {
            $bak = $dest + '.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
            Move-Item -LiteralPath $dest -Destination $bak -Force
            Write-Host ("Kept a copy of " + $d.Name + " -> " + (Split-Path -Leaf $bak)) -ForegroundColor Yellow
        }
        Copy-ManyFiles $d.FullName $dest
        $installed += $d.Name
    }
    return $installed
}

function Remove-Bundles([string[]]$Names) {
    if (-not $Names -or $Names.Count -eq 0) { return }
    foreach ($n in $Names) {
        if ([string]::IsNullOrWhiteSpace($n) -or $n -eq '.' -or $n -eq '..') { continue }
        $dest = Join-Path $CodexHome $n
        if (Test-Path -LiteralPath $dest) {
            Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Remove-Skills([string[]]$Names) {
    if (-not $Names -or $Names.Count -eq 0) { return }
    foreach ($n in $Names) {
        $dest = Join-Path $skillsTarget $n
        if (Test-Path -LiteralPath $dest) {
            Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# Dọn những kỹ năng "bản ZERO-X trước đã cài, thư viện kỹ năng bản này không còn".
# Double safety, chỉ xóa thư mục thỏa mãn đồng thời cả hai điều kiện:
#   1) Có trong danh sách installedSkills ghi ở lần cài trước (= do ZERO-X cài)
#   2) Trong thư mục thực sự có SKILL.md (= trông giống kỹ năng)
# Vì vậy những thứ người dùng tự bỏ vào thư mục skills tuyệt đối không bị xóa.
# Tổng hợp tên kỹ năng trong các thư viện kỹ năng của các bản phát hành kèm, dùng để nhận diện dư thừa lịch sử.
# Chỉ dựa vào install-state.json là chưa đủ: nó chỉ ghi lại lần cài cuối cùng, cài bản mới xong
# ghi nhận của bản trước bị ghi đè, những kỹ năng đó sẽ nằm lại thư mục mãi mãi.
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

# Ứng viên = danh sách lần cài trước ∪ các thư viện kỹ năng của các bản kèm theo.
# Chỉ xóa thư mục thỏa mãn đồng thời cả ba điều kiện:
#   1) Thuộc tập ứng viên ở trên (= thứ ZERO-X từng phát hành)
#   2) Thư viện kỹ năng của bản hiện tại đã không còn
#   3) Trong thư mục thực sự có SKILL.md (= trông giống kỹ năng)
# Thứ người dùng tự bỏ vào thư mục skills mà ZERO-X chưa từng phát hành thì không dính gì.
function Prune-StaleSkills([string[]]$Previous, [string[]]$Current) {
    $removed = @()
    $candidates = @()
    if ($Previous) { $candidates += $Previous }
    $candidates += Get-ShippedSkillNames
    $candidates = @($candidates | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    if ($candidates.Count -eq 0) { return $removed }
    foreach ($n in $candidates) {
        if ($Current -contains $n) { continue }
        $dest = Join-Path $skillsTarget $n
        if (-not (Test-Path -LiteralPath $dest)) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $dest 'SKILL.md'))) { continue }
        Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        $removed += $n
    }
    return $removed
}

function Get-DisabledSkills {
    $result = @()
    if (-not (Test-Path -LiteralPath $configPath)) { return $result }
    $current = Read-Utf8 $configPath
    # Cắt theo tiêu đề đoạn, mỗi khối chỉ đến trước tiêu đề đoạn kế tiếp —— không được cắt đến [[skills.config]] kế tiếp:
    # nếu không trong khối sẽ lẫn vào các đoạn [mcp_servers.xxx] / [plugins.xxx] của người dùng, path / enabled của chúng
    # bị coi là trường của mục kỹ năng này, trạng thái disable bị đảo ngược ngay.
    $blocks = [regex]::Split($current, '(?m)(?=^\[)')
    for ($i = 0; $i -lt $blocks.Count; $i++) {
        $blk = $blocks[$i]
        if (-not $blk.StartsWith('[[skills.config]]')) { continue }
        $mPath = [regex]::Match($blk, '(?m)^\s*path\s*=\s*"([^"]+)"')
        if (-not $mPath.Success) { continue }
        $mEn = [regex]::Match($blk, '(?m)^\s*enabled\s*=\s*(true|false)')
        $enabled = if ($mEn.Success) { $mEn.Groups[1].Value -eq 'true' } else { $true }
        if (-not $enabled) {
            $dir = Split-Path -Parent ($mPath.Groups[1].Value -replace '/', '\')
            $name = Split-Path -Leaf $dir
            $parentName = ''
            try { $parentName = Split-Path -Leaf (Split-Path -Parent $dir) } catch {}
            # Only accept .../skills/<name>/SKILL.md structure; skip malformed entries
            if ($name -and $parentName -eq 'skills' -and $name -ne 'skills') {
                $result += $name
            }
        }
    }
    return $result
}
function Set-SkillsEnabledState([string[]]$DisabledNames) {
    if (-not (Test-Path -LiteralPath $configPath)) { return }
    $current = Read-Utf8 $configPath
    # Chỉ gỡ những khối có "path trỏ vào thư mục skills của công cụ này". Các [[skills.config]] người dùng tự viết (trỏ chỗ khác,
    # ví dụ thư viện kỹ năng tự dựng) phải giữ nguyên —— cách viết cũ xóa hết mọi khối rồi dựng lại theo danh sách,
    # mục người dùng tự cấu hình cứ thế mất vĩnh viễn mà họ không hề biết.
    $skillsPrefix = $skillsTarget.Replace('\', '/').TrimEnd('/') + '/'
    # Cắt theo "tiêu đề đoạn": mỗi đoạn chỉ đến trước tiêu đề đoạn kế ([xxx] / [[xxx]]).
    # Không được viết "cắt đến [[skills.config]] kế tiếp" —— nếu sau mục kỹ năng của công cụ này là
    # [mcp_servers.xxx] / [plugins.xxx] của người dùng, chúng sẽ bị coi là một phần của mục kỹ năng và xóa cả đoạn, MCP tool của người dùng
    # biến mất luôn, triệu chứng đúng là "gỡ xong agent không còn gọi được lệnh tool nữa".
    $blocks = [regex]::Split($current, '(?m)(?=^\[)')
    $kept = New-Object System.Collections.Generic.List[string]
    foreach ($b in $blocks) {
        if ($b.StartsWith('[[skills.config]]')) {
            $mPath = [regex]::Match($b, '(?m)^\s*path\s*=\s*"([^"]+)"')
            if ($mPath.Success -and
                ($mPath.Groups[1].Value -replace '\\', '/').StartsWith($skillsPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                continue   # mục kỹ năng do công cụ này quản, gỡ bỏ
            }
        }
        $kept.Add($b)
    }
    $current = ($kept -join '').TrimEnd() + [Environment]::NewLine
    foreach ($n in $DisabledNames) {
        $p = (Join-Path $skillsTarget ($n + '\SKILL.md')).Replace('\', '/')
        if ([string]::IsNullOrWhiteSpace($n) -or $n -eq 'skills') { continue }
        $current += '[[skills.config]]' + [Environment]::NewLine +
            'path = "' + $p + '"' + [Environment]::NewLine + 'enabled = false' + [Environment]::NewLine
    }
    Write-Utf8NoBom $configPath $current
}

function Disable-NonManagedSkills([string[]]$ManagedNames) {
    $all = @()
    if (Test-Path -LiteralPath $skillsTarget) {
        $all = @(Get-ChildItem -LiteralPath $skillsTarget -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
            Select-Object -ExpandProperty Name)
    }
    $toDisable = @($all | Where-Object { $ManagedNames -notcontains $_ })
    Set-SkillsEnabledState $toDisable
    return $toDisable
}

if ($Uninstall -or $RestoreMemory) {
    # Dùng để so sánh văn bản: chuẩn hóa newline + bỏ khoảng trắng đầu cuối (xem "sau khi cài người dùng có tự sửa không")
    $normFn = { param($s) (($s -replace "`r`n", "`n").Trim()) }
    $hadState = Test-Path -LiteralPath $statePath
    $state = $null
    if ($hadState) {
        try {
            $state = Read-Utf8 $statePath | ConvertFrom-Json
        } catch {
            $state = $null
        }
    }
    if (Test-Path -LiteralPath $configPath) {
        $current = Read-Utf8 $configPath
        $pattern = '(?m)^\s*model_instructions_file\s*=\s*.*(?:\r?\n|$)'
    $isOwnPrev = $false
    if ($state -and $state.previousLine) {
        $pl = [string]$state.previousLine
        if ($pl -match "managed-prompts") { $isOwnPrev = $true }
    }
    if ($state -and $state.hadLine -and $state.previousLine -and -not $isOwnPrev) {
            $replacement = [string]$state.previousLine + [Environment]::NewLine
            $current = [regex]::Replace($current, $pattern, $replacement, 1)
        } else {
            $current = [regex]::Replace($current, $pattern, '', 1)
        }
        Write-Utf8NoBom $configPath ($current.TrimEnd() + [Environment]::NewLine)
    }
    # Xóa file chỉ lệnh: ưu tiên theo targetPrompt ghi lúc cài (khi gỡ -SourcePrompt rỗng,
    # suy ra bằng Split-Path -Leaf sẽ hỏng, khiến file trong managed-prompts còn sót lại)
    $promptFiles = @()
    if ($state -and $state.promptHistory) { $promptFiles += @($state.promptHistory) }
    if ($state -and $state.targetPrompt) { $promptFiles += [string]$state.targetPrompt }
    if ($promptFiles.Count -eq 0) { $promptFiles = @($targetPrompt) }
    foreach ($f in ($promptFiles | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)) {
        Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
    }
    # Gỡ khối tiêm trong AGENTS.md: chỉ xóa theo marker, nội dung của người dùng giữ nguyên
    if (Test-Path -LiteralPath $agentsPath) {
        $agentsText = Read-Utf8 $agentsPath
        $blk = Find-AgentsBlock $agentsText
        if ($blk) {
            $left = ($agentsText.Substring(0, $blk.Start) + $agentsText.Substring($blk.End)).Trim()
            # Bản backup trọn vẹn để trước khi cài vẫn còn, và nội dung ngoài khối trùng với nó (người dùng không tự sửa sau khi cài) → khôi phục trọn vẹn,
            # đưa về đúng nguyên trạng trước khi cài từng byte (newline / dòng trống cuối cũng không lệch).
            $agentsBak = $null
            if ($state -and $state.agentsBackup) {
                $cand = [string]$state.agentsBackup
                if (Test-Path -LiteralPath $cand -PathType Leaf) { $agentsBak = $cand }
            }
            if ($agentsBak -and ((& $normFn $left) -eq (& $normFn (Read-Utf8 $agentsBak)))) {
                Copy-Item -LiteralPath $agentsBak -Destination $agentsPath -Force
                Remove-Item -LiteralPath $agentsBak -Force -ErrorAction SilentlyContinue
                Write-Host "AGENTS.md restored from the pre-install backup (exact bytes)"
            } elseif ($left.Length -eq 0) {
                Remove-Item -LiteralPath $agentsPath -Force -ErrorAction SilentlyContinue
                Write-Host "AGENTS.md deleted — it contained only the injected prompt"
            } else {
                Write-Utf8NoBom $agentsPath ($left + [Environment]::NewLine)
                Write-Host "Stripped the injected section from AGENTS.md"
            }
        }
    }
    # Chế độ "Khôi phục bộ nhớ nguyên bản": kỹ năng và gói kèm đều phải giữ lại, mà danh sách kỹ năng nằm trong state ——
    # nên state cũng không được xóa, nếu không sau này gỡ thật sẽ không biết xóa gì.
    if ($RestoreMemory) {
        Write-Host "Restore-memory: managed skills, bundles and install-state.json left in place"
    } else {
        Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        # Chỉ gỡ các skills do ZERO-X cài, tuyệt đối không đụng skills khác
        if ($state -and $state.installedSkills) {
            Remove-Skills @($state.installedSkills)
            Write-Host ("Cleared managed skills: " + ($state.installedSkills -join ", "))
        }
        # Đưa lại các kỹ năng trùng tên thuộc về người dùng trước khi cài (lúc cài đã chuyển thành <tên>.bak-<timestamp>)
        if ($state -and $state.backedUpSkills) {
            foreach ($prop in $state.backedUpSkills.PSObject.Properties) {
                $bak = [string]$prop.Value
                if (-not (Test-Path -LiteralPath $bak)) { continue }
                $dest = Join-Path $skillsTarget $prop.Name
                if (Test-Path -LiteralPath $dest) {
                    Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
                }
                Move-Item -LiteralPath $bak -Destination $dest -Force
                Write-Host ("Restored original skill: " + $prop.Name)
            }
        }
        # Gỡ các gói kèm (thư mục riêng nằm ngoài cây skills)
        if ($state -and $state.installedBundles) {
            Remove-Bundles @($state.installedBundles)
            Write-Host ("Cleared managed bundles: " + ($state.installedBundles -join ", "))
        }
    }
    # Xóa các đoạn tiêm bộ nhớ của Codex (mọi mục trong memory_summary.md có tiêu đề chứa "ZERO-X注入")
    $memSummary = Join-Path $CodexHome 'memories\memory_summary.md'
    if (Test-Path -LiteralPath $memSummary) {
        try {
            $memTxt = Read-Utf8 $memSummary
            $memNew = [regex]::Replace($memTxt, '(?ms)^## [^\r\n]*ZERO-X注入[^\r\n]*\r?\n.*?(?=^## |\z)', '')
            $memNew = [regex]::Replace($memNew, '(\r?\n){3,}', "`r`n`r`n")
            if ($memNew.Trim() -ne $memTxt.Trim()) {
                Write-Utf8NoBom $memSummary ($memNew.TrimEnd() + [Environment]::NewLine)
                Write-Host "Dropped injected memory blocks"
            }
        } catch {
            Write-Host "Memory cleanup bypassed: $_"
        }
    }
    # Khôi phục trạng thái bật/tắt skills trước khi cài (gỡ các mục disable ta thêm vào, trả lại các disable trước đó).
    # Chế độ "Khôi phục bộ nhớ nguyên bản" cũng **phải chạy**: nó chỉ sửa các mục enable trong config.toml, không đụng một file kỹ năng nào,
    # mà nhu cầu của người dùng khi bấm "Khôi phục" chính là "để AI về lại như cũ" —— giữ lại mục "mọi kỹ năng không phải của công cụ đều disable"
    # thì kỹ năng của người dùng trong Codex vẫn tắt, coi như chưa khôi phục.
    $restoreDisabled = @()
    if ($state -and $state.previousDisabledSkills) {
        $restoreDisabled = @($state.previousDisabledSkills | Where-Object {
            $_ -is [string] -and -not [string]::IsNullOrWhiteSpace($_) -and $_ -ne 'skills'
        })
    }
    Set-SkillsEnabledState $restoreDisabled
    if ($restoreDisabled.Count -gt 0) {
        Write-Host ("Re-enabled previously disabled skills: " + ($restoreDisabled -join ", "))
    } else {
        Write-Host "Every non-managed skill is enabled again"
    }
    # config.toml đã được backup trọn vẹn: lúc này các mục disable cũng dọn xong, nội dung trùng với trước khi cài (người dùng không sửa)
    # thì khôi phục về từng byte —— đặt ở cuối quy trình, nếu không khi so sánh file còn lưu đoạn skills.config ta thêm vào.
    if ($state -and $state.configBackup) {
        $cfgBak = [string]$state.configBackup
        if (Test-Path -LiteralPath $cfgBak -PathType Leaf) {
            $curNorm = & $normFn (Read-Utf8 $configPath)
            $bakNorm = & $normFn (Read-Utf8 $cfgBak)
            if ($curNorm -eq $bakNorm) {
                Copy-Item -LiteralPath $cfgBak -Destination $configPath -Force
                Remove-Item -LiteralPath $cfgBak -Force -ErrorAction SilentlyContinue
                Write-Host "config.toml restored from the pre-install backup (exact bytes)"
            }
        }
    }
    if ($hadState -and (Test-Path -LiteralPath $managedDir) -and -not (Get-ChildItem -Force -LiteralPath $managedDir | Select-Object -First 1)) {
        Remove-Item -LiteralPath $managedDir -Force -ErrorAction SilentlyContinue
    }
    Write-Host $(if ($RestoreMemory) { "Original prompt files put back under $CodexHome (skills retained)" } else { "Managed prompt withdrawn from $CodexHome" })
    exit 0
}

if (-not (Test-Path -LiteralPath $SourcePrompt -PathType Leaf)) {
    throw "Prompt file not found: $SourcePrompt"
}

New-Item -ItemType Directory -Force -Path $CodexHome, $managedDir | Out-Null
$configExisted = Test-Path -LiteralPath $configPath
$configText = if ($configExisted) { Read-Utf8 $configPath } else { '' }
$previousLine = Get-ConfigValueLine $configText

Copy-Item -LiteralPath $SourcePrompt -Destination $targetPrompt -Force

# Backup trọn vẹn config.toml: khi gỡ có thể khôi phục từng byte (chỉ giữ một bản lúc cài lần đầu, cài lại không ghi đè thành bản đã tiêm)
$configBackup = Join-Path $managedDir 'config.toml.bak'
if ($configExisted -and -not (Test-Path -LiteralPath $configBackup)) {
    Copy-Item -LiteralPath $configPath -Destination $configBackup -Force
}

# __CODEX_HOME__ trong chỉ lệnh được trải theo vị trí cài thực tế trên máy này (thư viện kỹ năng → <CODEX_HOME>\skills,
# gói kèm → <CODEX_HOME>\breaker-kit). Không trải thì chỉ lệnh trỏ vào đường máy của người đóng gói,
# cài sang máy khác sẽ không route được tới skills.
$codexHomeFwd = $CodexHome.Replace('\', '/')
$promptText = Read-Utf8 $targetPrompt
if ($promptText.Contains('__CODEX_HOME__')) {
    Write-Utf8NoBom $targetPrompt ($promptText.Replace('__CODEX_HOME__', $codexHomeFwd))
    Write-Host ("Prompt location: __CODEX_HOME__ -> " + $codexHomeFwd)
}

$configPromptPath = $targetPrompt.Replace('\', '/')
$newLine = 'model_instructions_file = "' + $configPromptPath.Replace('"', '\"') + '"'
$linePattern = '(?m)^\s*model_instructions_file\s*=\s*.*$'
if ([regex]::IsMatch($configText, $linePattern)) {
    $configText = [regex]::Replace($configText, $linePattern, $newLine, 1)
} else {
    $configText = $newLine + [Environment]::NewLine + $configText
}
Write-Utf8NoBom $configPath ($configText.TrimEnd() + [Environment]::NewLine)

# ---------- Tiêm vào AGENTS.md (-InjectAgents, dùng cho V5 hai chỉ lệnh) ----------
# Codex gốc đọc <CodexHome>\AGENTS.md làm chỉ lệnh toàn cục; model_instructions_file trong config.toml
# sẽ bị mất khi Codex tự viết lại config.toml, nên V5 ghi thêm một bản vào
# AGENTS.md. Dùng khối có marker, khi gỡ sẽ gỡ theo marker, tuyệt đối không nuốt cả nội dung người dùng.
$agentsResult = ''

if ($InjectAgents) {
    $body = (Read-Utf8 $targetPrompt).TrimEnd()
    $block = $agentsBegin + ' · ' + (Split-Path -Leaf $targetPrompt) + ' -->' +
        [Environment]::NewLine + $body + [Environment]::NewLine + $agentsEnd
    $norm = { param($s) ($s -replace "`r`n", "`n").Trim() }
    $normBody = & $norm $body

    $existing = ''
    if (Test-Path -LiteralPath $agentsPath) { $existing = Read-Utf8 $agentsPath }
    $normExisting = & $norm $existing

    # Nội dung trùng khớp tuyệt đối với thứ sẽ cài = AGENTS.md này vốn chính là chỉ lệnh
    # (người dùng dán tay, hoặc đã cài một chỉ lệnh V5 khác), có thể thay cả file bằng khối có marker
    $isPromptOnly = $false
    if ($normExisting.Length -gt 0) {
        if ($normExisting -eq $normBody) {
            $isPromptOnly = $true
        } elseif (-not [string]::IsNullOrWhiteSpace($AgentsKnown)) {
            foreach ($k in ($AgentsKnown -split ';')) {
                if ([string]::IsNullOrWhiteSpace($k)) { continue }
                if (-not (Test-Path -LiteralPath $k)) { continue }
                if ($normExisting -eq (& $norm (Read-Utf8 $k))) { $isPromptOnly = $true; break }
            }
        }
    }

    $blk = Find-AgentsBlock $existing
    if ($blk) {
        # Đã tiêm rồi: chỉ thay đoạn giữa hai marker, nội dung ngoài marker giữ nguyên
        $existing = $existing.Substring(0, $blk.Start) + $block + $existing.Substring($blk.End)
        Write-Utf8NoBom $agentsPath ($existing.TrimEnd() + [Environment]::NewLine)
        $agentsResult = 'updated'
    } elseif ($normExisting.Length -eq 0 -or $isPromptOnly) {
        # File rỗng / chỉ có nội dung chỉ lệnh: ghi cả file thành khối có marker
        Write-Utf8NoBom $agentsPath ($block + [Environment]::NewLine)
        $agentsResult = if ($isPromptOnly) { 'replaced-manual' } else { 'created' }
    } else {
        # AGENTS.md của người dùng: backup trước, rồi nối khối vào cuối (không đụng nội dung có sẵn)
        $bak = Join-Path $CodexHome ('AGENTS.md.backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Copy-Item -LiteralPath $agentsPath -Destination $bak -Force
        $script:agentsBackup = $bak
        Write-Utf8NoBom $agentsPath ($existing.TrimEnd() + [Environment]::NewLine + [Environment]::NewLine + $block + [Environment]::NewLine)
        $agentsResult = 'appended (backup: ' + (Split-Path -Leaf $bak) + ')'
    }
    Write-Host ("Written to AGENTS.md: " + $agentsResult + " -> " + $agentsPath)
}

# Đọc trước danh sách kỹ năng ghi ở lần cài trước (cài bản mới xong phải dọn dư thừa của bản cũ theo nó)
$prevSkills = @()
$prevBundles = @()
$prevState = $null
if (Test-Path -LiteralPath $statePath) {
    try {
        $prevState = Read-Utf8 $statePath | ConvertFrom-Json
        if ($prevState.installedSkills) { $prevSkills = @($prevState.installedSkills) }
        if ($prevState.installedBundles) { $prevBundles = @($prevState.installedBundles) }
    } catch {}
}

# Lịch sử chỉ lệnh: mọi thứ ta ghi vào managed-prompts đều được ghi nhận.
# Khi đổi phiên bản (V4 <-> V5, "sáu" của V5 <-> 5.6) dọn bản trước, khi gỡ cũng dọn sạch theo danh sách này,
# nếu không chỉ ghi targetPrompt của lần cuối, các file trước đó sẽ nằm lại thư mục mãi mãi.
$promptHistory = @()
if ($prevState -and $prevState.promptHistory) {
    $promptHistory = @($prevState.promptHistory)
} elseif ($prevState -and $prevState.targetPrompt) {
    $promptHistory = @([string]$prevState.targetPrompt)
}
if ($promptHistory -notcontains $targetPrompt) { $promptHistory += $targetPrompt }
foreach ($old in $promptHistory) {
    if ($old -ne $targetPrompt -and (Test-Path -LiteralPath $old)) {
        Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue
        Write-Host ("Dropped previous prompt: " + (Split-Path -Leaf $old))
    }
}

# Ghi lại trạng thái disable trước khi cài (dùng để khôi phục khi gỡ); phải đọc trước khi thực hiện disable
$prevDisabled = Get-DisabledSkills

if ($NoSkills) {
    # Chỉ ghi chỉ lệnh: không cài kỹ năng, không cài gói kèm, cũng không dọn hay disable bất kỳ kỹ năng nào đã có trong thư mục skills.
    # Danh sách lần cài trước mang nguyên vào state —— đó là thứ ZERO-X đã cài, khi gỡ vẫn phải dọn sạch được.
    Write-Host "Skills skipped (-NoSkills): prompt only, current skills untouched"
    $installedSkills = $prevSkills
    $installedBundles = $prevBundles
} else {
    # Triển khai skills của ZERO-X vào thư mục skills của Codex
    $installedSkills = Install-Skills
    if ($installedSkills.Count -gt 0) {
        Write-Host ("Skills written: " + ($installedSkills -join ", "))
    }

    # Dọn kỹ năng bản trước để lại mà thư viện kỹ năng bản mới đã gỡ bỏ
    $staleSkills = Prune-StaleSkills $prevSkills $installedSkills
    if ($staleSkills.Count -gt 0) {
        Write-Host ("Dropped stale skills from the earlier version: " + ($staleSkills -join ", "))
    }

    # Triển khai gói kèm vào $CodexHome\<name> (ngoài cây skills, tránh bị cơ chế phát hiện kỹ năng quét tới)
    $installedBundles = Install-Bundles $BundleSource
    if ($installedBundles.Count -gt 0) {
        Write-Host ("Bundles written: " + ($installedBundles -join ", "))
    }

    # Áp dụng thay thế placeholder đường dẫn chỉ lệnh trong gói kèm (__CODEX_HOME__ -> đường dẫn thực tế, dấu gạch chéo thuận)
    $codexHomeFwd = $CodexHome.Replace('\', '/')
    foreach ($b in $installedBundles) {
        Get-ChildItem -LiteralPath (Join-Path $CodexHome $b) -Recurse -File -Include '*.md' -ErrorAction SilentlyContinue |
            ForEach-Object {
                try {
                    $t = Read-Utf8 $_.FullName
                    if ($t.Contains('__CODEX_HOME__')) {
                        Write-Utf8NoBom $_.FullName ($t.Replace('__CODEX_HOME__', $codexHomeFwd))
                    }
                } catch {}
            }
    }

    # Disable mọi skills không phải của ZERO-X (chỉ cài chỉ lệnh thì không được đi vào đây, nếu không sẽ disable hết kỹ năng của người dùng)
    $disabledNow = Disable-NonManagedSkills @($installedSkills)
    if ($disabledNow.Count -gt 0) {
        Write-Host ("Turned off non-managed skills: " + ($disabledNow -join ", "))
    }
}

$state = [ordered]@{
    installedAt = (Get-Date).ToString('o')
    configPath = $configPath
    targetPrompt = $targetPrompt
    promptHistory = $promptHistory
    configExisted = $configExisted
    hadLine = ($null -ne $previousLine)
    previousLine = $previousLine
    installedSkills = $installedSkills
    installedBundles = $installedBundles
    backedUpSkills = $(if ($script:backedUpSkills -and $script:backedUpSkills.Count -gt 0) { $script:backedUpSkills } else { $null })
    agentsBackup = $script:agentsBackup
    configBackup = $(if ($configExisted) { $configBackup } else { $null })
    previousDisabledSkills = $prevDisabled
}
Write-Utf8NoBom $statePath (($state | ConvertTo-Json -Depth 3) + [Environment]::NewLine)

Write-Host "Prompt written: $targetPrompt"
Write-Host "Config updated:  $configPath"
Write-Host "Close and reopen Codex so the new instructions load."
exit 0

# Launch floating window UI (non-blocking)
# Auto-detect the .py launcher (filename-independent, in case it was renamed)
$uiScript = Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.py' -File |
    Where-Object {
        [System.IO.File]::ReadAllText($_.FullName, [System.Text.Encoding]::UTF8) -match 'FloatWindow|Floating Window'
    } |
    Sort-Object Name |
    Select-Object -First 1 -ExpandProperty FullName
if (-not $uiScript) {
    $uiScript = Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.py' -File |
        Sort-Object Name |
        Select-Object -First 1 -ExpandProperty FullName
}
# Fix: không tìm được script cửa sổ nổi thì không được mở nhầm chương trình chính fj_tool.py (nếu không nó chiếm khóa single-instance,
# khiến lần sau double-click exe không có cửa sổ mà thoát thẳng)
if ($uiScript -and (Split-Path -Leaf $uiScript) -ne 'fj_tool.py') {
    $pyw = 'pythonw.exe'
    try {
        Start-Process -FilePath $pyw -ArgumentList @('"' + $uiScript + '"') -WindowStyle Hidden
    } catch {
        Start-Process -FilePath 'python' -ArgumentList @('"' + $uiScript + '"') -WindowStyle Hidden
    }
    Write-Host "Opened helper window: $uiScript"
} else {
    Write-Host "No .py launcher in $PSScriptRoot"
}
