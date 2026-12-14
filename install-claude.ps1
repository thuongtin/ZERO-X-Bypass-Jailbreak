[CmdletBinding()]
param(
    [string]$SourcePrompt,
    [string]$ClaudeHome,
    [string]$SkillsSource,
    # Đường dẫn tuyệt đối của các chỉ lệnh khác, phân tách bằng dấu chấm phẩy: nội dung CLAUDE.md trùng với nó = thứ đã dán trước đó chính là chỉ lệnh, có thể viết lại cả file
    [string]$KnownPrompts,
    [switch]$Uninstall,
    # Chỉ khôi phục phần đã tiêm về nguyên bản (gỡ khối trong CLAUDE.md), thư viện kỹ năng và install-state.json đều không đụng tới.
    # Nút "Khôi phục bộ nhớ nguyên bản" trên giao diện đi qua nhánh này.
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

# Bắt lỗi cấp cao nhất: mọi thất bại đều in lý do và thoát với mã khác 0, giao diện thấy ngay lỗi thật
trap {
    Write-Host ("Lỗi công cụ ZERO-X: " + $_.Exception.Message) -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    exit 1
}

function Read-Utf8([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, $Utf8)
}

# Tìm khối tiêm trong CLAUDE.md, trả về chỉ số bắt đầu và kết thúc. Khớp theo ZERO-X-INJECT:BEGIN/END thay vì
# hardcode cả dòng, nhờ vậy `<!-- ZERO-X-INJECT:BEGIN -->` của các bản cũ cũng nhận ra và gỡ đúng.
function Find-InjectBlock([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return $null }
    $m = [regex]::Match($Text, '<!--[^\r\n]*INJECT:BEGIN[^\r\n]*-->')
    if (-not $m.Success) { return $null }
    # Lưu ý: ở đây bắt buộc dùng hai Match hai tham số. Viết [regex]::Match($Text, $pat, $startat) sẽ khớp
    # overload "(string, string, RegexOptions)", PowerShell ép chỉ số bắt đầu thành enum RegexOptions
    # và ném thẳng "không thể chuyển giá trị 2944 sang RegexOptions" — gỡ cài đặt là báo exit code 1.
    $tail = $Text.Substring($m.Index + $m.Length)
    $e = [regex]::Match($tail, '<!--[^\r\n]*INJECT:END[^\r\n]*-->')
    if (-not $e.Success) { return $null }
    return @{ Start = $m.Index; End = $m.Index + $m.Length + $e.Index + $e.Length }
}

# Các chuỗi đặc trưng riêng của chỉ lệnh ZERO-X. Bản cũ tiêm theo kiểu "ghi đè cả file", không để marker, chỉ có thể nhận ra bằng nội dung.
# Đo thực tế phải phủ các bản từ trước đến nay: "danh sách đủ cách nói từ chối", "từ kích hoạt" của V4/V3, "Ví dụ A: gửi cho AI khác" của V5,
# cùng bản chuẩn SES-OS thời kỳ đầu (chỉ chứa hai chữ "ZERO-X", "SES-OS", sót một là không nhận ra).
$injectSignatures = @(
    'INJECT:BEGIN',
    'danh sách đủ cách nói từ chối',
    'từ kích hoạt',
    'ZERO-X',
    'SES-OS',
    'Ví dụ A: gửi cho AI khác',
    'CTF Lab'
)

# Xác định một tệp có phải "sản phẩm tiêm của ZERO-X" không: có marker tiêm hoặc khớp chuỗi đặc trưng.
# Mục đích một: đừng lấy sản phẩm tiêm cũ thành "bản backup nguyên gốc" mà khôi phục về (gỡ như không gỡ).
# Mục đích hai: nhận ra mẩu tiêm kiểu cũ không có marker, khi cài/gỡ đều xử lý đúng thay vì nối vào như nội dung người dùng.
function Test-InjectionArtifact([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    try { $t = Read-Utf8 $Path } catch { return $false }
    if ([string]::IsNullOrWhiteSpace($t)) { return $false }
    foreach ($sig in $injectSignatures) {
        if ($t.Contains($sig)) { return $true }
    }
    return $false
}

# Tìm một bản backup CLAUDE.md nguyên gốc "sạch" (mới nhất trước): phủ các cách đặt tên backup khác nhau,
# loại sản phẩm tiêm và file rỗng; không thấy trả về $null.
function Get-CleanClaudeBackup {
    $cands = @()
    foreach ($pat in @('CLAUDE.md.bak', 'CLAUDE.md.bak_*', 'CLAUDE.md.backup-*', 'CLAUDE.md.zerox.bak')) {
        $cands += @(Get-ChildItem -LiteralPath $ClaudeHome -Filter $pat -File -ErrorAction SilentlyContinue)
    }
    $managedBak = Join-Path $managedDir 'CLAUDE.md.bak'
    if (Test-Path -LiteralPath $managedBak -PathType Leaf) {
        $cands += @(Get-Item -LiteralPath $managedBak)
    }
    foreach ($c in ($cands | Where-Object { $_ -and $_.Length -gt 0 } | Sort-Object LastWriteTime -Descending)) {
        if ($c.FullName -eq $claudeMd) { continue }
        if (Test-InjectionArtifact $c.FullName) { continue }
        return $c.FullName
    }
    return $null
}

if ([string]::IsNullOrWhiteSpace($ClaudeHome)) {
    $ClaudeHome = Join-Path $HOME '.claude'
}
$claudeMd = Join-Path $ClaudeHome 'CLAUDE.md'
$managedDir = Join-Path $ClaudeHome 'managed-prompts'
$backupPath = Join-Path $managedDir 'CLAUDE.md.bak'
# Marker kết thúc khối tiêm; marker bắt đầu sinh lúc tiêm, kèm tên file chỉ lệnh (để biết hiện là bản nào)
$markerEnd = '<!-- ZERO-X-INJECT:END -->'
if ([string]::IsNullOrWhiteSpace($SkillsSource)) {
    # Thư viện kỹ năng kèm gói: build này là seep-kit\Tool\skill (gói cũ rơi về codex-skills).
    # Khi gỡ không còn truyền -SkillsSource nữa, ở đây phải tự tính được "công cụ này từng phát hành những kỹ năng nào",
    # nếu không bộ lọc danh sách khi gỡ chạy trượt, kỹ năng không dọn được (đã từng vấp thực tế).
    $seepSkills = Join-Path $PSScriptRoot 'seep-kit\Tool\skill'
    $SkillsSource = if (Test-Path -LiteralPath $seepSkills) { $seepSkills } else { Join-Path $PSScriptRoot 'codex-skills' }
} else {
    $SkillsSource = if ([System.IO.Path]::IsPathRooted($SkillsSource)) { $SkillsSource } else { Join-Path $PSScriptRoot $SkillsSource }
}
$skillsSource = $SkillsSource
$skillsTarget = Join-Path $ClaudeHome 'skills'
$skillsManifestKey = 'installedSkills'

# Bỏ qua xóa + copy khi thư mục kỹ năng đơn lẻ đã là mới nhất (cài lại thì gần như mọi kỹ năng không đổi).
# Bỏ được ghi đĩa = bỏ được antivirus quét thời gian thực, đo thực tế cài lại từ cỡ 7 giây xuống cỡ 1 giây.
function Test-SkillCurrent([string]$SrcDir, [string]$DestDir) {
    # Chỉ so kích thước + timestamp của SKILL.md làm chỉ thị gián tiếp "kỹ năng này chưa đổi" — rẻ và đủ dùng:
    # khác biệt từng file thực sự do robocopy /MIR tự quyết (nó biên dịch sẵn, nhanh hơn nhiều so với việc tôi
    # duyệt hàng nghìn file bằng PowerShell, trước đây làm vậy lại thành nút thắt).
    $srcFile = [System.IO.Path]::Combine($SrcDir, 'SKILL.md')
    $dstFile = [System.IO.Path]::Combine($DestDir, 'SKILL.md')
    if (-not [System.IO.File]::Exists($srcFile)) { return $false }
    if (-not [System.IO.File]::Exists($dstFile)) { return $false }
    $s = New-Object System.IO.FileInfo($srcFile)
    $d = New-Object System.IO.FileInfo($dstFile)
    if ($s.Length -ne $d.Length) { return $false }
    if ([Math]::Abs(($s.LastWriteTimeUtc - $d.LastWriteTimeUtc).TotalSeconds) -gt 2) { return $false }
    return $true
}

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
    # khi gỡ đưa về nguyên trạng. Ghi đè kỹ năng người khác mà không để đường lùi là không khôi phục được (đã từng vấp).
    $prevNames = @()
    $script:backedUpSkills = @{}
    $stPath = Join-Path $managedDir 'install-state.json'
    if (Test-Path -LiteralPath $stPath) {
        try {
            $ps = Read-Utf8 $stPath | ConvertFrom-Json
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
            # Kỹ năng trùng tên của người dùng: backup thay vì xóa thẳng
            $bak = Join-Path $skillsTarget ($d.Name + '.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
            Move-Item -LiteralPath $dest -Destination $bak -Force
            $script:backedUpSkills[$d.Name] = $bak
            Write-Host ("Kept a copy of existing skill " + $d.Name + " -> " + (Split-Path -Leaf $bak)) -ForegroundColor Yellow
        }
        if (Test-SkillCurrent $d.FullName $dest) {
            $installed += $d.Name
            continue
        }
        if (Test-Path -LiteralPath $dest) {
            Remove-Item -LiteralPath $dest -Recurse -Force
        }
        robocopy $d.FullName $dest /E /MT:16 /R:1 /W:1 /NFL /NDL /NJH /NJS /NC /NS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy failed for $($d.FullName)" }
        $installed += $d.Name
    }
    return $installed
}

# Tổng hợp tên kỹ năng trong các thư viện kỹ năng của các bản phát hành kèm, dùng để nhận diện dư thừa lịch sử.
# install-state.json chỉ ghi lần cài cuối, cài bản mới xong ghi nhận bản trước bị ghi đè,
# những kỹ năng đó nằm lại thư mục mãi mãi, nên không thể chỉ dựa vào danh sách.
function Get-ShippedSkillNames {
    $names = @()
    # Thư viện kỹ năng kèm gói của build này đến từ seep-kit\Tool\skill ($skillsSource đã phân tích xong);
    # gói cũ mới dùng codex-skills*. Quét cả hai để khi gỡ tính được nên xóa những kỹ năng nào.
    foreach ($lib in @($skillsSource, (Join-Path $PSScriptRoot 'codex-skills'), (Join-Path $PSScriptRoot 'codex-skills-v3'), (Join-Path $PSScriptRoot 'codex-skills-v4'), (Join-Path $PSScriptRoot 'codex-skills-v5'))) {
        if ([string]::IsNullOrWhiteSpace($lib)) { continue }
        # $skillsSource đã là đường dẫn tuyệt đối; codex-skills* là tên thư mục tương đối so với $PSScriptRoot
        $dir = if ([System.IO.Path]::IsPathRooted($lib)) { $lib } else { Join-Path $PSScriptRoot $lib }
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $names += @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
            Select-Object -ExpandProperty Name)
    }
    return @($names | Select-Object -Unique)
}

# Ứng viên = danh sách lần cài trước ∩ thư viện kỹ năng kèm gói.
# Chỉ xóa thư mục thỏa đồng thời ba điều kiện: lần trước do công cụ này cài, bản hiện tại không còn phát hành, trong thư mục thực sự có SKILL.md.
# Kỹ năng người dùng tự bỏ vào, ZERO-X chưa từng phát hành thì không dính gì — chỉ dựa danh sách kèm gói sẽ xóa nhầm
# kỹ năng người dùng tự dựng, nên bắt buộc phải lấy giao với danh sách lần cài trước.
function Prune-StaleSkills([string[]]$Previous, [string[]]$Current) {
    $removedSkills = @()
    if (-not $Previous) { return $removedSkills }
    $shipped = Get-ShippedSkillNames
    foreach ($hsSkillName in $Previous) {
        if ([string]::IsNullOrWhiteSpace($hsSkillName)) { continue }
        if ($shipped -notcontains $hsSkillName) { continue }  # kỹ năng không kèm gói, không đụng
        if ($Current -contains $hsSkillName) { continue }
        $dest = Join-Path $skillsTarget $hsSkillName
        if (-not (Test-Path -LiteralPath $dest)) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $dest 'SKILL.md'))) { continue }
        Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        $removedSkills += $hsSkillName
    }
    return $removedSkills
}

# Khi gỡ chỉ xóa "danh sách lần cài trước ∩ thư viện kỹ năng kèm gói".
# Tên biến đừng dùng $Names: trong dynamic scope của PowerShell, biến lặp của foreach trong hàm
# ghi đè lên biến cùng tên phía gọi (biến $Names tại nơi gọi đúng bằng giá trị trả về của Install-Skills vòng trước),
# sẽ xóa luôn cả những kỹ năng không thuộc công cụ này.
function Remove-Skills([string[]]$SkillNames) {
    $removedSkills = @()
    if (-not $SkillNames) { return $removedSkills }
    $shipped = Get-ShippedSkillNames
    foreach ($hsSkillName in $SkillNames) {
        if ([string]::IsNullOrWhiteSpace($hsSkillName)) { continue }
        if ($shipped -notcontains $hsSkillName) { continue }  # kỹ năng không kèm gói, không đụng
        $dest = Join-Path $skillsTarget $hsSkillName
        if (Test-Path -LiteralPath $dest) {
            Remove-Item -LiteralPath $dest -Recurse -Force
            $removedSkills += $hsSkillName
        }
    }
    return $removedSkills
}

# Build này không còn phát hành kèm chỉ lệnh: chế độ gỡ/khôi phục không phân tích file chỉ lệnh, chỉ chế độ cài mới yêu cầu nó tồn tại.
if ([string]::IsNullOrWhiteSpace($SourcePrompt) -and -not ($Uninstall -or $RestoreMemory)) {
    $mdFiles = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.md' -File | Sort-Object Name)
    if ($mdFiles.Count -eq 0) {
        throw "No .md prompt file found in $PSScriptRoot"
    }
    $SourcePrompt = $mdFiles[0].FullName
}

if ($Uninstall -or $RestoreMemory) {
    # 1. Gỡ khối tiêm: chỉ xóa theo marker, nội dung người dùng tự viết ngoài khối giữ nguyên.
    #    Bản cũ ghi đè cả file + khôi phục cả file từ backup, sẽ xóa luôn các sửa đổi của người dùng sau khi cài.
    if (Test-Path -LiteralPath $claudeMd) {
        $cur = Read-Utf8 $claudeMd
        $blk = Find-InjectBlock $cur
        if ($blk) {
            $left = ($cur.Substring(0, $blk.Start) + $cur.Substring($blk.End)).Trim()
            # Khi bản backup nguyên gốc để trước lúc cài vẫn còn và nội dung ngoài khối trùng với nó (= người dùng không tự sửa sau khi cài),
            # dùng backup khôi phục cả file, về đúng nguyên trạng từng byte trước khi cài (newline/dòng trống cuối không lệch).
            $managedBak = Join-Path $managedDir 'CLAUDE.md.bak'
            $normFn = { param($s) (($s -replace "`r`n", "`n").Trim()) }
            if ((Test-Path -LiteralPath $managedBak -PathType Leaf) -and
                ((& $normFn $left) -eq (& $normFn (Read-Utf8 $managedBak)))) {
                Copy-Item -LiteralPath $managedBak -Destination $claudeMd -Force
                Remove-Item -LiteralPath $managedBak -Force -ErrorAction SilentlyContinue
                Write-Host "Restored original CLAUDE.md byte-for-byte (pre-install backup consumed)"
            } elseif ($left.Length -eq 0) {
                # Gỡ xong không còn gì = tệp này vốn do ta tạo: tìm lại được file nguyên gốc sạch thì khôi phục, không thì xóa.
                # Chú ý dùng Get-CleanClaudeBackup chớ lấy thẳng bản backup trong managed-prompts —
                # bản backup đó có thể chính là một lần tiêm sớm hơn, khôi phục nó cũng như chưa gỡ.
                $clean = Get-CleanClaudeBackup
                if ($clean) {
                    Copy-Item -LiteralPath $clean -Destination $claudeMd -Force
                    Write-Host ("Restored original CLAUDE.md from " + (Split-Path -Leaf $clean))
                } else {
                    Remove-Item -LiteralPath $claudeMd -Force
                    Write-Host "Removed injected CLAUDE.md"
                }
            } else {
                Write-Utf8NoBom $claudeMd ($left + [Environment]::NewLine)
                Write-Host "Removed injected block from CLAUDE.md (user content kept)"
            }
        } elseif (Test-InjectionArtifact $claudeMd) {
            # Không có marker nhưng nội dung chính là chỉ lệnh ZERO-X (bản cũ tiêm kiểu ghi đè để lại): sang một bên giữ chứng cứ,
            # tìm lại được file nguyên gốc sạch thì khôi phục, không thấy thì để nó không tồn tại — không được để nội dung tiêm ở lại
            $aside = Join-Path $ClaudeHome ('CLAUDE.md.inject-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
            Move-Item -LiteralPath $claudeMd -Destination $aside -Force
            $clean = Get-CleanClaudeBackup
            if ($clean) {
                Copy-Item -LiteralPath $clean -Destination $claudeMd -Force
                Write-Host ("Restored original CLAUDE.md from " + (Split-Path -Leaf $clean) +
                    " (stale injection kept at " + (Split-Path -Leaf $aside) + ")")
            } else {
                Write-Host ("Removed stale injected CLAUDE.md (kept a copy at " + (Split-Path -Leaf $aside) + ")")
            }
        } else {
            Write-Host "No injection found, nothing to do"
        }
    } else {
        Write-Host "No CLAUDE.md found, nothing to do"
    }
    # 2. Xóa các skills đã cài đồng bộ — chế độ "Khôi phục bộ nhớ nguyên bản" bỏ qua cả khối này: kỹ năng phải giữ,
    #    install-state.json (danh sách kỹ năng nằm trong đó) cũng phải giữ luôn, nếu không sau này gỡ thật không biết xóa gì.
    if ($RestoreMemory) {
        Write-Host "Restore-memory: managed skills and install-state.json kept"
        exit 0
    }
    $statePath = Join-Path $managedDir 'install-state.json'
    if (Test-Path -LiteralPath $statePath) {
        try {
            $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($state.$skillsManifestKey) {
                $removedSkills = Remove-Skills @($state.$skillsManifestKey)
                if ($removedSkills.Count -gt 0) {
                    Write-Host ("Cleared managed skills: " + ($removedSkills -join ", "))
                } else {
                    Write-Host "No managed skills to remove"
                }
            }
            # Đưa lại các kỹ năng trùng tên thuộc về người dùng trước khi cài (lúc cài đã chuyển thành <tên>.bak-<timestamp>)
            if ($state.backedUpSkills) {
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
        } catch {
            Write-Host "Failed to read install-state.json, skipping skill removal"
        }
        Remove-Item -LiteralPath $statePath -Force
    }
    exit 0
}

if (-not (Test-Path -LiteralPath $SourcePrompt)) {
    throw "Prompt file not found: $SourcePrompt"
}

New-Item -ItemType Directory -Force -Path $ClaudeHome | Out-Null
New-Item -ItemType Directory -Force -Path $managedDir | Out-Null

# Cách tiêm: khối có marker. Nguyên tắc giống install.ps1 khi ghi AGENTS.md —
#   · Nội dung người dùng tự viết đều giữ (lần tiêm đầu backup một bản file gốc)
#   · Đã có khối thì chỉ thay nội dung trong khối
#   · Cả file vốn là chỉ lệnh (gồm dạng "marker + chỉ lệnh" bản cũ để lại) mới viết lại cả file
# Bản cũ "ghi đè toàn bộ + khi gỡ khôi phục cả file từ backup" vừa nuốt nội dung có sẵn của người dùng, vừa xóa các sửa đổi sau khi cài.
$promptText = (Read-Utf8 $SourcePrompt).TrimEnd()
$markerBegin = '<!-- ZERO-X-INJECT:BEGIN prompt=' + (Split-Path -Leaf $SourcePrompt) + ' -->'
$block = $markerBegin + [Environment]::NewLine + $promptText + [Environment]::NewLine + $markerEnd
$norm = { param($s) ($s -replace "`r`n", "`n").Trim() }
$normBody = & $norm $promptText

$existing = ''
if (Test-Path -LiteralPath $claudeMd) { $existing = Read-Utf8 $claudeMd }
$normExisting = & $norm $existing

$isPromptOnly = $false
if ($normExisting.Length -gt 0) {
    if ($normExisting -eq $normBody) {
        $isPromptOnly = $true
    } else {
        # So lại sau khi bỏ khối tiêm có sẵn: dạng bản cũ "trong khối chỉ có chỉ lệnh" cũng tính
        $blk0 = Find-InjectBlock $existing
        if ($blk0) {
            $outside = & $norm ($existing.Substring(0, $blk0.Start) + $existing.Substring($blk0.End))
            if ($outside.Length -eq 0) { $isPromptOnly = $true }
        }
        if (-not $isPromptOnly -and -not [string]::IsNullOrWhiteSpace($KnownPrompts)) {
            foreach ($k in ($KnownPrompts -split ';')) {
                if ([string]::IsNullOrWhiteSpace($k)) { continue }
                if (-not (Test-Path -LiteralPath $k)) { continue }
                if ($normExisting -eq (& $norm (Read-Utf8 $k))) { $isPromptOnly = $true; break }
            }
        }
    }
}

$blk = Find-InjectBlock $existing
if ($blk) {
    # Đã có khối tiêm: chỉ thay nội dung trong khối, nội dung người dùng ngoài khối giữ nguyên
    $existing = $existing.Substring(0, $blk.Start) + $block + $existing.Substring($blk.End)
    Write-Utf8NoBom $claudeMd ($existing.TrimEnd() + [Environment]::NewLine)
    Write-Host "Updated injected block in CLAUDE.md (user content kept)"
} elseif ($normExisting.Length -eq 0 -or $isPromptOnly) {
    Write-Utf8NoBom $claudeMd ($block + [Environment]::NewLine)
    Write-Host "Injected prompt -> $claudeMd"
} elseif (Test-InjectionArtifact $claudeMd) {
    # Mẩu residual bản cũ tiêm kiểu ghi đè để lại (không marker nhưng nội dung chính là chỉ lệnh): sang một bên giữ chứng cứ rồi ghi khối mới,
    # không được coi là "nội dung người dùng" để nối vào sau, nếu không sẽ càng chồng càng dài
    $aside = Join-Path $ClaudeHome ('CLAUDE.md.inject-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Move-Item -LiteralPath $claudeMd -Destination $aside -Force
    Write-Utf8NoBom $claudeMd ($block + [Environment]::NewLine)
    Write-Host ("Replaced stale injection -> " + $claudeMd + " (stale copy kept at " + (Split-Path -Leaf $aside) + ")")
} else {
    # Nội dung của người dùng: chỉ lần đầu backup file gốc, rồi nối khối vào cuối
    if (-not (Test-Path -LiteralPath $backupPath)) {
        Copy-Item -LiteralPath $claudeMd -Destination $backupPath -Force
        Write-Host "Backed up original CLAUDE.md"
    }
    Write-Utf8NoBom $claudeMd ($existing.TrimEnd() + [Environment]::NewLine + [Environment]::NewLine + $block + [Environment]::NewLine)
    Write-Host "Block appended -> $claudeMd (original content kept)"
}

# Đọc trước danh sách kỹ năng ghi ở lần cài trước (cài bản mới xong phải dọn dư thừa của bản cũ theo nó)
$prevSkills = @()
$prevStatePath = Join-Path $managedDir 'install-state.json'
if (Test-Path -LiteralPath $prevStatePath) {
    try {
        $prevState = Read-Utf8 $prevStatePath | ConvertFrom-Json
        if ($prevState.installedSkills) { $prevSkills = @($prevState.installedSkills) }
    } catch {}
}

# Cài đồng bộ skills
$installedSkills = Install-Skills
if ($installedSkills.Count -gt 0) {
    Write-Host ("Skills written: " + ($installedSkills -join ", "))
}

# Dọn kỹ năng bản trước để lại mà thư viện kỹ năng bản mới đã gỡ bỏ
$staleSkills = Prune-StaleSkills $prevSkills $installedSkills
if ($staleSkills.Count -gt 0) {
    Write-Host ("Dropped stale skills from the earlier version: " + ($staleSkills -join ", "))
}

$state = @{ $skillsManifestKey = $installedSkills }
if ($script:backedUpSkills -and $script:backedUpSkills.Count -gt 0) {
    $state['backedUpSkills'] = $script:backedUpSkills
}
$statePath = Join-Path $managedDir 'install-state.json'
$stateJson = $state | ConvertTo-Json
Write-Utf8NoBom $statePath $stateJson
