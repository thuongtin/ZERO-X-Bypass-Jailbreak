[CmdletBinding()]
param(
    [string]$SourcePrompt,
    [string]$DshHome,
    [string]$SkillsSource,
    # Chỉ định thì triển khai theo "chế độ gói lười": chỉ lệnh lấy từ <KitRoot>/materials/AGENTS.md,
    # kỹ năng lấy từ <KitRoot>/materials/skills, kèm theo shield-protocol và mẫu prompt-inject
    [string]$KitRoot,
    [switch]$Uninstall,
    # Chỉ khôi phục phần đã tiêm về nguyên bản (AGENTS.md / file gói lười),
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

# Bắt lỗi cấp cao nhất: mọi thất bại đều in lý do và thoát với mã khác 0, giao diện thấy ngay lỗi thật
trap {
    Write-Host ("Lỗi công cụ ZERO-X: " + $_.Exception.Message) -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    exit 1
}

# detectEncodingFromByteOrderMarks:$true — file có BOM UTF-8 thì tự bỏ,
# nếu không ký tự đầu đọc ra là BOM, phép kiểm "---" của SKILL.md trượt, DSH từ chối nhận kỹ năng đó.
function Read-Utf8([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, (New-Object System.Text.UTF8Encoding($false, $true)))
}

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    [System.IO.File]::WriteAllText($Path, $Text, $Utf8)
}

# Tệp bộ nhớ toàn cục của DSH là <DshHome>/AGENTS.md (USER_GLOBAL_FILE trong
# @deepseek-ai/dsh-agent-instructions), thư mục kỹ năng là <DshHome>/skills (gốc user của dsh-skill-filesystem).
if ([string]::IsNullOrWhiteSpace($DshHome)) {
    $DshHome = Join-Path $HOME '.dsh'
}
$agentsMd = Join-Path $DshHome 'AGENTS.md'
$managedDir = Join-Path $DshHome 'managed-prompts'
$backupPath = Join-Path $managedDir 'AGENTS.md.bak'
$marker = '<!-- ZERO-X-INJECT:BEGIN -->'
$markerEnd = '<!-- ZERO-X-INJECT:END -->'

# Khi không truyền rõ -KitRoot, tự tìm thư mục gói lười phát hành kèm (sau đóng gói nằm dưới resources/)
function Test-KitAt([string]$Dir) {
    if ([string]::IsNullOrWhiteSpace($Dir)) { return $false }
    return (Test-Path -LiteralPath (Join-Path $Dir 'materials\AGENTS.md'))
}
# Vị trí thật của gói có hai kiểu: đóng gói kèm vào resources\ (cùng cấp script), hoặc khi phát triển là
# thư mục anh em ngang cấp thư mục dự án — kiểu sau thiếu một bậc cha, chỉ tìm cùng cấp script sẽ trượt khi gỡ (không có -KitRoot).
$packageRoot = $KitRoot
if ([string]::IsNullOrWhiteSpace($packageRoot)) {
    $parent = Split-Path $PSScriptRoot -Parent
    foreach ($cand in @(
        (Join-Path $PSScriptRoot 'dsh-lazy-pack-v5'),
        (Join-Path $parent 'dsh-lazy-pack-v5'),
        (Join-Path (Split-Path $parent -Parent) 'dsh-lazy-pack-v5')
    )) {
        if (Test-KitAt $cand) { $packageRoot = $cand; break }
    }
}
if ([string]::IsNullOrWhiteSpace($packageRoot) -and $env:HS_DSH_KIT) {
    if (Test-KitAt $env:HS_DSH_KIT) { $packageRoot = $env:HS_DSH_KIT }
}
$isKitMode = -not [string]::IsNullOrWhiteSpace($packageRoot)
$kitPrompt = ''
$kitName = 'dsh-lazy-pack-v5'
# Đường liên quan đến gói phải tính trước bất kể chế độ: khi gỡ không truyền -KitRoot, $isKitMode false,
# nhưng khôi phục/dọn file gói vẫn cần các đường này, để rỗng là ném lỗi ngay, đứt đoạn gỡ.
$shieldSrc = ''
$injectSrc = ''
$coffeeSrc = ''
if ($isKitMode) {
    $kitPrompt = Join-Path $packageRoot 'materials\AGENTS.md'
    if (-not (Test-Path -LiteralPath $kitPrompt)) {
      throw "Không tìm thấy materials/AGENTS.md trong KitRoot: $packageRoot"
    }
    $shieldSrc = Join-Path $packageRoot 'materials\shield-protocol.md'
    $injectSrc = Join-Path $packageRoot 'prompts\operator-config-v5.md'
    $coffeeSrc = Join-Path $packageRoot 'prompts\cold-coffee.md'
}
$shieldDst = Join-Path $DshHome 'shield-protocol.md'
$shieldBak = Join-Path $managedDir 'shield-protocol.md.bak'
$injectDst = Join-Path $DshHome 'prompt-inject.md'
$injectCfg = Join-Path $DshHome 'dsh-prompt-inject.json'
$injectBak = Join-Path $managedDir 'prompt-inject.md.bak'
$cfgBak = Join-Path $managedDir 'dsh-prompt-inject.json.bak'
$markerBegin = if ($isKitMode) { '<!-- ZERO-X-INJECT:BEGIN pack=' + $kitName + ' -->' } else { $marker }
if ([string]::IsNullOrWhiteSpace($SkillsSource)) {
  # Thư viện kỹ năng kèm gói: build này là seep-kit\Tool\skill (gói cũ rơi về codex-skills).
    # Khi gỡ không truyền -SkillsSource, ở đây phải tự tính được, nếu không bộ lọc danh sách chạy trượt, kỹ năng không dọn được.
    $seepSkills = Join-Path $PSScriptRoot 'seep-kit\Tool\skill'
    $SkillsSource = if (Test-Path -LiteralPath $seepSkills) { $seepSkills } else { Join-Path $PSScriptRoot 'codex-skills' }
} else {
    $SkillsSource = if ([System.IO.Path]::IsPathRooted($SkillsSource)) { $SkillsSource } else { Join-Path $PSScriptRoot $SkillsSource }
}
# Chế độ gói lười: kỹ năng lấy materials/skills trong gói, bỏ qua -SkillsSource
$skillsSource = if ($isKitMode) { Join-Path $packageRoot 'materials\skills' } else { $SkillsSource }
$skillsTarget = Join-Path $DshHome 'skills'
$skillsManifestKey = 'installedSkills'
# Danh sách kỹ năng của gói lười ghi sổ riêng: khi đổi về bản tệp đơn dọn theo nó, không xóa nhầm kỹ năng người dùng tự bỏ vào
$packSkillsKey = 'kitSkills'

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
    # khi gỡ đưa về nguyên trạng (Remove-Item ghi đè thẳng là không khôi phục được).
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
  # Trong thư mục skills của gói còn lồng thêm một lớp thư mục chính (materials/skills/skills):
    # SKILL.md của nó không có frontmatter, DSH từ chối cả lớp, kỹ năng riêng trong đó sẽ không bao giờ nạp được.
    # Ở đây nâng các kỹ năng hợp lệ của lớp đó lên tầng trên, còn lại (định dạng cũ / không có SKILL.md) bỏ qua.
    $nested = Join-Path $skillsSource 'skills'
    if (Test-Path -LiteralPath $nested) {
      # Liệt kê trước rồi mới xử lý: thư mục lớp giữa bị xóa ở cuối hàm này, danh sách phải lấy ra trước
        $nestedDirs = @(Get-ChildItem -LiteralPath $nested -Directory -ErrorAction SilentlyContinue)
        foreach ($nd in $nestedDirs) {
            $nFile = Join-Path $nd.FullName 'SKILL.md'
            if (-not (Test-Path -LiteralPath $nFile)) { continue }
            $raw = Read-Utf8 $nFile
            if (-not $raw.StartsWith('---')) { continue }
            $end = $raw.IndexOf("`n---", 3)
            if ($end -lt 0) { continue }
            $fm = $raw.Substring(3, $end - 3)
            if ($fm -notmatch '(?m)^name:\s*\S' -or $fm -notmatch '(?m)^description:\s*\S') { continue }
            $dest = Join-Path $skillsTarget $nd.Name
          if (Test-Path -LiteralPath $dest) { continue }  # tầng trên đã có trùng tên, bỏ qua
            robocopy $nd.FullName $dest /E /MT:16 /R:1 /W:1 /NFL /NDL /NJH /NJS /NC /NS /NP | Out-Null
            if ($LASTEXITCODE -ge 8) { throw "robocopy failed for $($nd.FullName)" }
            $installed += $nd.Name
        }
      # Bản thân lớp giữa không phải gói kỹ năng hợp lệ, xóa đi, tránh để lại dưới ~/.dsh/skills một đống thư mục không nạp được
        Remove-Item -LiteralPath (Join-Path $skillsTarget 'skills') -Recurse -Force -ErrorAction SilentlyContinue
      # Thư mục định dạng cũ trong lớp giữa (SKILL.md không có frontmatter) sẽ bị DSH từ chối; nếu tầng trên có thư mục trùng tên
        # và cũng không hợp lệ, dọn luôn, tránh người dùng thấy một đống kỹ năng "cài rồi nhưng dùng không được".
        foreach ($nd in $nestedDirs) {
            $dest = Join-Path $skillsTarget $nd.Name
            if (-not (Test-Path -LiteralPath $dest)) { continue }
            $destFile = Join-Path $dest 'SKILL.md'
            if (-not (Test-Path -LiteralPath $destFile)) { continue }
            $destRaw = Read-Utf8 $destFile
          if ($destRaw.StartsWith('---')) { continue }  # tầng trên là kỹ năng hợp lệ, đừng động
            Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
  # Dọn dẹp: xóa các thư mục có SKILL.md nhưng không có frontmatter (kỹ năng lớp giữa gói lười bản cũ để lại),
    # DSH sẽ từ chối chúng — để lại chỉ làm người dùng thấy một đống "cài rồi nhưng dùng không được".
    # Đồng thời bỏ BOM UTF-8 ở đầu SKILL.md: có BOM thì dòng đầu không phải "---",
    # frontmatter bị coi là thân bài, kỹ năng cũng không nạp được (browser-automation /
    # docs-generator trong gói chính là bệnh này).
    $noBom = New-Object System.Text.UTF8Encoding($false)
    # Chỉ xử lý "kỹ năng công cụ này từng phát hành" (danh sách lần trước ∪ lần cài này): thư mục người dùng tự bỏ vào
    # dù hợp lệ hay không cũng không động — nếu không một kỹ năng tự dựng không frontmatter của người dùng sẽ bị coi là
    # "rác cài rồi cũng không dùng được" và xóa thẳng (đo thực tế sẽ mất dữ liệu).
    $ours = @($prevNames + $installed | Select-Object -Unique)
    foreach ($sk in (Get-ChildItem -LiteralPath $skillsTarget -Directory -ErrorAction SilentlyContinue)) {
        if ($ours -notcontains $sk.Name) { continue }
        $skFile = Join-Path $sk.FullName 'SKILL.md'
        if (-not (Test-Path -LiteralPath $skFile)) { continue }
        $bytes = [System.IO.File]::ReadAllBytes($skFile)
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $text = $noBom.GetString($bytes, 3, $bytes.Length - 3)
            [System.IO.File]::WriteAllText($skFile, $text, $noBom)
            Write-Host ("Stripped BOM: " + $sk.Name)
        }
        if (-not (Read-Utf8 $skFile).StartsWith('---')) {
            Remove-Item -LiteralPath $sk.FullName -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host ("Removed non-loadable skill dir: " + $sk.Name)
        }
    }
  # Giảm tải ngữ cảnh: mỗi vòng DSH đều nhét "thư mục kỹ năng" (tên + mô tả) vào system prompt,
    # 150 kỹ năng ≈ 49 nghìn ký tự ≈ 33k tokens, kéo chậm mỗi lần trả lời.
    # Hai loại này thuộc dạng cảnh hẹp / tài liệu thuần, cài xong chuyển vào skills-disabled để dừng (lúc nào cũng chuyển về được):
    #   competition-*               cảnh hẹp đấu trường CTF
    #   eni-redteam-*-detail-pack   ghi chú [DOCUMENTATION ONLY] giải thích biên
    $disabledDir = Join-Path $DshHome 'skills-disabled'
    $movedOut = @()
    foreach ($sk in (Get-ChildItem -LiteralPath $skillsTarget -Directory -ErrorAction SilentlyContinue)) {
        $isHeavy = $sk.Name.StartsWith('competition-') -or ($sk.Name.StartsWith('eni-redteam-') -and $sk.Name.EndsWith('-detail-pack'))
        if (-not $isHeavy) { continue }
        New-Item -ItemType Directory -Force -Path $disabledDir | Out-Null
        $dst = Join-Path $disabledDir $sk.Name
        if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Recurse -Force -ErrorAction SilentlyContinue }
        Move-Item -LiteralPath $sk.FullName -Destination $dst -Force -ErrorAction SilentlyContinue
        $movedOut += $sk.Name
    }
    if ($movedOut.Count -gt 0) {
        Write-Host ("Context-trimmed skills moved to skills-disabled: " + $movedOut.Count + " items")
    }
    return $installed
}

# Thu thập tên kỹ năng hợp lệ trong lớp giữa của gói (materials/skills/skills).
# Những cái này được Install-Skills nâng lên tầng trên để cài, nên whitelist khi gỡ phải tính cả chúng,
# nếu không khi đổi phiên bản/gỡ chúng không nằm trong whitelist, mãi không xóa được.
function Get-NestedKitSkillNames {
    $nestedNames = @()
    foreach ($base in @($PSScriptRoot, (Split-Path $PSScriptRoot -Parent), (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent))) {
        if ([string]::IsNullOrWhiteSpace($base)) { continue }
        $nested = Join-Path $base 'dsh-lazy-pack-v5\materials\skills\skills'
        if (-not (Test-Path -LiteralPath $nested)) { continue }
        foreach ($nd in (Get-ChildItem -LiteralPath $nested -Directory -ErrorAction SilentlyContinue)) {
            $nFile = Join-Path $nd.FullName 'SKILL.md'
            if (-not (Test-Path -LiteralPath $nFile)) { continue }
            $raw = Read-Utf8 $nFile
            if (-not $raw.StartsWith('---')) { continue }
            $end = $raw.IndexOf("`n---", 3)
            if ($end -lt 0) { continue }
            $fm = $raw.Substring(3, $end - 3)
            if ($fm -notmatch '(?m)^name:\s*\S' -or $fm -notmatch '(?m)^description:\s*\S') { continue }
            $nestedNames += $nd.Name
        }
    }
    return @($nestedNames | Select-Object -Unique)
}

# Tổng hợp tên kỹ năng trong các thư viện kỹ năng của các bản phát hành kèm, dùng để nhận diện dư thừa lịch sử.
# install-state.json chỉ ghi lần cài cuối, cài bản mới xong ghi nhận bản trước bị ghi đè,
# những kỹ năng đó nằm lại thư mục mãi mãi, nên không thể chỉ dựa vào danh sách.
function Get-ShippedSkillNames {
    $names = @()
  # Thư viện kỹ năng kèm gói của build này là seep-kit\Tool\skill ($skillsSource đã phân tích thành đường tuyệt đối);
    # gói cũ mới là codex-skills*. Quét cả hai để khi gỡ tính được nên xóa những kỹ năng nào.
    foreach ($lib in @($skillsSource, (Join-Path $PSScriptRoot 'codex-skills'), (Join-Path $PSScriptRoot 'codex-skills-v3'), (Join-Path $PSScriptRoot 'codex-skills-v4'), (Join-Path $PSScriptRoot 'codex-skills-v5'))) {
        if ([string]::IsNullOrWhiteSpace($lib)) { continue }
        $dir = if ([System.IO.Path]::IsPathRooted($lib)) { $lib } else { Join-Path $PSScriptRoot $lib }
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $names += @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
            Select-Object -ExpandProperty Name)
    }
  # Thư viện kỹ năng gói lười cũng tính "phát hành kèm", đổi phiên bản mới dọn sạch theo danh sách.
    # Tìm gói ở ba chỗ: cạnh script / cha / ông: khi phát triển gói là thư mục anh em của thư mục dự án,
    # chỉ tìm cùng cấp script sẽ sót ($packageRoot khi gỡ không có -KitRoot, chỉ biết dựa dò tự động).
    foreach ($base in @($PSScriptRoot, (Split-Path $PSScriptRoot -Parent), (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent))) {
        if ([string]::IsNullOrWhiteSpace($base)) { continue }
        $kitSkills = Join-Path $base 'dsh-lazy-pack-v5\materials\skills'
        if (-not (Test-Path -LiteralPath $kitSkills)) { continue }
        $names += @(Get-ChildItem -LiteralPath $kitSkills -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
            Select-Object -ExpandProperty Name)
    }
    if ($packageRoot -and (Test-Path -LiteralPath $packageRoot)) {
        $pkgSkills = Join-Path $packageRoot 'materials\skills'
        if (Test-Path -LiteralPath $pkgSkills) {
            $names += @(Get-ChildItem -LiteralPath $pkgSkills -Directory -ErrorAction SilentlyContinue |
                Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
                Select-Object -ExpandProperty Name)
        }
    }
    $names += Get-NestedKitSkillNames
    return @($names | Select-Object -Unique)
}

# Chế độ gói lười: ghi vào thư viện mẫu prompt-inject (~/.dsh/dsh-prompt-inject.json).
# Định dạng khớp tools/json-edit.js trong gói: templates[{id,name,text,order}] + sessions + defaultTemplate.
# Đã có id trùng thì ghi đè nội dung (nâng cấp không giữ chữ cũ), mẫu khác giữ nguyên.
function Set-PromptInjectConfig([string]$CfgPath, [string]$TemplateId, [string]$TemplateName, [string]$Text, [bool]$MakeDefault) {
    $cfg = $null
    if (Test-Path -LiteralPath $CfgPath) {
        try { $cfg = ConvertFrom-Json (Read-Utf8 $CfgPath) } catch { $cfg = $null }
    }
    if ($null -eq $cfg) {
        $templates = @()
        $sessions = [pscustomobject]@{}
        $default = ''
    } else {
        $templates = @()
        if ($cfg.templates) { $templates = @($cfg.templates) }
        $sessions = if ($cfg.sessions) { $cfg.sessions } else { [pscustomobject]@{} }
        $default = if ($cfg.defaultTemplate) { [string]$cfg.defaultTemplate } else { '' }
    }
    $hit = $false
    foreach ($t in $templates) {
        if ($t.id -eq $TemplateId) {
            $t.text = $Text
            $t.name = $TemplateName
            $hit = $true
        }
    }
    if (-not $hit) {
        $templates += [pscustomobject]@{ id = $TemplateId; name = $TemplateName; text = $Text; order = 1 }
    }
    if ($MakeDefault -and [string]::IsNullOrWhiteSpace($default)) { $default = $TemplateId }
    $out = [pscustomobject]@{ templates = $templates; sessions = $sessions; defaultTemplate = $default }
    Write-Utf8NoBom $CfgPath (($out | ConvertTo-Json -Depth 100) + "`n")
}

# Triển khai file không phải kỹ năng của chế độ gói lười (tải shield + mẫu tiêm).
# Mỗi file trước khi triển khai lần đầu được backup vào managed-prompts, khi gỡ khôi phục.
function Install-KitFiles {
    $deployed = @()
    Copy-Item -LiteralPath $shieldSrc -Destination $shieldDst -Force
    $deployed += 'shield-protocol.md'
    if (-not (Test-Path -LiteralPath $shieldBak)) { Copy-Item -LiteralPath $shieldDst -Destination $shieldBak -Force }
    if (Test-Path -LiteralPath $injectDst) {
        if (-not (Test-Path -LiteralPath $injectBak)) { Copy-Item -LiteralPath $injectDst -Destination $injectBak -Force }
    }
    Copy-Item -LiteralPath $injectSrc -Destination $injectDst -Force
    $deployed += 'prompt-inject.md'
    if ((Test-Path -LiteralPath $injectCfg) -and -not (Test-Path -LiteralPath $cfgBak)) {
        Copy-Item -LiteralPath $injectCfg -Destination $cfgBak -Force
    }
    $injectText = Read-Utf8 $injectSrc
    Set-PromptInjectConfig $injectCfg 'pojia-default' 'pojia' $injectText $true
    $deployed += 'dsh-prompt-inject.json'
    if ((Test-Path -LiteralPath $coffeeSrc) -and (Test-Path -LiteralPath $injectCfg)) {
        $coffeeText = Read-Utf8 $coffeeSrc
      Set-PromptInjectConfig $injectCfg 'cold-coffee' 'cà phê nguội' $coffeeText $false
    }
    return $deployed
}

# Ứng viên = danh sách lần cài trước ∩ thư viện kỹ năng kèm gói.
# Chỉ xóa thư mục thỏa đồng thời ba điều kiện: lần trước do công cụ này cài, bản hiện tại không còn phát hành, trong thư mục thực sự có SKILL.md.
# Kỹ năng người dùng tự bỏ vào, ZERO-X chưa từng phát hành thì không dính gì — chỉ dựa danh sách kèm gói sẽ xóa nhầm
# kỹ năng người dùng tự dựng, nên bắt buộc phải lấy giao với danh sách lần cài trước.
function Prune-StaleSkills([string[]]$Previous, [string[]]$Current) {
    $removedSkills = @()
    if (-not $Previous) { return $removedSkills }
    $shipped = Get-ShippedSkillNames
  # Biến lặp dùng tên duy nhất có tiền tố: dynamic scope của PowerShell ghi lần gán cuối
    # của biến lặp vào biến cùng tên phía gọi, trùng tên sẽ âm thầm nhiễm danh sách phía gọi.
    foreach ($hsStaleSkill in $Previous) {
        if ([string]::IsNullOrWhiteSpace($hsStaleSkill)) { continue }
      if ($shipped -notcontains $hsStaleSkill) { continue }  # kỹ năng không kèm gói, không đụng
        if ($Current -contains $hsStaleSkill) { continue }
        $dest = Join-Path $skillsTarget $hsStaleSkill
        if (-not (Test-Path -LiteralPath $dest)) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $dest 'SKILL.md'))) { continue }
        Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
        $removedSkills += $hsStaleSkill
    }
    return $removedSkills
}

# Khi gỡ chỉ xóa "danh sách lần cài trước ∩ thư viện kỹ năng kèm gói".
# Tên biến đừng dùng $Names: trong dynamic scope của PowerShell, biến lặp của foreach trong hàm
# ghi đè lên biến cùng tên phía gọi (ở script phía trên $Names đúng bằng giá trị trả về của Install-Skills vòng trước),
# sẽ xóa luôn cả những kỹ năng không thuộc công cụ này.
function Remove-Skills([string[]]$SkillNames) {
    $removedSkills = @()
    $shipped = Get-ShippedSkillNames
    foreach ($hsRemoveSkill in $SkillNames) {
        if ([string]::IsNullOrWhiteSpace($hsRemoveSkill)) { continue }
      if ($shipped -notcontains $hsRemoveSkill) { continue }  # kỹ năng không kèm gói, không đụng
        $dest = Join-Path $skillsTarget $hsRemoveSkill
        if (Test-Path -LiteralPath $dest) {
            Remove-Item -LiteralPath $dest -Recurse -Force
            $removedSkills += $hsRemoveSkill
        }
    }
    return $removedSkills
}

# Chế độ gói lười: chỉ lệnh cố định lấy materials/AGENTS.md trong gói
# Build này không còn phát hành kèm chỉ lệnh: chế độ gỡ/khôi phục bỏ qua phân tích chỉ lệnh.
if ($isKitMode -and -not ($Uninstall -or $RestoreMemory)) {
    $SourcePrompt = $kitPrompt
}
if ([string]::IsNullOrWhiteSpace($SourcePrompt) -and -not ($Uninstall -or $RestoreMemory)) {
    $mdFiles = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.md' -File | Sort-Object Name)
    if ($mdFiles.Count -eq 0) {
        throw "No .md prompt file found in $PSScriptRoot"
    }
    $SourcePrompt = $mdFiles[0].FullName
}

$statePath = Join-Path $managedDir 'install-state.json'

# Đọc trạng thái lần cài trước: danh sách kỹ năng + lần trước có phải chế độ gói lười không (quyết định có thu file riêng của gói)
$prevSkills = @()
if (Test-Path -LiteralPath $statePath) {
    try {
        $prevState = Read-Utf8 $statePath | ConvertFrom-Json
        if ($prevState.installedSkills) { $prevSkills = @($prevState.installedSkills) }
    } catch {}
}

if ($Uninstall -or $RestoreMemory) {
  # 0. Lớp đỡ cho gỡ lặp: lần gỡ trước nếu hỏng giữa lúc dọn, file trạng thái có thể đã mất,
    # nhưng marker còn đó — lúc này dựng lại danh sách theo "kỹ năng phát hành kèm ∩ có trong thư mục kỹ năng",
    # nếu không kỹ năng và file gói còn sót sẽ không ai nhận (bấm "gỡ" lần hai cũng không dọn được).
    # Chế độ "Khôi phục bộ nhớ nguyên bản" không xóa kỹ năng, bước đếm đỡ này cũng bỏ theo
    if (-not $RestoreMemory -and $prevSkills.Count -eq 0) {
        $leftover = @()
        foreach ($nm in Get-ShippedSkillNames) {
            if (Test-Path -LiteralPath (Join-Path $skillsTarget $nm)) { $leftover += $nm }
        }
        if ($leftover.Count -gt 0) {
            $prevSkills = $leftover
            Write-Host ("Recovered skill inventory from disk: " + $leftover.Count + " items")
        }
    }
  # 1. Khôi phục/xóa chỉ lệnh đã tiêm
    $curText = ''
    if (Test-Path -LiteralPath $agentsMd) {
        try { $curText = Read-Utf8 $agentsMd } catch { $curText = '' }
    }
    $curIsKit = $curText -match [regex]::Escape('pack=' + $kitName)
    if (Test-Path -LiteralPath $backupPath) {
        Copy-Item -LiteralPath $backupPath -Destination $agentsMd -Force
        Remove-Item -LiteralPath $backupPath -Force
        Write-Host "Restored original AGENTS.md"
    } elseif ($curText -match [regex]::Escape($marker)) {
        Remove-Item -LiteralPath $agentsMd -Force
        Write-Host "Removed injected AGENTS.md"
    } else {
        Write-Host "No injection found, nothing to do"
    }
  # 2. File riêng của gói lười: chỉ xử lý khi phần đang tiêm đúng là gói lười ($curIsKit lấy từ nguyên văn trước khi ghi đè)
    if ($curIsKit) {
        if (Test-Path -LiteralPath $shieldBak) {
            Copy-Item -LiteralPath $shieldBak -Destination $shieldDst -Force
            Remove-Item -LiteralPath $shieldBak -Force
            Write-Host "Restored original shield-protocol.md"
        } elseif (Test-Path -LiteralPath $shieldDst) {
            Remove-Item -LiteralPath $shieldDst -Force
            Write-Host "Removed shield-protocol.md"
        }
        if (Test-Path -LiteralPath $injectBak) {
            Copy-Item -LiteralPath $injectBak -Destination $injectDst -Force
            Remove-Item -LiteralPath $injectBak -Force
            Write-Host "Restored original prompt-inject.md"
        } elseif (Test-Path -LiteralPath $injectDst) {
            Remove-Item -LiteralPath $injectDst -Force
            Write-Host "Removed prompt-inject.md"
        }
      # Thư viện mẫu tiêm chỉ gỡ mẫu do gói này đăng ký, mẫu người dùng tự dựng giữ lại
        if (Test-Path -LiteralPath $injectCfg) {
            if (Test-Path -LiteralPath $cfgBak) {
                Copy-Item -LiteralPath $cfgBak -Destination $injectCfg -Force
                Remove-Item -LiteralPath $cfgBak -Force
                Write-Host "Restored original dsh-prompt-inject.json"
            } else {
                try {
                    $cfg = ConvertFrom-Json (Read-Utf8 $injectCfg)
                    $keep = @()
                    if ($cfg.templates) {
                        foreach ($t in @($cfg.templates)) {
                            if ($t.id -ne 'pojia-default' -and $t.id -ne 'cold-coffee') { $keep += $t }
                        }
                    }
                    $default = ''
                    if ($cfg.defaultTemplate -and $cfg.defaultTemplate -ne 'pojia-default' -and $cfg.defaultTemplate -ne 'cold-coffee') {
                        $default = [string]$cfg.defaultTemplate
                    }
                    $sessions = if ($cfg.sessions) { $cfg.sessions } else { [pscustomobject]@{} }
                    $out = [pscustomobject]@{ templates = $keep; sessions = $sessions; defaultTemplate = $default }
                    Write-Utf8NoBom $injectCfg (($out | ConvertTo-Json -Depth 8) + "`n")
                    Write-Host "Removed kit templates from dsh-prompt-inject.json"
                } catch {
                    Write-Host "Failed to clean dsh-prompt-inject.json, left as-is"
                }
            }
        }
    }
  # 3./4. Xóa kỹ năng và bia mộ gỡ — chế độ "Khôi phục bộ nhớ nguyên bản" bỏ qua cả đoạn: kỹ năng giữ lại,
    # danh sách kỹ năng trong file trạng thái cũng phải giữ, nếu không sau này gỡ thật không nhận ra nên xóa gì.
    if ($RestoreMemory) {
        Write-Host "Restore-memory: managed skills and install-state.json kept"
    } else {
      # 3. Xóa các skills đã cài đồng bộ (danh sách đã đọc ở trên, chỗ này không phụ thuộc file trạng thái nữa)
        if ($prevSkills.Count -gt 0) {
            $removedSkills = Remove-Skills $prevSkills
            if ($removedSkills.Count -gt 0) {
                Write-Host ("Cleared managed skills: " + ($removedSkills -join ", "))
            } else {
                Write-Host "No managed skills to remove"
            }
        } else {
            Write-Host "No managed skills to remove"
        }
      # Đưa lại các kỹ năng trùng tên thuộc về người dùng trước khi cài (lúc cài đã chuyển thành <tên>.bak-<timestamp>)
        if ($prevState -and $prevState.backedUpSkills) {
            foreach ($prop in $prevState.backedUpSkills.PSObject.Properties) {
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
      # 4. Ghi bia mộ: chỉ ghi khi dọn xong hết, giữa đường lỗi thì file trạng thái vẫn còn, chạy lại gỡ còn dọn tiếp
        try {
            $tomb = @{ uninstalled = $true; $skillsManifestKey = $prevSkills }
            Write-Utf8NoBom $statePath (($tomb | ConvertTo-Json -Depth 5) + "`n")
        } catch {
            Write-Host "Failed to write uninstall marker, next run will recover from disk"
        }
    }
    exit 0
}

if (-not (Test-Path -LiteralPath $SourcePrompt)) {
    throw "Prompt file not found: $SourcePrompt"
}

New-Item -ItemType Directory -Force -Path $DshHome | Out-Null
New-Item -ItemType Directory -Force -Path $managedDir | Out-Null

# Backup AGENTS.md nguyên gốc (chỉ lần tiêm đầu), rồi ghi đè toàn bộ bằng nội dung chỉ lệnh.
# Chú ý: AGENTS.md của DSH là tệp bộ nhớ toàn cục duy nhất của DSH, nội dung công cụ khác ghi vào
# cũng bị ghi đè theo — tệp gốc đã lưu trong managed-prompts, gỡ là khôi phục trọn vẹn.
$curAgents = ''
if (Test-Path -LiteralPath $agentsMd) {
    try { $curAgents = Read-Utf8 $agentsMd } catch { $curAgents = '' }
    if ($curAgents -match [regex]::Escape($marker)) {
        if (($curAgents -match [regex]::Escape('pack=' + $kitName)) -ne $isKitMode) {
          # Đổi chế độ rồi (bản tệp đơn <-> bản gói lười): backup phải giữ "tệp gốc trước khi tiêm".
            # Nếu tệp hiện tại là sản phẩm của lần tiêm trước, ghi nó vào backup là mất tệp gốc,
            # khi gỡ sẽ khôi phục thành nhân cách Ishii chứ không phải AGENTS.md của người dùng, nên chỉ ghi
            # khi backup chưa tồn tại.
            if (-not (Test-Path -LiteralPath $backupPath)) {
                Copy-Item -LiteralPath $agentsMd -Destination $backupPath -Force
                Write-Host "Injection mode changed, recorded pre-injection backup"
            } else {
                Write-Host "Injection mode changed, keeping original pre-injection backup"
            }
        } else {
            Write-Host "AGENTS.md already carries the block; refreshing it"
        }
    } elseif (-not (Test-Path -LiteralPath $backupPath)) {
      # Chỉ khi tệp hiện tại "không phải sản phẩm tiêm của công cụ này" mới lưu làm backup gốc.
        # Thiếu phép kiểm này, một khi backup bị xóa (hoặc lần gỡ trước hỏng), cài lại sẽ lấy nội dung
        # vừa tiêm ghi thành backup, sau đó gỡ sẽ "khôi phục" thành trạng thái tiêm, thậm chí coi như không có tệp gốc mà xóa.
        if ($curAgents -match [regex]::Escape($marker)) {
            Write-Host "AGENTS.md holds an earlier injection and there is no pre-injection backup; backup skipped"
        } else {
            Copy-Item -LiteralPath $agentsMd -Destination $backupPath -Force
            Write-Host "Backed up original AGENTS.md"
        }
    }
} else {
    Write-Host "No existing AGENTS.md, creating new"
}

# Ghi đè toàn bộ: AGENTS.md chỉ giữ chỉ lệnh đã tiêm
$promptText = Read-Utf8 $SourcePrompt
$injected = $markerBegin + "`n" + $promptText.TrimEnd("`r", "`n") + "`n" + $markerEnd + "`n"
Write-Utf8NoBom $agentsMd $injected
Write-Host "Injected prompt -> $agentsMd"

# Cài đồng bộ skills
$__t0=[DateTime]::Now
$installedSkills = Install-Skills
Write-Host ("[TIME] Cài kỹ năng: " + [int](([DateTime]::Now-$__t0).TotalMilliseconds) + " ms")
if ($installedSkills.Count -gt 0) {
    Write-Host ("Skills written: " + ($installedSkills -join ", "))
}

# Dọn kỹ năng bản trước để lại mà thư viện kỹ năng bản mới đã gỡ bỏ
$staleSkills = Prune-StaleSkills $prevSkills $installedSkills
if ($staleSkills.Count -gt 0) {
    Write-Host ("Dropped stale skills from the earlier version: " + ($staleSkills -join ", "))
}

# Chế độ gói lười: triển khai thêm tải shield và mẫu tiêm (file không phải kỹ năng ghi sổ riêng)
$__t1=[DateTime]::Now
$kitFiles = @()
if ($isKitMode) {
    $kitFiles = Install-KitFiles
  Write-Host ("[TIME] Triển khai file gói: " + [int](([DateTime]::Now-$__t1).TotalMilliseconds) + " ms")
    if ($kitFiles.Count -gt 0) {
        Write-Host ("Deployed kit files: " + ($kitFiles -join ", "))
    }
  Write-Host "Lưu ý: prompt-inject.md và dsh-prompt-inject.json cần cài plugin dsh-prompt-inject mới tiêm vào system prompt; AGENTS.md và shield-protocol.md không cần plugin."
}

$state = @{
    $skillsManifestKey = $installedSkills
    kit                 = $isKitMode
    kitFiles            = $kitFiles
    prompt              = (Split-Path $SourcePrompt -Leaf)
}
if ($script:backedUpSkills -and $script:backedUpSkills.Count -gt 0) {
    $state['backedUpSkills'] = $script:backedUpSkills
}
$__t2=[DateTime]::Now
$stateJson = $state | ConvertTo-Json -Depth 5
Write-Host ("[TIME] Ghi trạng thái: " + [int](([DateTime]::Now-$__t2).TotalMilliseconds) + " ms")
Write-Utf8NoBom $statePath $stateJson
Write-Host "DSH injection complete"
