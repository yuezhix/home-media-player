<#
.SYNOPSIS
  把媒体文件夹设成家庭局域网内的共享（SMB），让各设备用 VLC 像文件夹一样浏览播放。

.DESCRIPTION
  依次完成：
    1. 创建专用账号（默认 media），不会出现在登录界面
    2. 给媒体文件夹加该账号的读写权限（加 -ReadOnly 则只读）
    3. 创建共享（共享名默认用文件夹名，例如 Media、Downloads）
    4. 只在专用网络（家里的局域网）上放行文件共享，并且只允许本地子网访问
    5. 显示 VLC 里要填写的地址和账号

  默认可读可写：各设备可以播放、上传、重命名和删除文件。加 -ReadOnly 则只能看和播放。
  脚本可以重复运行。

.EXAMPLE
    .\scripts\share.ps1
    .\scripts\share.ps1 -MediaPaths "E:\Media","F:\电影" -ShareUser "media"
#>
[CmdletBinding()]
param(
    [string[]]$MediaPaths = @("E:\Media", "C:\Users\kioskUser0\Downloads"),
    # 各设备登录共享时使用的账号
    [string]$ShareUser = "media",
    # 只读共享（默认可读可写）
    [switch]$ReadOnly,
    # 被一键安装脚本调用时不在结尾暂停
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.Encoding]::UTF8

function Write-Step($text) { Write-Host "`n==> $text" -ForegroundColor Cyan }
function Write-Ok($text)   { Write-Host "    $text" -ForegroundColor Green }
function Write-Warn2($text){ Write-Host "    $text" -ForegroundColor Yellow }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "需要管理员权限，正在请求提升……"
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"",
                 "-MediaPaths", "`"$($MediaPaths -join ';')`"", "-ShareUser", "`"$ShareUser`"")
    if ($ReadOnly) { $argList += "-ReadOnly" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

trap {
    Write-Host "`n出错了：$_" -ForegroundColor Red
    Write-Host "可以把上面的内容截图发给我。修好问题后重新运行本脚本即可。"
    if (-not $NoPause) { Read-Host "按回车键退出" }
    exit 1
}

# ---------- 文件夹 ----------
Write-Step "检查要共享的文件夹"
$MediaPaths = @($MediaPaths | ForEach-Object { $_ -split ';' } | ForEach-Object { $_.Trim().TrimEnd('\') } | Where-Object { $_ })
$folders = @()
foreach ($p in $MediaPaths) {
    if (Test-Path -LiteralPath $p -PathType Container) { $folders += $p; Write-Ok "将共享 $p" }
    else { Write-Warn2 "找不到 $p ，跳过。" }
}
if ($folders.Count -eq 0) { throw "没有可以共享的文件夹。" }

# ---------- 专用账号 ----------
Write-Step "准备共享账号 $ShareUser"
$user = Get-LocalUser -Name $ShareUser -ErrorAction SilentlyContinue
$askPassword = $true
if ($user) {
    $ans = Read-Host "    账号 $ShareUser 已存在。要重新设置它的密码吗？(Y/N)"
    $askPassword = $ans -match '^[Yy]'
}
if ($askPassword) {
    $s1 = Read-Host "    为 $ShareUser 设置密码（各设备连接共享时要输入）" -AsSecureString
    $s2 = Read-Host "    再输入一次" -AsSecureString
    $p1 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s1))
    $p2 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s2))
    if ($p1 -ne $p2) { throw "两次密码不一致。" }
    if ($p1.Length -lt 4) { throw "密码太短，请至少 4 位。Windows 不允许空密码的账号通过网络访问共享。" }
    if ($user) {
        Set-LocalUser -Name $ShareUser -Password $s1 -PasswordNeverExpires $true
        Write-Ok "已更新密码。"
    } else {
        New-LocalUser -Name $ShareUser -Password $s1 -FullName "媒体共享" `
            -Description "家庭局域网媒体共享专用" -PasswordNeverExpires -UserMayNotChangePassword | Out-Null
        Write-Ok "已创建账号 $ShareUser。"
    }
}
Enable-LocalUser -Name $ShareUser
# 不在 Windows 登录界面显示这个账号
$hideKey = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList"
if (-not (Test-Path $hideKey)) { New-Item -Path $hideKey -Force | Out-Null }
New-ItemProperty -Path $hideKey -Name $ShareUser -Value 0 -PropertyType DWord -Force | Out-Null
Write-Ok "该账号不会出现在登录界面。"

# ---------- 文件夹权限 ----------
if ($ReadOnly) { $ntfsRight = "RX"; $smbRight = "Read"; $modeText = "只读" }
else { $ntfsRight = "M"; $smbRight = "Change"; $modeText = "可读可写" }
Write-Step "给 $ShareUser 加${modeText}权限"
foreach ($p in $folders) {
    icacls $p /grant:r "${env:COMPUTERNAME}\${ShareUser}:(OI)(CI)$ntfsRight" /C /Q | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Ok "$modeText：$p" } else { Write-Warn2 "给 $p 加权限失败（icacls 退出码 $LASTEXITCODE）。" }
}

# ---------- 共享 ----------
Write-Step "创建${modeText}共享"
Set-Service -Name LanmanServer -StartupType Automatic
Start-Service -Name LanmanServer
$shares = @()
$used = @{}
foreach ($p in $folders) {
    $existing = Get-SmbShare -ErrorAction SilentlyContinue | Where-Object { $_.Path.TrimEnd('\') -eq $p -and -not $_.Special }
    if ($existing) {
        $name = $existing[0].Name
        Grant-SmbShareAccess -Name $name -AccountName "${env:COMPUTERNAME}\$ShareUser" -AccessRight $smbRight -Force | Out-Null
        Write-Ok "已存在共享 $name → $p"
    } else {
        $base = (Split-Path $p -Leaf) -replace '[\\/:*?"<>|\[\]+=;,]', ''
        if (-not $base) { $base = "Media" }
        $name = $base; $i = 2
        while ($used.ContainsKey($name) -or (Get-SmbShare -Name $name -ErrorAction SilentlyContinue)) { $name = "$base$i"; $i++ }
        $shareArgs = @{ Name = $name; Path = $p; Description = "家庭媒体（$modeText）"; FolderEnumerationMode = "AccessBased" }
        if ($ReadOnly) { $shareArgs["ReadAccess"] = "${env:COMPUTERNAME}\$ShareUser" }
        else { $shareArgs["ChangeAccess"] = "${env:COMPUTERNAME}\$ShareUser" }
        New-SmbShare @shareArgs | Out-Null
        Write-Ok "已创建共享 $name → $p"
    }
    $used[$name] = $true
    $shares += $name
}

# ---------- 防火墙 ----------
Write-Step "只在家庭局域网放行文件共享"
# 「文件和打印机共享」规则组，用资源编号表示，中英文系统通用
$group = "@FirewallAPI.dll,-28502"
$rules = Get-NetFirewallRule -Group $group -ErrorAction SilentlyContinue | Where-Object { $_.Direction -eq "Inbound" }
foreach ($r in $rules) {
    if ($r.Profile -match 'Private') {
        Set-NetFirewallRule -Name $r.Name -RemoteAddress LocalSubnet
        Enable-NetFirewallRule -Name $r.Name
    }
}
Write-Ok "已在专用网络上开放文件共享，只允许同一局域网的设备访问。"
$publicNets = Get-NetConnectionProfile | Where-Object { $_.NetworkCategory -eq "Public" }
foreach ($n in $publicNets) {
    Write-Warn2 "当前网络「$($n.Name)」是公用网络，共享在这个网络上不可用。"
    $ans = Read-Host "    如果这是你家里的网络，要把它改成专用网络吗？(Y/N)"
    if ($ans -match '^[Yy]') { Set-NetConnectionProfile -InterfaceIndex $n.InterfaceIndex -NetworkCategory Private; Write-Ok "已改为专用网络。" }
}

# ---------- 结果 ----------
Write-Step "共享已就绪"
$ips = @(Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -match '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[01])\.)' } |
    Select-Object -ExpandProperty IPAddress)
Write-Host "    在 VLC 里连接时填写："
foreach ($ip in $ips) { Write-Host "      服务器：$ip" -ForegroundColor Green }
Write-Host "      用户名：$ShareUser" -ForegroundColor Green
Write-Host "      密码：刚才设置的密码" -ForegroundColor Green
Write-Host "      共享文件夹：$($shares -join '、')" -ForegroundColor Green
if ($ips) { Write-Host "    在其他 Windows 电脑上，也可以在资源管理器地址栏输入 \\$($ips[0])" }
if (-not $NoPause) { Read-Host "`n按回车键退出" }
exit 0
