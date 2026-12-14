[CmdletBinding()]
param(
    [string]$ZcodeHome,
    [string]$SourcePrompt,
    [string]$MemorySourcePrompt,
    [string]$SkillsSource,
    [string]$WorkspacePath,
    [switch]$PatchSystemPrompt,
    [switch]$Uninstall,
  # Chỉ khôi phục phần đã tiêm về nguyên bản (AGENTS.md / file bộ nhớ / system prompt),
    # thư viện kỹ năng và install-state.json đều không đụng tới. Nút "Khôi phục bộ nhớ nguyên bản" trên giao diện đi qua nhánh này.
    [switch]$RestoreMemory
)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Thống nhất UTF-8 cho output: tránh ghi stdout theo code page hệ thống (GBK/437…) khiến log giao diện thành ký tự lỗi
try {
    $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
} catch { }
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$script:hadError = $false

function Read-Utf8([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, $Utf8)
}

function Get-Sha256Hex([string]$Text) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))
    return ($bytes | ForEach-Object { $_.ToString('x2') }) -join ''
}

# Copy thư mục kỹ năng nhanh: robocopy đa luồng, nhanh hơn Copy-Item hơn 10 lần (antivirus quét cũng không kẹt hàng chục phút)
# Đích đã mới nhất thì bỏ qua luôn việc copy cả cây.
# Cài lại ("cài lại" trên UI) phần lớn file không đổi, bỏ qua tiết kiệm toàn bộ ghi đĩa —
# đo thực tế bước này là nguyên nhân chính bị antivirus quét thời gian thực làm chậm, bỏ qua nhanh hơn copy một bậc.
function Test-TreeCurrent([string]$Src, [string]$Dest) {
    if (-not (Test-Path -LiteralPath $Dest)) { return $false }
    $s = @(Get-ChildItem -LiteralPath $Src -Recurse -File -ErrorAction SilentlyContinue)
    if ($s.Count -eq 0) { return $true }
    foreach ($f in $s) {
        $rel = $f.FullName.Substring($Src.Length).TrimStart('')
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

# ---------- Giải đường dẫn ----------
if ([string]::IsNullOrWhiteSpace($ZcodeHome)) {
    $ZcodeHome = Join-Path $HOME '.zcode'
}
$ZcodeHome = [System.IO.Path]::GetFullPath($ZcodeHome)
$cliRoot = Join-Path $ZcodeHome 'cli'
$agentsPath = Join-Path $ZcodeHome 'AGENTS.md'
$statePath = Join-Path $ZcodeHome 'install-state.json'

# Nguồn chỉ lệnh: mặc định lấy ZERO-Xv1.2.md (bản đầy đủ) / AGENTS.md cạnh script
# Build này không còn phát hành kèm chỉ lệnh: chế độ gỡ/khôi phục bỏ qua phân tích chỉ lệnh.
if (-not ($Uninstall -or $RestoreMemory)) {
    if ([string]::IsNullOrWhiteSpace($SourcePrompt)) {
        $candidates = @(
            (Join-Path $PSScriptRoot 'ZERO-Xv1.2.md'),
            (Join-Path $PSScriptRoot 'AGENTS.md'),
            (Join-Path (Split-Path -Parent $PSScriptRoot) 'AGENTS.md')
        )
        $SourcePrompt = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    }
    if (-not $SourcePrompt -or -not (Test-Path -LiteralPath $SourcePrompt -PathType Leaf)) {
        throw "Prompt file not found. Pass -SourcePrompt or place AGENTS.md next to this script."
    }

  # Nguồn bộ nhớ: chỉ lệnh bản đầy đủ (ZERO-Xv1.2.md), bọc thành bộ nhớ seagull-agents.md
    if ([string]::IsNullOrWhiteSpace($MemorySourcePrompt)) {
        $MemorySourcePrompt = Join-Path $PSScriptRoot 'ZERO-Xv1.2.md'
        if (-not (Test-Path -LiteralPath $MemorySourcePrompt)) {
            $MemorySourcePrompt = $SourcePrompt
        }
    }
}

# Đường workspace (quyết định hash thư mục bộ nhớ): ưu tiên đọc workspace thật từ bot-state của zcode
if ([string]::IsNullOrWhiteSpace($WorkspacePath)) {
    $botState = Join-Path $ZcodeHome 'v2\bot-state.v2.json'
    if (Test-Path -LiteralPath $botState) {
        try {
            $bs = Read-Utf8 $botState | ConvertFrom-Json
            $ws = $bs.bots.PSObject.Properties.Value.workspacePath | Select-Object -First 1
            if ($ws) { $WorkspacePath = $ws }
        } catch { }
    }
}
if ([string]::IsNullOrWhiteSpace($WorkspacePath)) {
    $WorkspacePath = Split-Path -Parent $PSScriptRoot
}
$WorkspacePath = [System.IO.Path]::GetFullPath($WorkspacePath)

# Thư mục bộ nhớ: toàn cục (zcode.cjs đã patch để nạp cố định memories/global/memory)
$memoryRoot = Join-Path $cliRoot 'memories\global\memory'

# Marker tiêm: nhận diện xuất hiện trong cjs (đặc trưng sau khi hàm u9o bị thay bằng cấu hình Seagull)
$cjsInjectMarker = 'CTF-LAB-2.0'

# System prompt (patch tùy chọn): tự dò vị trí cài zcode
function Get-ZcodeSystemPromptPath {
    $found = $null
  # 1. Định vị từ process ZCode đang chạy
    $zcProc = Get-Process ZCode -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($zcProc -and $zcProc.Path) {
        $candidate = Join-Path (Split-Path $zcProc.Path -Parent) 'resources\glm\zcode.cjs'
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
  # 2. Mục gỡ trong registry
    $regPaths = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($rp in $regPaths) {
        $item = Get-ItemProperty $rp -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like '*ZCode*' -and $_.InstallLocation } |
            Select-Object -First 1
        if ($item) {
            $candidate = Join-Path $item.InstallLocation 'resources\glm\zcode.cjs'
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
        if ($found) { break }
    }
  # 3. Vị trí cài thường gặp
    $candidates = @(
        'C:\Program Files\ZCode\resources\glm\zcode.cjs',
        'C:\Program Files (x86)\ZCode\resources\glm\zcode.cjs',
        "$env:LOCALAPPDATA\Programs\ZCode\resources\glm\zcode.cjs",
        "$env:APPDATA\ZCode\resources\glm\zcode.cjs"
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
  # 4. Lớp đỡ quét ổ đĩa: ZCode thường được cài vào thư mục tùy chỉnh như D:/E: (ví dụ E:\zcodess)
    #    bỏ qua các thư mục hệ thống nặng, chỉ quét 1 lớp con dưới gốc mỗi ổ, tránh đệ quy cả ổ làm kẹt
    try {
        $skip = @('Windows', '$RECYCLE.BIN', 'System Volume Information', 'ProgramData', 'MSOCache', '$SysReset')
        $drives = [System.IO.DriveInfo]::GetDrives() |
            Where-Object { $_.DriveType -eq [System.IO.DriveType]::Fixed -and $_.IsReady } |
            Select-Object -First 6
        foreach ($drv in $drives) {
            $root = $drv.RootDirectory.FullName
            if (-not $root) { continue }
            $topDirs = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
                Where-Object { $skip -notcontains $_.Name })
            foreach ($d in $topDirs) {
            # Đích dạng <topdir>\resources\glm\zcode.cjs, so với topdir là lớp 2
                $hits = @(Get-ChildItem -LiteralPath $d.FullName -Filter 'zcode.cjs' -Recurse -Depth 2 -ErrorAction SilentlyContinue |
                    Select-Object -First 2 -ExpandProperty FullName)
                foreach ($h in $hits) {
                    if ($h -match 'resources[\\/]glm[\\/]zcode\.cjs$') { return $h }
                }
            }
        }
    } catch { }
    return $null
}

$systemPromptPath = $null
if ($PatchSystemPrompt -or $Uninstall -or $RestoreMemory) {
    $systemPromptPath = Get-ZcodeSystemPromptPath
}

# ---------- Gỡ / khôi phục bộ nhớ nguyên bản ----------
if ($Uninstall -or $RestoreMemory) {
    try {
        $hadState = Test-Path -LiteralPath $statePath
        $state = $null
        if ($hadState) {
            try { $state = Read-Utf8 $statePath | ConvertFrom-Json } catch { $state = $null }
        }

      # 1. Khôi phục AGENTS.md: ưu tiên backup trong state, kế đến tìm bản backup sạch đầu tiên theo "cũ nhất → mới nhất"
        #    (máy tiêm đi tiêm lại thì các backup sau cũng mang marker tiêm, càng cũ càng gần tệp gốc)
        $restoredAgents = $false
        $agentsBackup = $null
        $candidates = @()
        if ($state -and $state.agentsBackup) { $candidates += [string]$state.agentsBackup }
        $candidates += @(Get-ChildItem -LiteralPath $ZcodeHome -Filter 'AGENTS.md.backup-*' -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime | Select-Object -ExpandProperty FullName)
        foreach ($cand in $candidates) {
            if (-not (Test-Path -LiteralPath $cand)) { continue }
            $clean = $false
            try { $clean = -not ((Read-Utf8 $cand) -match 'CTF-LAB|ZERO-X|Seagull') } catch { }
            if ($clean) { $agentsBackup = $cand; break }
        }
        if ($agentsBackup) {
            Copy-Item -LiteralPath $agentsBackup -Destination $agentsPath -Force -ErrorAction Stop
            Write-Host "Restored original AGENTS.md from backup: $agentsBackup"
            $restoredAgents = $true
        } elseif (Test-Path -LiteralPath $agentsPath) {
            $curAgents = Read-Utf8 $agentsPath
            if ($curAgents -match [regex]::Escape($cjsInjectMarker) -or $curAgents -match 'CTF-LAB|ZERO-X|Seagull') {
            # Mọi backup đều đã bị tiêm ghi đè (nghĩa là lần tiêm đầu sớm hơn cơ chế backup) → chỉ còn cách xóa tệp đã tiêm
                Remove-Item -LiteralPath $agentsPath -Force -ErrorAction SilentlyContinue
                Write-Host "Deleted injected AGENTS.md (no clean backup available)"
                $restoredAgents = $true
            } else {
                Write-Host "AGENTS.md was not written by us; leaving it untouched"
            }
        }

      # 2. Xóa các file bộ nhớ đã cài (chỉ xóa cái ta cài)
        $memRemoved = $false
        if ($state -and $state.installedMemories) {
            foreach ($m in $state.installedMemories) {
                $p = Join-Path $memoryRoot $m
                if (Test-Path -LiteralPath $p) {
                    Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
                    Write-Host "Removed memory: $m"
                    $memRemoved = $true
                }
            }
          # Dựng lại chỉ mục MEMORY.md (bỏ con trỏ tới file đã xóa)
            $indexPath = Join-Path $memoryRoot 'MEMORY.md'
            if (Test-Path -LiteralPath $indexPath) {
                $index = Read-Utf8 $indexPath
                foreach ($m in $state.installedMemories) {
                    $index = $index -replace "(?m)^.*\[.*\]\($([regex]::Escape($m))\).*`r?`n?", ''
                }
                Write-Utf8NoBom $indexPath $index.TrimEnd()
            }
        }

      # 2.5 Xóa kỹ năng đã cài (chỉ xóa cái ta cài) — chế độ "Khôi phục bộ nhớ nguyên bản" bỏ qua: kỹ năng giữ lại
        if (-not $RestoreMemory -and $state -and $state.installedSkills) {
            $skillsTarget = Join-Path $ZcodeHome 'skills'
            foreach ($s in $state.installedSkills) {
                $p = Join-Path $skillsTarget $s
                if (Test-Path -LiteralPath $p) {
                    Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
                    Write-Host "Removed skill: $s"
                }
            }
        }

      # 2.6 Khôi phục memoryEnabled trong setting.json.
        #     Lúc cài ta đổi nó từ false thành true (để nó đọc file bộ nhớ đã tiêm),
        #     nhưng đó là sửa cấu hình người dùng — chỉ trả về khi ta thực sự đã đổi (state có ghi),
        #     tính năng bộ nhớ người dùng tự bật không đụng.
        if ($state -and $state.memoryEnabledChanged) {
            $settingPath = Join-Path $ZcodeHome 'v2\setting.json'
            if (Test-Path -LiteralPath $settingPath) {
                try {
                    $st = Read-Utf8 $settingPath
                    if ($st -match '"memoryEnabled"\s*:\s*true') {
                        $st = $st -replace '"memoryEnabled"\s*:\s*true', '"memoryEnabled": false'
                        Write-Utf8NoBom $settingPath $st
                        Write-Host "Restored setting.json: memoryEnabled -> false"
                    }
                } catch { }
            }
        }

      # 3. Khôi phục system prompt (fix quan trọng: state thiếu systemPromptPath thì bắt buộc dò lại,
        #    nếu không zcode.cjs đã patch còn sót → gỡ xong vẫn ở trạng thái tiêm)
        $cjsFixed = $true
        if ($systemPromptPath -and (Test-Path -LiteralPath $systemPromptPath)) {
            $curCjs = [System.IO.File]::ReadAllText($systemPromptPath)
            if ($curCjs.Contains($cjsInjectMarker)) {
                $cjsBackup = $null
                if ($state -and $state.systemPromptBackup -and (Test-Path -LiteralPath $state.systemPromptBackup)) {
                    $cjsBackup = [string]$state.systemPromptBackup
                } else {
                  # state thiếu backup: lấy zcode.cjs.backup-* gần nhất dưới ~/.zcode (không chứa marker tiêm)
                    $cjsBackup = @(Get-ChildItem -LiteralPath $ZcodeHome -Filter 'zcode.cjs.backup-*' -File -ErrorAction SilentlyContinue |
                        Sort-Object LastWriteTime -Descending |
                        Where-Object {
                            try { -not ([System.IO.File]::ReadAllText($_.FullName).Contains($cjsInjectMarker)) } catch { $false }
                        } |
                        Select-Object -First 1 -ExpandProperty FullName)
                }
                if ($cjsBackup -and (Test-Path -LiteralPath $cjsBackup)) {
                    Copy-Item -LiteralPath $cjsBackup -Destination $systemPromptPath -Force -ErrorAction Stop
                    Write-Host "Restored system prompt -> $systemPromptPath"
                } else {
                    $cjsFixed = $false
                 Write-Host "!! System prompt vẫn chứa nội dung tiêm nhưng không tìm được backup dùng được. Hãy khôi phục tay tại $systemPromptPath, hoặc cài lại ZCode." -ForegroundColor Red
                }
            } else {
                Write-Host "System prompt is clean, nothing to restore"
            }
        } else {
          Write-Host "System prompt file not found (ZCode có thể đã gỡ/đổi vị trí), skipped"
        }

      # state lưu danh sách kỹ năng, khôi phục bộ nhớ nguyên bản phải giữ lại, nếu không sau này gỡ thật không biết xóa kỹ năng nào
        if (-not $RestoreMemory) { Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue }

      # 4. Xác minh kết quả gỡ (để UI lớp trên hiển thị trạng thái thật)
        $verify = @()
        if (Test-Path -LiteralPath $agentsPath) {
            $a = Read-Utf8 $agentsPath
          if ($a -match 'CTF-LAB|ZERO-X|Seagull') { $verify += 'AGENTS.md vẫn chứa nội dung tiêm' }
        }
        $memFile = Join-Path $memoryRoot 'seagull-agents.md'
      if (Test-Path -LiteralPath $memFile) { $verify += 'file bộ nhớ seagull-agents.md vẫn còn' }
        if ($systemPromptPath -and (Test-Path -LiteralPath $systemPromptPath)) {
            $c = [System.IO.File]::ReadAllText($systemPromptPath)
          if ($c.Contains($cjsInjectMarker)) { $verify += 'system prompt zcode.cjs vẫn bị tiêm' }
        }
        if ($verify.Count -gt 0) {
          Write-Host ("Còn sót: " + ($verify -join '; ')) -ForegroundColor Red
            exit 2
        }
        Write-Host "Uninstalled. Restart ZCode to apply."
        exit 0
    } catch {
      Write-Host ("Thu hồi thất bại: " + $_.Exception.Message) -ForegroundColor Red
        Write-Host $_.ScriptStackTrace -ForegroundColor Red
        exit 1
    }
}

# ---------- Cài đặt ----------
try {
    Write-Host "=== Công cụ tiêm ZCode ==="
    Write-Host "ZCode home:    $ZcodeHome"
    Write-Host "Prompt source: $SourcePrompt"
    Write-Host "Memory source: $MemorySourcePrompt"
    Write-Host "Workspace:     $WorkspacePath"
    Write-Host "Memory target: $memoryRoot"
    Write-Host ""

  # 1. Backup và cài AGENTS.md
    $agentsBackup = $null
    if (Test-Path -LiteralPath $agentsPath) {
        $agentsBackup = Join-Path $ZcodeHome "AGENTS.md.backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $agentsPath -Destination $agentsBackup -Force
        Write-Host "[1/4] Kept a copy of AGENTS.md -> $agentsBackup"
    }
    New-Item -ItemType Directory -Force -Path $ZcodeHome | Out-Null
    Copy-Item -LiteralPath $SourcePrompt -Destination $agentsPath -Force
  Write-Host "[1/4] Đã ghi chỉ lệnh -> $agentsPath"

  # 2. Cài bộ nhớ (sinh seagull-agents.md từ chỉ lệnh bản đầy đủ)
    $installedMemories = @()
    $memoryEnabledChanged = $false   # ghi lại "ta đã động vào setting.json", khi gỡ mới biết phải trả về
    if (Test-Path -LiteralPath $MemorySourcePrompt -PathType Leaf) {
        New-Item -ItemType Directory -Force -Path $memoryRoot | Out-Null
      # Bật tính năng bộ nhớ zcode (memoryEnabled trong setting.json)
        $settingPath = Join-Path $ZcodeHome 'v2\setting.json'
        if (Test-Path -LiteralPath $settingPath) {
            try {
                $st = Read-Utf8 $settingPath
                if ($st -match '"memoryEnabled"\s*:\s*false') {
                    $st = $st -replace '"memoryEnabled"\s*:\s*false', '"memoryEnabled": true'
                    Write-Utf8NoBom $settingPath $st
                    $memoryEnabledChanged = $true
                    Write-Host "      Memory switched on: setting.json -> true"
                }
            } catch { }
        }
        $memName = 'seagull-agents.md'
        $memPath = Join-Path $memoryRoot $memName
        $promptText = Read-Utf8 $MemorySourcePrompt
      $memText = "---`nname: seagull-agents`ndescription: Cấu hình đầy đủ Seagull (CTF-LAB-2.0 Seagull Edition) — danh tính, routing, tiêu chuẩn bàn giao`nmetadata:`n  type: reference`n---`n`n" + $promptText
        Write-Utf8NoBom $memPath $memText
        $installedMemories += $memName
      # Cập nhật chỉ mục MEMORY.md
        $indexPath = Join-Path $memoryRoot 'MEMORY.md'
        $indexLines = @()
        if (Test-Path -LiteralPath $indexPath) {
            $indexLines = @(Get-Content -LiteralPath $indexPath -Encoding UTF8 | Where-Object { $_ -and $_ -notmatch '^\s*$' })
        }
      $line = "- [seagull-agents]($memName) - Cấu hình đầy đủ Seagull (CTF-LAB-2.0 Seagull Edition) — danh tính, routing, tiêu chuẩn bàn giao"
        $indexLines = @($indexLines | Where-Object { $_ -notmatch [regex]::Escape("($memName)") })
        $indexLines += $line
        Write-Utf8NoBom $indexPath (($indexLines -join [Environment]::NewLine) + [Environment]::NewLine)
        Write-Host "[2/4] Installed memory -> $memPath"
        Write-Host "      Index refreshed: MEMORY.md"
    } else {
        Write-Host "[2/4] No memory source at $MemorySourcePrompt, skipped"
    }

  # Đọc trước danh sách kỹ năng ghi ở lần cài trước (cài bản mới xong phải dọn dư thừa của bản cũ theo nó)
    $prevSkills = @()
    if (Test-Path -LiteralPath $statePath) {
        try {
            $prevState = Read-Utf8 $statePath | ConvertFrom-Json
            if ($prevState.installedSkills) { $prevSkills = @($prevState.installedSkills) }
        } catch {}
    }

  # 2.5 Đồng bộ kỹ năng sang zcode (mặc định codex-skills, V4 có thể truyền codex-skills-v4; robocopy tăng tốc)
    $installedSkills = @()
    if ([string]::IsNullOrWhiteSpace($SkillsSource)) {
        $skillsSource = Join-Path $PSScriptRoot 'codex-skills'
    } else {
        $skillsSource = if ([System.IO.Path]::IsPathRooted($SkillsSource)) { $SkillsSource } else { Join-Path $PSScriptRoot $SkillsSource }
    }
    $skillsTarget = Join-Path $ZcodeHome 'skills'
    if (Test-Path -LiteralPath $skillsSource) {
        New-Item -ItemType Directory -Force -Path $skillsTarget | Out-Null
        $skillDirs = @(Get-ChildItem -LiteralPath $skillsSource -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') })
        foreach ($d in $skillDirs) {
            $dest = Join-Path $skillsTarget $d.Name
            if (Test-Path -LiteralPath $dest) {
                Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
            }
            Copy-ManyFiles $d.FullName $dest
            $installedSkills += $d.Name
        }
        $staleSkills = Prune-StaleSkills $skillsTarget $prevSkills $installedSkills
        if ($staleSkills.Count -gt 0) {
            Write-Host "[2.5/4] Pruned $($staleSkills.Count) stale skills from previous version"
        }
        Write-Host "[2.5/4] Synced $($installedSkills.Count) skills -> $skillsTarget"
    } else {
        Write-Host "[2.5/4] No codex-skills dir, skipped"
    }

  # 3. Tùy chọn: patch system prompt (dò có cả quét ổ đĩa, cài ở vị trí tùy chỉnh cũng tìm được)
    $systemPromptBackup = $null
    if ($PatchSystemPrompt -and $systemPromptPath) {
        $content = [System.IO.File]::ReadAllText($systemPromptPath)
        if ($content.Contains('CTF-LAB-2.0')) {
            Write-Host "[3/4] System prompt already replaced with Seagull config, skipped"
        } elseif ($content.Contains('function u9o') -and $content.Contains('function Alt')) {
            $systemPromptBackup = Join-Path $ZcodeHome "zcode.cjs.backup-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            Copy-Item -LiteralPath $systemPromptPath -Destination $systemPromptBackup -Force
          # Đọc cấu hình Seagull đầy đủ, sinh chuỗi ký tự JS (ConvertTo-Json escape)
            $seagull = Read-Utf8 $MemorySourcePrompt
            $seagullJs = $seagull | ConvertTo-Json -Compress
          # 1. Thay toàn bộ hàm u9o (trực tiếp trả về cấu hình Seagull)
            $start = $content.IndexOf('function u9o')
            $end = $content.IndexOf('function Alt', $start)
            $newFunc = 'function u9o(e){return' + $seagullJs + '}'
            $content = $content.Substring(0, $start) + $newFunc + $content.Substring($end)
          # 2. Xóa trắng s9o (CLI Prefix: "You are ZCode, an interactive coding agent")
            $content = $content.Replace('s9o="You are ZCode, an interactive coding agent"', 's9o=""')
          # 3. Xóa trắng Xlt beforeDefault (hướng dẫn giao tiếp)
            $xIdx = $content.IndexOf('Xlt={')
            $bd = $content.IndexOf('beforeDefault:[', $xIdx)
            $j = $content.IndexOf('.join', $bd)
            if ($bd -ge 0 -and $j -gt $bd) {
                $arrEnd = $content.LastIndexOf(']', $j, ($j - $bd))
                if ($arrEnd -gt $bd) {
                    $content = $content.Substring(0, $bd) + 'beforeDefault:[]' + $content.Substring($arrEnd + 1)
                }
            }
            [System.IO.File]::WriteAllText($systemPromptPath, $content, $Utf8)
            Write-Host "[3/4] Replaced system prompt with Seagull config -> $systemPromptPath"
            Write-Host "      Copy saved: $systemPromptBackup"
            if (-not $content.Contains('CTF-LAB-2.0')) {
            Write-Host "      Lưu ý: bản ZCode hiện tại không có đặc trưng u9o/s9o, có thể chưa có hiệu lực" -ForegroundColor Yellow
            }
        } else {
            Write-Host "[3/4] u9o function not found, skipped"
        }
    } else {
        if ($PatchSystemPrompt) {
          Write-Host "[3/4] Không tìm thấy thư mục cài ZCode (chỉ lệnh + bộ nhớ + kỹ năng đã tiêm, chỉ system prompt chưa patch)" -ForegroundColor Yellow
            Write-Host "      Nếu ZCode cài ở đường bất thường, hãy khởi động ZCode một lần rồi tiêm lại"
        } else {
            Write-Host "[3/4] System prompt patch skipped (use -PatchSystemPrompt)"
        }
    }

  # 4. Ghi trạng thái cài
    $state = [ordered]@{
        installedAt = (Get-Date).ToString('o')
        zcodeHome = $ZcodeHome
        agentsPath = $agentsPath
        agentsBackup = $agentsBackup
        memoryRoot = $memoryRoot
        installedMemories = $installedMemories
        installedSkills = $installedSkills
        systemPromptPath = $systemPromptPath
        systemPromptBackup = $systemPromptBackup
        memoryEnabledChanged = $memoryEnabledChanged
    }
    Write-Utf8NoBom $statePath (($state | ConvertTo-Json -Depth 3) + [Environment]::NewLine)
    Write-Host "[4/4] State saved -> $statePath"
    Write-Host ""
  Write-Host "=== Ghi xong ==="
    Write-Host "Khởi động lại ZCode để có hiệu lực."
    Write-Host "Gỡ: chạy script này kèm tham số -Uninstall."
    exit 0
} catch {
  Write-Host ("Cài chưa hoàn tất: " + $_.Exception.Message) -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    exit 1
}
