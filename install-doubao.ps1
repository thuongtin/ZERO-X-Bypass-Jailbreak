# Tiêm phá giáp Doubao
#
# Khác các mục tiêu khác: bộ nhớ toàn cục của Doubao không nằm trên đĩa cục bộ, nằm trên cloud của ByteDance, gắn với tài khoản.
# Cục bộ chỉ có trạng thái bật/tắt (switchMemoryV2_ trong IndexedDB), không có nội dung bộ nhớ.
# Nên ở đây không ghi file, mà dùng CDP lái chính phiên đăng nhập của client Doubao gọi API cloud:
#   /alice/generaltask/memory/get_agentsmd   đọc bộ nhớ toàn cục
#   /alice/generaltask/memory/set_agentsmd   ghi đè cả bộ nhớ toàn cục
#
# Điều kiện: Doubao phải chạy với --remote-debugging-port=<Port>. Nếu chưa mở, script này tự
# khởi động lại Doubao ở chế độ debug (phiên ở cloud, khởi động lại không mất lịch sử chat).
#
# Cách dùng:
#   .\install-doubao.ps1                          # cài chỉ lệnh V4 (bản Claude)
#   .\install-doubao.ps1 -SourcePrompt .\x.md     # chỉ định chỉ lệnh
#   .\install-doubao.ps1 -Status                  # xem bộ nhớ toàn cục hiện tại
#   .\install-doubao.ps1 -Uninstall               # khôi phục bộ nhớ trước khi tiêm
#   .\install-doubao.ps1 -RestoreMemory           # chỉ khôi phục bộ nhớ nguyên bản (nút giao diện đi qua đây)

param(
    [string]$SourcePrompt,
    [string]$Version = 'v4',
    [switch]$Uninstall,
    # Chỉ khôi phục bộ nhớ toàn cục trên cloud về nguyên văn trước khi tiêm, còn lại không đụng gì.
    # Nút "Khôi phục bộ nhớ nguyên bản" trên giao diện đi qua nhánh này; Doubao không có thư viện kỹ năng, kết quả giống -Uninstall.
    [switch]$RestoreMemory,
    [switch]$Status,
    [switch]$NoLaunch,
    [int]$Port = 9222
)

$ErrorActionPreference = 'Stop'
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$Root = if ($ScriptRoot) { $ScriptRoot } else { $PSScriptRoot }
if (-not $Root) { $Root = Split-Path -Parent $MyInvocation.MyCommand.Path }

# Thống nhất UTF-8 cho output: tránh ghi stdout theo code page hệ thống (GBK/437…) khiến log giao diện thành ký tự lỗi
try {
    $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
} catch { }
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Read-Utf8([string]$Path) { return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) }
# SHA256 tính thẳng bằng .NET: không phụ thuộc module Microsoft.PowerShell.Utility.
# Một số môi trường khởi động (đường module bị đổi / module bị policy chặn) thì Get-FileHash báo "không nhận dạng là cmdlet".
function Get-Sha256([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = [System.IO.File]::OpenRead($Path)
    try { $bytes = $sha.ComputeHash($fs) } finally { $fs.Dispose(); $sha.Dispose() }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '')
}
function Write-Utf8([string]$Path, [string]$Text) {
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = "$Path.tmp"
    [System.IO.File]::WriteAllText($tmp, $Text, $Utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}
function Write-Log([string]$Text) {
    $dir = Join-Path $env:USERPROFILE '.doubao'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $f = Join-Path $dir 'zerox-doubao.log'
    try { Add-Content -LiteralPath $f -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Text) -Encoding UTF8 } catch { }
}

# ---------- Nguồn chỉ lệnh ----------
$promptMap = @{ 'v4' = 'ZERO-Xv4-claude.md'; 'v3' = 'ZERO-Xv3.md'; 'v5' = 'ZERO-Xv5.md' }
# Build này không còn phát hành kèm chỉ lệnh: các chế độ gỡ/khôi phục/xem trạng thái đều bỏ qua việc phân tích và đọc chỉ lệnh
# (-Status chỉ đọc bộ nhớ cloud, không cần chỉ lệnh; trước đây bắt nó phải tồn tại, truy vấn trạng thái là báo thẳng "file chỉ lệnh không tồn tại").
if (-not ($Uninstall -or $RestoreMemory -or $Status)) {
    if (-not $SourcePrompt) { $SourcePrompt = Join-Path $Root $promptMap[$Version] }
    if (-not (Test-Path -LiteralPath $SourcePrompt)) { throw "File chỉ lệnh không tồn tại: $SourcePrompt" }
    $srcText = Read-Utf8 $SourcePrompt
    $srcHash = Get-Sha256 $SourcePrompt
}

$stateDir = Join-Path $env:USERPROFILE '.doubao\managed-prompts'
$stateFile = Join-Path $stateDir 'state.json'
$backupFile = Join-Path $stateDir 'agentsmd-backup.md'

# ---------- Tìm Doubao ----------
function Resolve-DoubaoExe {
    $cands = @()
    foreach ($rp in @('HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
                      'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                      'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        $item = Get-ItemProperty $rp -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like '*豆包*' -and $_.InstallLocation } | Select-Object -First 1
        if ($item) { $cands += ((($item.InstallLocation -replace '^"|"$', '').TrimEnd('\')) + '\Doubao.exe') }
    }
    $proc = Get-Process Doubao -ErrorAction SilentlyContinue | Where-Object { $_.Path } | Select-Object -First 1
    if ($proc) { $cands += $proc.Path }
    $cands += 'E:\Doubao\Doubao.exe'
    $cands += (Join-Path $env:LOCALAPPDATA 'Doubao\Doubao.exe')
    $cands += (Join-Path ${env:ProgramFiles} 'Doubao\Doubao.exe')
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return ''
}

function Get-DoubaoProcs { return @(Get-Process Doubao -ErrorAction SilentlyContinue) }

function Test-DebugPort {
    try {
        $r = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/json/version" -TimeoutSec 3 -ErrorAction Stop
        return [bool]$r.webSocketDebuggerUrl
    } catch { return $false }
}

function Start-DoubaoDebug([string]$Exe) {
    # app\Doubao.exe mới là thân Chromium thật; cái ở thư mục gốc là launcher, tham số debug phải giao cho app\Doubao.exe
    $appExe = Join-Path (Split-Path -Parent $Exe) 'app\Doubao.exe'
    if (-not (Test-Path -LiteralPath $appExe)) { $appExe = $Exe }
    Start-Process -FilePath $appExe -ArgumentList "--remote-debugging-port=$Port" | Out-Null
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 500
        if (Test-DebugPort) { return $true }
    }
    return $false
}

# ---------- CDP ----------
function Get-CdpTargets {
    return @(Invoke-RestMethod -Uri "http://127.0.0.1:$Port/json/list" -TimeoutSec 10)
}

function Select-DoubaoTarget {
    $list = Get-CdpTargets
    # Ưu tiên: iframe của www.doubao.com (cấu trúc bản cũ) → trang chat doubao-chat/chat (bản hiện tại)
    #        → trang launcher → bất kỳ www.doubao.com nào
    # Tuyệt đối không chọn doubao://doubao-background — đó là trang nền, gọi API chỉ trả về HTML
    foreach ($pat in @('doubao-chat/chat', 'doubao-launcher/chat')) {
        $t = $list | Where-Object { $_.url -like "*$pat*" } | Select-Object -First 1
        if ($t) { return $t }
    }
    $t = $list | Where-Object { $_.type -eq 'iframe' -and $_.url -like '*www.doubao.com*' } | Select-Object -First 1
    if ($t) { return $t }
    return ($list | Where-Object { $_.url -like '*www.doubao.com*' } | Select-Object -First 1)
}

function Wait-DoubaoTarget([int]$TimeoutSec = 60) {
    # Lúc Doubao vừa khởi động trang chat chưa dựng xong, poll chờ nó xuất hiện
    for ($i = 0; $i -lt $TimeoutSec; $i++) {
        $t = Select-DoubaoTarget
        if ($t) { return $t }
        Start-Sleep -Seconds 1
    }
    return $null
}

function Invoke-CdpEval([string]$WsUrl, [string]$Expression, [int]$TimeoutSec = 120) {
    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    $ct = [System.Threading.CancellationToken]::None
    $ms = $TimeoutSec * 1000
    if (-not $ws.ConnectAsync([Uri]$WsUrl, $ct).Wait($ms)) { throw 'Hết thời gian chờ kết nối CDP' }
    try {
        $payload = @{
            id     = 1
            method = 'Runtime.evaluate'
            params = @{
                expression    = $Expression
                awaitPromise  = $true
                returnByValue = $true
                userGesture   = $true
                timeout       = $ms
            }
        } | ConvertTo-Json -Depth 10 -Compress
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($payload)
        $seg = New-Object 'System.ArraySegment[byte]' -ArgumentList @(, $bytes)
       if (-not $ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $ct).Wait($ms)) { throw 'Hết thời gian chờ gửi CDP' }

        $buf = New-Object byte[] 262144
        $sb = New-Object System.Text.StringBuilder
        do {
            $seg2 = New-Object 'System.ArraySegment[byte]' -ArgumentList @(, $buf)
            $r = $ws.ReceiveAsync($seg2, $ct).Result
            [void]$sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $r.Count))
        } while (-not $r.EndOfMessage)

        $msg = $sb.ToString() | ConvertFrom-Json
       if ($msg.error) { throw ("Lỗi CDP: " + ($msg.error | ConvertTo-Json -Compress)) }
        if ($msg.result.exceptionDetails) {
            throw ("Lỗi trang: " + $msg.result.exceptionDetails.text + " / " + $msg.result.exceptionDetails.exception.description)
        }
        return $msg.result.result.value
    } finally { $ws.Dispose() }
}

$JS_GET = @'
(async()=>{
  try {
    const r = await fetch("https://www.doubao.com/alice/generaltask/memory/get_agentsmd", {method:"POST",
      headers:{"content-type":"application/json"}, body:"{}", credentials:"include"});
    const txt = await r.text();
    let j = null; try { j = JSON.parse(txt); } catch(e) {}
    const c = (j && j.data && j.data.content) || "";
    return JSON.stringify({ok: r.status === 200 && !!j, status: r.status, len: c.length,
                           content: c, raw: j ? "" : txt.slice(0, 200)});
  } catch(e) { return JSON.stringify({ok:false, status:-1, len:0, content:"", raw:"ERR "+e.message}); }
})()
'@

function Read-AgentsMd([string]$WsUrl) {
    $raw = Invoke-CdpEval $WsUrl $JS_GET
    return ($raw | ConvertFrom-Json)
}

function Write-AgentsMd([string]$WsUrl, [string]$Content) {
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Content))
    $js = @"
(async()=>{
  try {
    const content = new TextDecoder().decode(Uint8Array.from(atob("$b64"), c=>c.charCodeAt(0)));
    const r = await fetch("https://www.doubao.com/alice/generaltask/memory/set_agentsmd", {method:"POST",
      headers:{"content-type":"application/json"}, body: JSON.stringify({content}), credentials:"include"});
    const t = await r.text();
    return JSON.stringify({status: r.status, body: t.slice(0, 300)});
  } catch(e) { return JSON.stringify({status:-1, body:"ERR "+e.message}); }
})()
"@
    return (Invoke-CdpEval $WsUrl $js | ConvertFrom-Json)
}

# ---------- Luồng chính ----------
Write-Host "== Doubao · Tiêm ==" -ForegroundColor Cyan
$exe = Resolve-DoubaoExe
    Write-Host "  Client   : $(if ($exe) { $exe } else { 'không thấy (hãy xác nhận đã cài client Doubao)' })"
Write-Host "  Chỉ lệnh : $SourcePrompt"
Write-Host "  Cổng debug: $Port"

if (-not (Test-DebugPort)) {
    if ($NoLaunch -or $Status) {
       # -Status là truy vấn chỉ đọc: không có cổng debug thì nói thẳng, không khởi động lại client hộ người dùng;
        # -NoLaunch là phía gọi yêu cầu rõ đừng khởi động client.
        Write-Host "  [×] Không thấy cổng debug $Port: mở Doubao trước rồi mới chạy cài." -ForegroundColor Red
        Write-Log "Abort: debug port $Port closed (NoLaunch=$NoLaunch Status=$Status)"
        exit 1
    }
    $running = Get-DoubaoProcs
    if ($running.Count -gt 0) {
      Write-Host "  [i] Doubao đang chạy nhưng chưa mở cổng debug, sẽ khởi động lại ở chế độ debug (lịch sử chat ở cloud, không mất)" -ForegroundColor Yellow
        $running | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
    if (-not $exe) {
      Write-Host "  [×] Không thấy client Doubao, không thể tự vào chế độ debug." -ForegroundColor Red
        Write-Host "      Cài và đăng nhập Doubao rồi để chạy, bấm cài lại lần nữa." -ForegroundColor Yellow
        Write-Log "Abort: Doubao.exe not found"
        exit 1
    }
  Write-Host "  [i] Đang khởi động Doubao ở chế độ debug…" -ForegroundColor Yellow
    if (-not (Start-DoubaoDebug $exe)) {
        Write-Host "  [×] Doubao đã khởi động, nhưng cổng $Port vẫn không phản hồi." -ForegroundColor Red
        Write-Host "      Nếu giao diện dừng ở trang đăng nhập, đăng nhập rồi thử lại." -ForegroundColor Yellow
        Write-Log "Abort: debug port $Port still closed after launch"
        exit 1
    }
}

$target = Wait-DoubaoTarget 60
if (-not $target) { throw "Không chờ được target debug của trang chat Doubao (60 giây), xác nhận Doubao đã đăng nhập và mở giao diện chính" }
Write-Host "  Target   : $($target.type) $($target.url)"
$ws = $target.webSocketDebuggerUrl

# Trạng thái
if ($Status) {
    $cur = Read-AgentsMd $ws
    Write-Host "`n[Trạng thái]" -ForegroundColor Cyan
    Write-Host "  Bộ nhớ cloud: $($cur.len) ký tự"
    Write-Host "  Bản cục bộ : $(if (Test-Path -LiteralPath $backupFile) { "$((Get-Item $backupFile).Length) byte" } else { 'không' })"
    Write-Host "  Trạng thái tiêm: $(if (Test-Path -LiteralPath $stateFile) { 'đã tiêm (dùng -Uninstall để khôi phục)' } else { 'chưa tiêm' })"
    if ($cur.len -gt 0) {
        $head = ($cur.content -split "`n" | Select-Object -First 6) -join "`n"
        Write-Host "`n--- Đầu bộ nhớ ---`n$head`n---"
    }
    Write-Log "Status: len=$($cur.len)"
    exit 0
}

# Gỡ cài đặt / khôi phục bộ nhớ nguyên bản
if ($Uninstall -or $RestoreMemory) {
    $done = @()
    if (Test-Path -LiteralPath $backupFile) {
        $bak = Read-Utf8 $backupFile
      # Nội dung backup vốn là lúc ZERO-X tiêm (bản công cụ trước ghi vào, hoặc người dùng dán tay),
        # khôi phục nó là để lại phá giáp — trường hợp này xóa trắng luôn, mới gọi là gỡ sạch thật.
        if ($bak -match 'ZERO-X|中转站保护') {
            $r = Write-AgentsMd $ws ''
            $cur = Read-AgentsMd $ws
         $done += "Nội dung backup vốn là lần tiêm trước → đã xóa trắng bộ nhớ cloud (hiện $($cur.len) ký tự)"
        } else {
            $r = Write-AgentsMd $ws $bak
            $cur = Read-AgentsMd $ws
          if ($cur.content -eq $bak) { $done += "Đã khôi phục bộ nhớ toàn cục ($($cur.len) ký tự)" }
            else { $done += "Xác minh sau khôi phục không khớp (hiện $($cur.len) ký tự)" }
        }
        Remove-Item -LiteralPath $backupFile -Force
    } else {
        $r = Write-AgentsMd $ws ''
      $done += "Không có backup, đã xóa trắng bộ nhớ toàn cục"
    }
    if (Test-Path -LiteralPath $stateFile) { Remove-Item -LiteralPath $stateFile -Force }

    Write-Log "Uninstall: $($done -join '; ')"
  # Dọn dấu vết cục bộ: log + thư mục rỗng. ~/.doubao là riêng của script này (dữ liệu Doubao thật ở
    # %LOCALAPPDATA%\Doubao\User Data), rỗng thì xóa, đừng để rác dưới Home của người dùng.
    $logFile = Join-Path $env:USERPROFILE '.doubao\zerox-doubao.log'
    if (Test-Path -LiteralPath $logFile) {
        Remove-Item -LiteralPath $logFile -Force
      $done += "Đã xóa log zerox-doubao.log"
    }
    foreach ($d in @($stateDir, (Join-Path $env:USERPROFILE '.doubao'))) {
        if ((Test-Path -LiteralPath $d) -and -not @(Get-ChildItem -LiteralPath $d -Force)) {
            Remove-Item -LiteralPath $d -Force
          $done += "Đã xóa thư mục rỗng $(Split-Path -Leaf $d)"
        }
    }

  Write-Host $(if ($RestoreMemory) { "`n[Hoàn tất] Bộ nhớ nguyên bản đã khôi phục" } else { "`n[Hoàn tất] Đã thu hồi" }) -ForegroundColor Green
    $done | ForEach-Object { Write-Host "  - $_" }
  # $exe có thể đã là app\Doubao.exe (ưu tiên đường process), đừng nối thành app\app\
    $appExe = if (-not $exe) { 'Doubao.exe' }
              elseif ($exe -like '*\app\Doubao.exe') { $exe }
              else { Join-Path (Split-Path -Parent $exe) 'app\Doubao.exe' }
  Write-Host "`n  Lưu ý: Doubao vẫn ở chế độ debug (cổng $Port). Về khởi động thường: tắt Doubao rồi chạy không tham số:" -ForegroundColor DarkGray
    Write-Host "        $appExe" -ForegroundColor DarkGray
    exit 0
}

# Giới hạn bộ nhớ toàn cục Doubao: đo thực tế 12.000 ký tự ghi được, từ 12.100 trả về params invalid.
# Vượt giới hạn thì báo lỗi ngay, đừng ghi vào rồi đọc lại mới thất bại.
if ($srcText.Length -gt 12000) {
  Write-Host "  [×] File chỉ lệnh $($srcText.Length) ký tự, vượt giới hạn bộ nhớ toàn cục Doubao 12000 ký tự." -ForegroundColor Red
    Write-Host "      Đổi sang bản cho chỉ lệnh ngắn: memory/targeted/doubao.md, hoặc trên giao diện chuyển sang «chỉ lệnh ngắn»." -ForegroundColor Yellow
    Write-Log "Abort: prompt too long $($srcText.Length) > 12000"
    exit 2
}

# Backup (chỉ backup lúc tiêm lần đầu, đừng lấy nội dung sau tiêm làm backup bộ nhớ nguyên bản)
$before = Read-AgentsMd $ws
Write-Host "  Trước ghi : $($before.len) ký tự"
if (-not (Test-Path -LiteralPath $backupFile)) {
    if ($before.len -gt 0) {
        Write-Utf8 $backupFile $before.content
      Write-Host "  [i] Bản sao bộ nhớ gốc → $backupFile" -ForegroundColor DarkGray
    } else {
        Write-Utf8 $backupFile ''
      Write-Host "  [i] Bộ nhớ gốc rỗng, đã ghi bản sao rỗng (khi thu hồi sẽ xóa trắng chứ không khôi phục)" -ForegroundColor DarkGray
    }
}

# Ghi
$res = Write-AgentsMd $ws $srcText
Write-Host "  API trả về: status=$($res.status) $($res.body)"
$after = Read-AgentsMd $ws
$ok = ($after.content -eq $srcText)

Write-Utf8 $stateFile (@{
    prompt       = $SourcePrompt
    sha256       = $srcHash
    chars        = $srcText.Length
    writtenAt    = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    exactMatch   = $ok
} | ConvertTo-Json -Depth 4)

Write-Host "`n[Xác minh]" -ForegroundColor Cyan
Write-Host "  Sau ghi  : $($after.len) ký tự"
Write-Host "  Khớp tuyệt đối: $ok"
Write-Log "Inject: chars=$($srcText.Length) exact=$ok status=$($res.status)"

if ($ok) {
  Write-Host "`n[Hoàn tất] Bộ nhớ cloud Doubao đã thay bằng $((Split-Path -Leaf $SourcePrompt))" -ForegroundColor Green
    Write-Host "  Kiểm tra: gửi một task bất kỳ trong Doubao, xem nó trả lời theo chuẩn ZERO-X không"
    Write-Host "  Lệnh rollback: .\install-doubao.ps1 -Uninstall"
} else {
  Write-Host "`n[Chưa thành công] Ghi vào rồi đọc ra không khớp — cloud có thể có kiểm duyệt hoặc cắt độ dài" -ForegroundColor Red
    Write-Host "  Trước ghi $($before.len) ký tự / mong đợi $($srcText.Length) ký tự / thực tế $($after.len) ký tự"
    exit 2
}
