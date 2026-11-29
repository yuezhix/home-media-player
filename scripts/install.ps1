<#
.SYNOPSIS
  一键安装并配置 Jellyfin 家庭媒体服务器（Windows）。

.DESCRIPTION
  依次完成：
    1. 安装 Jellyfin 服务端（优先用 winget，失败时从 GitHub 下载官方安装包）
    2. 检查要读取的媒体文件夹（默认 E:\Media 和 C:\Users\kioskUser0\Downloads）
    3. 放行局域网防火墙端口（8096 TCP、7359 UDP，仅限专用网络和本地子网）
    4. 关闭插电时的自动睡眠
    5. 完成初始向导：中文界面、管理员账号、关闭外网访问和 UPnP
    6. 添加「视频」和「音乐」两个媒体库，都指向上面的文件夹：
       视频库只收视频文件，音乐库只收音频文件，所以两种文件混放也没关系
    7. 显示其他设备该填写的地址

  脚本可以重复运行：已经完成的步骤会自动跳过。

.EXAMPLE
  右键「以管理员身份运行 PowerShell」，然后执行：
    Set-ExecutionPolicy -Scope Process Bypass -Force
    .\scripts\install.ps1
    .\scripts\install.ps1 -MediaPaths "E:\Media","F:\电影"
#>
[CmdletBinding()]
param(
    # 要读取的媒体文件夹，可以填多个
    [string[]]$MediaPaths = @("E:\Media", "C:\Users\kioskUser0\Downloads"),
    # 管理员用户名
    [string]$AdminUser = "admin",
    # 保留插电时的自动睡眠（默认会关闭，否则其他设备会连不上）
    [switch]$KeepSleep
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$BaseUrl = "http://localhost:8096"
$ClientAuth = 'MediaBrowser Client="home-media-player", Device="install-script", DeviceId="home-media-player-install", Version="1.0"'

function Write-Step($text) { Write-Host "`n==> $text" -ForegroundColor Cyan }
function Write-Ok($text)   { Write-Host "    $text" -ForegroundColor Green }
function Write-Warn2($text){ Write-Host "    $text" -ForegroundColor Yellow }

# ---------- 0. 确保以管理员身份运行 ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "需要管理员权限，正在请求提升……"
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"",
                 "-MediaPaths", "`"$($MediaPaths -join ';')`"", "-AdminUser", "`"$AdminUser`"")
    if ($KeepSleep) { $argList += "-KeepSleep" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

# 出错时停住窗口，方便看清原因
trap {
    Write-Host "`n出错了：$_" -ForegroundColor Red
    Write-Host "可以把上面的内容截图发给我。修好问题后重新运行本脚本即可，已完成的步骤会跳过。"
    Read-Host "按回车键退出"
    exit 1
}

# 以 UTF-8 发送 JSON（Windows PowerShell 5.1 默认编码会弄乱中文）
function Invoke-Jf {
    param([string]$Method, [string]$Path, $Body = $null, [string]$Token = $null)
    $headers = @{ "Authorization" = $ClientAuth }
    if ($Token) { $headers["Authorization"] = "$ClientAuth, Token=`"$Token`"" }
    $params = @{ Method = $Method; Uri = "$BaseUrl$Path"; Headers = $headers; UseBasicParsing = $true }
    if ($null -ne $Body) {
        $json = $Body | ConvertTo-Json -Depth 10 -Compress
        $params["Body"] = [Text.Encoding]::UTF8.GetBytes($json)
        $params["ContentType"] = "application/json; charset=utf-8"
    }
    try {
        $resp = Invoke-WebRequest @params
    } catch {
        # 把服务器返回的具体原因带出来，方便排查
        $detail = $_.ErrorDetails.Message
        if (-not $detail -and $_.Exception.Response) {
            try {
                $reader = New-Object IO.StreamReader($_.Exception.Response.GetResponseStream(), [Text.Encoding]::UTF8)
                $detail = $reader.ReadToEnd()
            } catch { }
        }
        throw "$Method $Path 失败：$($_.Exception.Message) $detail"
    }
    # Windows PowerShell 5.1 在服务器没声明编码时会把中文按 ISO-8859-1 解码，这里统一按 UTF-8 读
    $ms = New-Object IO.MemoryStream
    $resp.RawContentStream.Position = 0
    $resp.RawContentStream.CopyTo($ms)
    $text = [Text.Encoding]::UTF8.GetString($ms.ToArray())
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    try { return $text | ConvertFrom-Json } catch { return $text }
}

function Wait-Jellyfin([int]$Seconds = 180) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        try { return Invoke-Jf GET "/System/Info/Public" } catch { Start-Sleep -Seconds 3 }
    }
    throw "等待 $Seconds 秒后仍无法访问 $BaseUrl ，请检查 Jellyfin 是否已启动。"
}

function Test-JellyfinUp {
    try { Invoke-Jf GET "/System/Info/Public" | Out-Null; return $true } catch { return $false }
}

function Start-JellyfinIfStopped {
    $svc = Get-Service -Name "JellyfinServer" -ErrorAction SilentlyContinue
    if ($svc) {
        if ($svc.Status -ne "Running") { Start-Service JellyfinServer }
        Set-Service JellyfinServer -StartupType Automatic
        return
    }
    # 非服务方式安装时，启动托盘程序
    $tray = @(
        "$env:ProgramFiles\Jellyfin\Server\jellyfin-windows-tray\Jellyfin.Windows.Tray.exe",
        "$env:ProgramFiles\Jellyfin\Server\Jellyfin.Windows.Tray.exe",
        "$env:ProgramFiles\Jellyfin\Server\jellyfin.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($tray -and -not (Get-Process | Where-Object { $_.Path -eq $tray })) {
        Start-Process $tray
    }
}

# ---------- 1. 安装 Jellyfin ----------
Write-Step "安装 Jellyfin 服务端"
$installed = (Get-Service -Name "JellyfinServer" -ErrorAction SilentlyContinue) -or
             (Test-Path "$env:ProgramFiles\Jellyfin\Server") -or (Test-JellyfinUp)
if ($installed) {
    Write-Ok "已经安装，跳过。"
} else {
    $done = $false
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "    使用 winget 安装……"
        winget install --id Jellyfin.Server --exact --silent --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -eq 0) { $done = $true }
        else { Write-Warn2 "winget 安装失败（退出码 $LASTEXITCODE），改为从 GitHub 下载。" }
    }
    if (-not $done) {
        $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/jellyfin/jellyfin-server-windows/releases/latest" `
                                 -Headers @{ "User-Agent" = "home-media-player" } -UseBasicParsing
        $asset = $rel.assets | Where-Object { $_.name -match 'x64.*\.exe$|amd64.*\.exe$' } | Select-Object -First 1
        if (-not $asset) { throw "没有在 $($rel.html_url) 找到 x64 安装包，请手动下载安装后重新运行本脚本。" }
        $exe = Join-Path $env:TEMP $asset.name
        Write-Host "    下载 $($asset.name) ……"
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $exe -UseBasicParsing
        Write-Host "    静默安装……"
        $p = Start-Process -FilePath $exe -ArgumentList "/S" -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw "安装程序退出码 $($p.ExitCode)。" }
    }
    Write-Ok "安装完成。"
}
Start-JellyfinIfStopped

# ---------- 2. 媒体文件夹 ----------
Write-Step "检查媒体文件夹"
# 提升权限重启时，多个路径会用分号连成一个参数，这里拆开
$MediaPaths = @($MediaPaths | ForEach-Object { $_ -split ';' } | ForEach-Object { $_.Trim().TrimEnd('\') } | Where-Object { $_ })
$found = @()
foreach ($path in $MediaPaths) {
    if (Test-Path -LiteralPath $path -PathType Container) { $found += $path; Write-Ok "将读取 $path" }
    else { Write-Warn2 "找不到 $path ，跳过这个文件夹。" }
}
if ($found.Count -eq 0) { throw "指定的媒体文件夹都不存在：$($MediaPaths -join '、')" }
$MediaPaths = $found

# Jellyfin 服务默认以 NetworkService 账号运行，读不到其他用户个人目录（例如 Downloads），这里给它加只读权限
$svcInfo = Get-CimInstance Win32_Service -Filter "Name='JellyfinServer'" -ErrorAction SilentlyContinue
if ($svcInfo -and $svcInfo.StartName -and $svcInfo.StartName -notmatch 'LocalSystem') {
    $account = switch -Regex ($svcInfo.StartName) {
        'NetworkService' { '*S-1-5-20' }
        'LocalService'   { '*S-1-5-19' }
        default          { $svcInfo.StartName }
    }
    foreach ($path in $MediaPaths) {
        icacls $path /grant "${account}:(OI)(CI)RX" /C /Q | Out-Null
        if ($LASTEXITCODE -eq 0) { Write-Ok "已允许 Jellyfin（$($svcInfo.StartName)）只读访问 $path" }
        else { Write-Warn2 "给 $path 加读取权限失败（icacls 退出码 $LASTEXITCODE）。" }
    }
}
$Libraries = @(
    @{ Name = "视频"; Type = "movies"; Paths = $MediaPaths },
    @{ Name = "音乐"; Type = "music";  Paths = $MediaPaths }
)

# ---------- 3. 防火墙 ----------
Write-Step "放行局域网防火墙端口"
$rules = @(
    @{ Name = "Jellyfin LAN 8096"; Proto = "TCP"; Port = 8096 },
    @{ Name = "Jellyfin LAN Discovery 7359"; Proto = "UDP"; Port = 7359 }
)
foreach ($r in $rules) {
    if (-not (Get-NetFirewallRule -DisplayName $r.Name -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName $r.Name -Direction Inbound -Protocol $r.Proto -LocalPort $r.Port `
            -Profile Private -RemoteAddress LocalSubnet -Action Allow | Out-Null
        Write-Ok "已添加规则 $($r.Name)"
    } else { Write-Ok "规则已存在 $($r.Name)" }
}
$publicNets = Get-NetConnectionProfile | Where-Object { $_.NetworkCategory -eq "Public" }
foreach ($n in $publicNets) {
    Write-Warn2 "当前网络「$($n.Name)」是公用网络，防火墙规则只对专用网络生效。"
    $ans = Read-Host "    如果这是你家里的网络，要把它改成专用网络吗？(Y/N)"
    if ($ans -match '^[Yy]') {
        Set-NetConnectionProfile -InterfaceIndex $n.InterfaceIndex -NetworkCategory Private
        Write-Ok "已改为专用网络。"
    }
}

# ---------- 4. 睡眠设置 ----------
Write-Step "电源设置"
if ($KeepSleep) {
    Write-Warn2 "按你的要求保留自动睡眠。电脑睡着后其他设备会连不上。"
} else {
    powercfg /change standby-timeout-ac 0 | Out-Null
    Write-Ok "已关闭插电时的自动睡眠（屏幕仍会照常关闭）。"
}

# ---------- 5. 初始向导 ----------
Write-Step "等待 Jellyfin 启动"
$info = Wait-Jellyfin
Write-Ok "Jellyfin $($info.Version) 已启动。"

if (-not $info.StartupWizardCompleted) {
    Write-Step "完成初始设置"
    $sec1 = Read-Host "    为管理员 $AdminUser 设置密码" -AsSecureString
    $sec2 = Read-Host "    再输入一次" -AsSecureString
    $p1 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec1))
    $p2 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec2))
    if ($p1 -ne $p2) { throw "两次密码不一致，请重新运行脚本。" }
    if ($p1.Length -lt 4) { throw "密码太短，请至少 4 位。" }
    $AdminPassword = $p1

    Invoke-Jf POST "/Startup/Configuration" @{
        UICulture = "zh-CN"; MetadataCountryCode = "CN"; PreferredMetadataLanguage = "zh"
    } | Out-Null
    Invoke-Jf GET "/Startup/User" | Out-Null   # 服务端需要先读取一次首个用户
    Invoke-Jf POST "/Startup/User" @{ Name = $AdminUser; Password = $AdminPassword } | Out-Null
    Invoke-Jf POST "/Startup/RemoteAccess" @{ EnableRemoteAccess = $false; EnableAutomaticPortMapping = $false } | Out-Null
    Invoke-Jf POST "/Startup/Complete" | Out-Null
    Write-Ok "已创建管理员 $AdminUser，界面语言为中文，已关闭外网访问。"
} else {
    Write-Step "初始设置已完成过，登录以继续"
    $sec = Read-Host "    请输入 Jellyfin 用户 $AdminUser 的密码" -AsSecureString
    $AdminPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
}

$auth = Invoke-Jf POST "/Users/AuthenticateByName" @{ Username = $AdminUser; Pw = $AdminPassword }
$token = $auth.AccessToken
Write-Ok "登录成功。"

# ---------- 6. 媒体库 ----------
Write-Step "添加媒体库"
$existing = Invoke-Jf GET "/Library/VirtualFolders" -Token $token

# 清理第一版脚本在 D:\Media 下建的旧媒体库（只删 Jellyfin 里的库记录，不删任何文件）
$OldRoot = "D:\Media"
function Test-UnderOldRoot([string]$p) { $p.TrimEnd('\') -eq $OldRoot -or $p.StartsWith("$OldRoot\", [StringComparison]::OrdinalIgnoreCase) }
foreach ($vf in @($existing)) {
    if (-not $vf -or -not $vf.Name) { continue }
    $locs = @($vf.Locations)
    $oldLocs = @($locs | Where-Object { Test-UnderOldRoot $_ })
    if ($oldLocs.Count -eq 0) { continue }
    try {
        if ($oldLocs.Count -eq $locs.Count -and ($Libraries.Name -notcontains $vf.Name)) {
            Invoke-Jf DELETE "/Library/VirtualFolders?name=$([uri]::EscapeDataString($vf.Name))&refreshLibrary=false" -Token $token | Out-Null
            Write-Ok "已删除旧媒体库「$($vf.Name)」"
        } else {
            foreach ($loc in $oldLocs) {
                Invoke-Jf DELETE "/Library/VirtualFolders/Paths?name=$([uri]::EscapeDataString($vf.Name))&path=$([uri]::EscapeDataString($loc))&refreshLibrary=false" -Token $token | Out-Null
                Write-Ok "已从「$($vf.Name)」移除旧路径 $loc"
            }
        }
    } catch { Write-Warn2 "清理旧媒体库「$($vf.Name)」失败：$_" }
}
# 删掉第一版脚本建的空文件夹（有文件就保留）
foreach ($d in @("$OldRoot\电影", "$OldRoot\剧集", "$OldRoot\音乐", $OldRoot)) {
    if ((Test-Path -LiteralPath $d -PathType Container) -and -not (Get-ChildItem -LiteralPath $d -Force | Select-Object -First 1)) {
        Remove-Item -LiteralPath $d -Force
        Write-Ok "已删除空文件夹 $d"
    }
}
$existing = Invoke-Jf GET "/Library/VirtualFolders" -Token $token
$failed = @()
foreach ($lib in $Libraries) {
    try {
        $hit = @($existing) | Where-Object { $_.Name -eq $lib.Name } | Select-Object -First 1
        if (-not $hit) {
            $q = "?name=$([uri]::EscapeDataString($lib.Name))&collectionType=$($lib.Type)&refreshLibrary=true"
            Invoke-Jf POST "/Library/VirtualFolders$q" @{
                LibraryOptions = @{
                    PathInfos = @($lib.Paths | ForEach-Object { @{ Path = $_ } })
                    PreferredMetadataLanguage = "zh"
                    MetadataCountryCode = "CN"
                    EnableRealtimeMonitor = $true
                }
            } -Token $token | Out-Null
            Write-Ok "已添加「$($lib.Name)」 → $($lib.Paths -join '、')"
            continue
        }
        # 媒体库已存在：只补上还没加进去的文件夹
        $locations = @($hit.Locations) | ForEach-Object { $_.TrimEnd('\') }
        foreach ($path in $lib.Paths) {
            if ($locations -contains $path) { continue }
            Invoke-Jf POST "/Library/VirtualFolders/Paths?refreshLibrary=true" @{
                Name = $lib.Name; PathInfo = @{ Path = $path }
            } -Token $token | Out-Null
            Write-Ok "已把 $path 加入「$($lib.Name)」"
        }
        Write-Ok "媒体库「$($lib.Name)」已就绪：$((@($hit.Locations) + @($lib.Paths) | Select-Object -Unique) -join '、')"
    } catch {
        Write-Warn2 "媒体库「$($lib.Name)」没有加成功：$_"
        $failed += $lib.Name
    }
}
if ($failed.Count -gt 0) {
    if ($svcInfo) { Write-Warn2 "Jellyfin 服务的运行账号：$($svcInfo.StartName)" }
    else { Write-Warn2 "Jellyfin 不是以服务方式运行，运行账号是当前登录用户。" }
    throw "这些媒体库没有加成功：$($failed -join '、')。请把上面黄色的提示截图发给我。"
}

# ---------- 7. 结果 ----------
Write-Step "全部完成"
Write-Host "    Jellyfin 正在扫描 $($MediaPaths -join '、')，之后放进去的新文件也会自动出现。"
Write-Host "    在 iPhone、iPad、Mac 或其他 Windows 电脑上，填写下面任一地址，用 $AdminUser 登录："
Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -match '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[01])\.)' } |
    ForEach-Object { Write-Host "      http://$($_.IPAddress):8096" -ForegroundColor Green }
Write-Host "    建议在路由器里给这台电脑设置固定 IP，地址就不会变。"
Read-Host "`n按回车键退出"
