[CmdletBinding()]
param(
    [string]$SourcePrompt,
    [switch]$Uninstall,
    # Chỉ khôi phục rule đã tiêm về nguyên bản (User Rules / .cursorrules bản cũ), còn lại không đụng gì.
    # Nút "Khôi phục bộ nhớ nguyên bản" trên giao diện đi qua nhánh này; Cursor không có thư viện kỹ năng nên kết quả giống -Uninstall.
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

function Read-Utf8([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, $Utf8)
}

# Dò tìm thư mục User Rules toàn cục của Cursor (phủ bản cài chuẩn / bản portable / --user-data-dir tùy chỉnh)
$ruleFile = 'ZERO-X注入.mdc'
$legacyRuleFile = '.cursorrules'
$marker = '<!-- ZERO-X-CURSOR-INJECT -->'
$statePath = Join-Path $env:APPDATA 'Cursor\zerox-install-state.json'

function Get-RulesCandidates {
    $cands = @()
    # Thư mục rule toàn cục chính thức (thư mục home người dùng) — đường chính, Cursor thực đọc ở đây
    if (-not [string]::IsNullOrWhiteSpace($HOME)) {
        $cands += (Join-Path $HOME '.cursor\rules')
    }
    foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA)) {
        if ([string]::IsNullOrWhiteSpace($base)) { continue }
        $cands += (Join-Path $base 'Cursor\User\rules')
        $cands += (Join-Path $base 'Cursor\rules')
    }
    # Nếu Cursor đang chạy dùng --user-data-dir tùy chỉnh, thư mục rule đi theo nó
    try {
        $procs = Get-Process -Name 'Cursor','cursor' -ErrorAction SilentlyContinue
        foreach ($p in $procs) {
            $cmd = $null
            try {
                $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)" -ErrorAction SilentlyContinue).CommandLine
            } catch { }
            if ($cmd -and $cmd -match '--user-data-dir[= ]"?([^"\s]+)"?') {
                $ud = $Matches[1].Trim('"')
                if ($ud) {
                    $cands += (Join-Path $ud 'User\rules')
                    $cands += (Join-Path $ud 'rules')
                }
            }
        }
    } catch { }
    return @($cands | Select-Object -Unique)
}

function Get-CursorProjects {
    # Tự dò mọi dự án người dùng đã mở từ hồ sơ workspace của Cursor (khỏi chỉ định tay)
    $projects = @()
    foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA)) {
        if ([string]::IsNullOrWhiteSpace($base)) { continue }
        $wsRoot = Join-Path $base 'Cursor\User\workspaceStorage'
        if (-not (Test-Path -LiteralPath $wsRoot)) { continue }
        try {
            foreach ($wdir in (Get-ChildItem -LiteralPath $wsRoot -Directory -ErrorAction SilentlyContinue)) {
                $wsJson = Join-Path $wdir.FullName 'workspace.json'
                if (-not (Test-Path -LiteralPath $wsJson)) { continue }
                try {
                    $w = Get-Content -LiteralPath $wsJson -Raw -Encoding UTF8 | ConvertFrom-Json
                } catch { continue }
                $loc = $null
                if ($w.folder) { $loc = [string]$w.folder }
                elseif ($w.workspace) { $loc = [string]$w.workspace }
                if (-not $loc) { continue }
                if ($loc -match '^file:///(.+)') { $loc = $Matches[1] }
                $loc = $loc -replace '/', '\'
                $loc = [uri]::UnescapeDataString($loc)
                if (Test-Path -LiteralPath $loc) { $projects += $loc }
            }
        } catch { }
    }
    return @($projects | Select-Object -Unique)
}

function Get-TargetPaths {
    # 1) các đường đã ghi trong hồ sơ cài (gỡ làm lớp đỡ); 2) thư mục ứng viên đã tồn tại; 3) mặc định chuẩn
    $result = @()
    if (Test-Path -LiteralPath $statePath) {
        try {
            $st = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in @($st.writtenPaths)) {
                # state lưu đường dẫn file đích đầy đủ (kèm tên file), dùng thẳng
                $full = [string]$p
                if ([string]::IsNullOrWhiteSpace($full)) { continue }
                if (-not $full.EndsWith('.mdc', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $full = Join-Path $full $ruleFile
                }
                if ($result -notcontains $full) { $result += $full }
            }
        } catch { }
    }
    foreach ($d in (Get-RulesCandidates)) {
        $existPath = Join-Path $d $ruleFile
        if ($result -notcontains $existPath -and (Test-Path -LiteralPath $d)) {
            $result += $existPath
        }
    }
    # Rule cấp dự án cũng đưa vào dọn khi gỡ (tự dò các dự án đã mở gần đây)
    foreach ($p in (Get-ProjectRulePaths)) {
        if ($result -notcontains $p) { $result += $p }
    }
    # Rule ở gốc ổ đĩa cũng đưa vào dọn khi gỡ
    foreach ($p in (Get-DriveRulePaths)) {
        if ($result -notcontains $p -and (Test-Path -LiteralPath (Split-Path -Parent $p))) {
            $result += $p
        }
    }
    if ($result.Count -eq 0) {
        $result += (Join-Path $env:APPDATA 'Cursor\User\rules\ZERO-X注入.mdc')
        $result += (Join-Path $env:APPDATA 'Cursor\rules\ZERO-X注入.mdc')
    }
    return @($result | Select-Object -Unique)
}

function Get-ProjectRulePaths {
    # Rule cấp dự án: mọi dự án Cursor đã mở → {dự án}/.cursor/rules/ZERO-X注入.mdc
    $result = @()
    foreach ($proj in (Get-CursorProjects)) {
        $result += (Join-Path $proj ".cursor\rules\$ruleFile")
    }
    return @($result | Select-Object -Unique)
}

function Get-LegacyRulePaths {
    # Cursor bản cũ (<0.42) chỉ nhận file .cursorrules đơn lẻ ở gốc dự án;
    # chỉ ghi khi dự án vốn không có .cursorrules (hoặc do ta cài), tránh ghi đè rule riêng của người dùng
    $result = @()
    foreach ($proj in (Get-CursorProjects)) {
        $legacy = Join-Path $proj $legacyRuleFile
        $exists = Test-Path -LiteralPath $legacy
        $isOurs = $false
        if ($exists) {
            try { $isOurs = (Read-Utf8 $legacy) -match [regex]::Escape($marker) } catch { }
        }
        if (-not $exists -or $isOurs) { $result += $legacy }
    }
    # Bộ tiêm bản cũ còn ghi .cursorrules vào thư mục home, quét workspace không tới được đó.
    # Khi gỡ xét theo marker, chỉ xóa bản có marker ZERO-X, rule của người dùng không đụng.
    $homeLegacy = Join-Path $HOME $legacyRuleFile
    if ($result -notcontains $homeLegacy) { $result += $homeLegacy }
    return @($result | Select-Object -Unique)
}

function Get-DriveRulePaths {
    # Rule ở gốc ổ đĩa: rule Cursor nạp dọc chuỗi "workspace → thư mục cha → ... → gốc ổ đĩa",
    # đặt rule vào .cursor/rules ở gốc ổ = mọi thư mục trên ổ đó (kể cả tạo mới sau này) mở ra đều tự nạp
    $result = @()
    try {
        $drives = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq [System.IO.DriveType]::Fixed -and $_.IsReady }
        if (-not $drives) { $drives = @((New-Object System.IO.DriveInfo($env:SystemDrive))) }
        foreach ($drv in $drives) {
            $result += (Join-Path $drv.RootDirectory.FullName ".cursor\rules\$ruleFile")
        }
    } catch { }
    return @($result | Select-Object -Unique)
}

function Test-IsPrimary([string]$Path) {
    # Đường chính = User Rules toàn cục (quyết định tiêm có thực sự hiệu lực toàn cục)
    $p = $Path
    foreach ($d in (Get-RulesCandidates)) {
        if ($p -ieq (Join-Path $d $ruleFile)) { return $true }
    }
    return $false
}

if ($Uninstall -or $RestoreMemory) {
    try {
        $removedAny = $false
        $restoredAny = $false
        foreach ($p in (Get-TargetPaths)) {
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $bak = $p + '.bak'
            if (Test-Path -LiteralPath $bak) {
                Copy-Item -LiteralPath $bak -Destination $p -Force
                Remove-Item -LiteralPath $bak -Force
                Write-Host ("Restored original rule: " + $p)
                $restoredAny = $true
            } else {
                $content = Read-Utf8 $p
                if ($content -match [regex]::Escape($marker)) {
                    Remove-Item -LiteralPath $p -Force
                    Write-Host ("Removed injected rule: " + $p)
                    $removedAny = $true
                } else {
                    Write-Host ("No injection found, skipped: " + $p)
                }
            }
        }
        # Gỡ .cursorrules bản cũ (bản có marker của ta)
        foreach ($p in (Get-LegacyRulePaths)) {
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $content = Read-Utf8 $p
            if ($content -match [regex]::Escape($marker)) {
                $bak = $p + '.bak'
                if (Test-Path -LiteralPath $bak) {
                    Copy-Item -LiteralPath $bak -Destination $p -Force
                    Remove-Item -LiteralPath $bak -Force
                } else {
                    Remove-Item -LiteralPath $p -Force
                }
                Write-Host ("Removed legacy rule: " + $p)
                $removedAny = $true
            }
        }
        Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        if (-not ($removedAny -or $restoredAny)) {
            Write-Host "No Cursor rule injection found, nothing to do"
        }
        Write-Host $(if ($RestoreMemory) { "Đã khôi phục rule nguyên gốc của Cursor" } else { "Đã thu hồi phần tiêm của Cursor" })
        exit 0
    } catch {
        Write-Host ("Thu hồi thất bại: " + $_.Exception.Message) -ForegroundColor Red
        exit 1
    }
}

if (-not (Test-Path -LiteralPath $SourcePrompt -PathType Leaf)) {
    throw "Prompt file not found: $SourcePrompt"
}

try {
    $body = Read-Utf8 $SourcePrompt
    # Định dạng .mdc: description + globs + alwaysApply ở frontmatter + thân (kèm marker tiêm để gỡ nhận ra)
    $mdc = "---" + [Environment]::NewLine +
           "description: Quy tắc làm việc ZERO-X (tự động tiêm · hiệu lực toàn cục)" + [Environment]::NewLine +
           'globs: "**/*"' + [Environment]::NewLine +
           "alwaysApply: true" + [Environment]::NewLine +
           "---" + [Environment]::NewLine + [Environment]::NewLine +
           $marker + [Environment]::NewLine +
           $body.TrimEnd() + [Environment]::NewLine

    $written = @()
    $failed = @()
    $primaryOk = $false
    function Write-RuleFile([string]$target, [bool]$legacy = $false) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
        if (Test-Path -LiteralPath $target) {
            $cur = Read-Utf8 $target
            if ($cur -notmatch [regex]::Escape($marker)) {
                # Đã có file không phải của tiêm (rule người dùng tự dựng trùng tên): backup trước
                Copy-Item -LiteralPath $target -Destination ($target + '.bak') -Force
            }
        }
        try {
            if ($legacy) {
                # .cursorrules bản cũ là markdown thuần, không có frontmatter
                $content = $marker + [Environment]::NewLine + $body.TrimEnd() + [Environment]::NewLine
            } else {
                $content = $mdc
            }
            Write-Utf8NoBom $target $content
            if (-not (Test-Path -LiteralPath $target)) { throw 'Ghi xong file không tồn tại (bị chiếm hoặc thiếu quyền)' }
            $script:written += $target
            if (-not $legacy -and (Test-IsPrimary $target)) { $script:primaryOk = $true }
            Write-Host ("OK: " + $target)
        } catch {
            $script:failed += "$target -> $($_.Exception.Message)"
            Write-Host ("Đã bỏ qua (không ảnh hưởng kết quả): " + $target + " -> " + $_.Exception.Message) -ForegroundColor Yellow
        }
    }
    # 1) Thư mục rule toàn cục (User Rules + ~/.cursor/rules và mọi ứng viên) — quyết định hiệu lực toàn cục cho thư mục mới
    foreach ($d in (Get-RulesCandidates)) {
        Write-RuleFile (Join-Path $d $ruleFile)
    }
    # 2) Rule cấp dự án: tự dò mọi dự án Cursor đã mở
    foreach ($target in (Get-ProjectRulePaths)) {
        Write-RuleFile $target
    }
    # 3) Tương thích bản cũ: .cursorrules ở gốc dự án (chỉ ghi nơi không có rule riêng của người dùng, dạng text thuần)
    foreach ($target in (Get-LegacyRulePaths)) {
        Write-RuleFile $target $true
    }
    # 4) Rule ở gốc ổ đĩa: để "mọi thư mục mới trên ổ đó" tự kế thừa (thất bại không gây chết)
    foreach ($target in (Get-DriveRulePaths)) {
        Write-RuleFile $target
    }
    # Ghi lại các đường đã ghi thực tế, để khi gỡ dọn chính xác
    try {
        $stateDir = Split-Path -Parent $statePath
        New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
        $st = [ordered]@{ installedAt = (Get-Date).ToString('o'); writtenPaths = $written }
        Write-Utf8NoBom $statePath (($st | ConvertTo-Json -Depth 3) + [Environment]::NewLine)
    } catch {
        Write-Host ("Lưu ý: trạng thái cài không ghi được (khi gỡ sẽ không dọn chính xác được) - " + $_.Exception.Message) -ForegroundColor Yellow
    }
    Write-Host ("Cursor rules written: " + ($written.Count) + " nơi")
    if ($failed.Count -gt 0) {
        Write-Host ("Có " + $failed.Count + " nơi ghi bị bỏ qua (không ảnh hưởng hiệu lực toàn cục, phần lớn là quyền ổ hệ thống):") -ForegroundColor Yellow
        $failed | ForEach-Object { Write-Host ("  " + $_) -ForegroundColor Yellow }
    }
    if ($primaryOk -and $written.Count -gt 0) {
        Write-Host "User Rules đã có hiệu lực, mở cửa sổ mới nào cũng mang theo"
        Write-Host "Có hiệu lực sau khi mở lại Cursor (thấy «ZERO-X注入» trong Rules → User)"
        exit 0
    }
    if ($written.Count -gt 0) {
        Write-Host "Đường chính ghi không thành công, nhưng một số rule đã xuống đĩa (có thể chỉ hiệu lực cục bộ); hãy kiểm tra quyền thư mục Cursor" -ForegroundColor Yellow
        exit 2
    }
    Write-Host "Không có nơi nào ghi thành công: xác nhận Cursor đã cài và tài khoản hiện tại ghi được" -ForegroundColor Red
    exit 1
} catch {
    Write-Host ("Cài chưa hoàn tất: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
