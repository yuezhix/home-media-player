<#
.SYNOPSIS
  诊断其他设备为什么连不上共享。只读取信息，不修改任何设置。
  结果会显示在窗口里，同时保存到桌面上的「共享诊断.txt」，把这个文件发给我即可。
#>
[CmdletBinding()]
param([string]$ShareUser = "media")

[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = "Continue"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "-ShareUser", "`"$ShareUser`"")
    exit
}

$out = New-Object System.Collections.Generic.List[string]
function Say([string]$t) { $out.Add($t); Write-Host $t }
function Section([string]$t) { Say ""; Say "== $t ==" }

Section "基本信息"
Say "时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
Say "电脑名：$env:COMPUTERNAME"
$os = Get-CimInstance Win32_OperatingSystem
Say "系统：$($os.Caption) $($os.Version)"
Say "上次开机：$($os.LastBootUpTime)"

Section "IP 地址"
Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -ne '127.0.0.1' } | ForEach-Object {
    Say ("{0,-16} 网卡：{1}  来源：{2}" -f $_.IPAddress, $_.InterfaceAlias, $_.PrefixOrigin)
}

Section "网络类型（文件共享只在「Private/专用」网络上开放）"
Get-NetConnectionProfile | ForEach-Object { Say ("{0}  网卡：{1}  类型：{2}" -f $_.Name, $_.InterfaceAlias, $_.NetworkCategory) }

Section "VPN / Tailscale"
$ts = Get-Service -Name Tailscale -ErrorAction SilentlyContinue
if ($ts) { Say "Tailscale 服务：$($ts.Status)" } else { Say "没有安装 Tailscale" }
Get-NetAdapter | Where-Object { $_.InterfaceDescription -match 'VPN|TAP|WireGuard|Tailscale|TUN' } | ForEach-Object {
    Say ("虚拟网卡：{0}（{1}） 状态：{2}" -f $_.Name, $_.InterfaceDescription, $_.Status)
}

Section "电源"
$standby = (powercfg /query SCHEME_CURRENT SUB_SLEEP STANDBYIDLE) -join "`n"
if ($standby -match '当前交流电源设置索引:\s*0x([0-9a-f]+)|Current AC Power Setting Index:\s*0x([0-9a-f]+)') {
    $v = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
    Say "插电自动睡眠：$(if ([Convert]::ToInt32($v,16) -eq 0) { '已关闭' } else { "$([Convert]::ToInt32($v,16)/60) 分钟后睡眠" })"
}
$battery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
if ($battery) { Say "电池：$($battery.EstimatedChargeRemaining)%  （用电池时仍可能睡眠）" }

Section "文件共享服务"
foreach ($n in "LanmanServer", "LanmanWorkstation") {
    $s = Get-Service -Name $n -ErrorAction SilentlyContinue
    Say "$n：$($s.Status)  启动类型：$($s.StartType)"
}
$listen = Get-NetTCPConnection -LocalPort 445 -State Listen -ErrorAction SilentlyContinue
Say "445 端口监听：$(if ($listen) { '是' } else { '否' })"
$cfg = Get-SmbServerConfiguration
Say "SMB2/3 启用：$($cfg.EnableSMB2Protocol)  要求签名：$($cfg.RequireSecuritySignature)  要求加密：$($cfg.EncryptData)"

Section "共享"
Get-SmbShare | Where-Object { -not $_.Special } | ForEach-Object {
    $sh = $_
    Say ("{0} → {1}  路径存在：{2}" -f $sh.Name, $sh.Path, (Test-Path -LiteralPath $sh.Path))
    Get-SmbShareAccess -Name $sh.Name | ForEach-Object { Say ("    {0}：{1} {2}" -f $_.AccountName, $_.AccessControlType, $_.AccessRight) }
}

Section "账号 $ShareUser"
$u = Get-LocalUser -Name $ShareUser -ErrorAction SilentlyContinue
if ($u) {
    Say "存在：是  启用：$($u.Enabled)  密码过期时间：$($u.PasswordExpires)  上次登录：$($u.LastLogon)"
} else { Say "账号不存在" }

Section "防火墙：文件和打印机共享（入站，445 端口相关）"
Get-NetFirewallRule -Group "@FirewallAPI.dll,-28502" -Direction Inbound -ErrorAction SilentlyContinue | ForEach-Object {
    $r = $_
    $port = $r | Get-NetFirewallPortFilter
    if ($port.LocalPort -notcontains "445" -and $port.LocalPort -notcontains "139") { return }
    $addr = ($r | Get-NetFirewallAddressFilter).RemoteAddress -join ","
    Say ("{0}  启用：{1}  配置文件：{2}  远程地址：{3}" -f $r.DisplayName, $r.Enabled, $r.Profile, $addr)
}
$fwp = Get-NetFirewallProfile | ForEach-Object { "$($_.Name)=$($_.Enabled)" }
Say "防火墙开关：$($fwp -join '  ')"

Section "最近的共享登录失败（最多 5 条）"
try {
    Get-WinEvent -FilterHashtable @{ LogName = "Security"; Id = 4625; StartTime = (Get-Date).AddHours(-2) } -MaxEvents 5 -ErrorAction Stop | ForEach-Object {
        $x = [xml]$_.ToXml()
        $d = @{}; $x.Event.EventData.Data | ForEach-Object { $d[$_.Name] = $_.'#text' }
        Say ("{0}  用户：{1}  来源：{2}  原因代码：{3}" -f $_.TimeCreated, $d.TargetUserName, $d.IpAddress, $d.SubStatus)
    }
} catch { Say "最近两小时没有登录失败记录" }

Section "最近的 SMB 连接"
Get-SmbSession -ErrorAction SilentlyContinue | ForEach-Object {
    Say ("{0}  用户：{1}  协议：{2}  已打开文件：{3}  连接秒数：{4}" -f $_.ClientComputerName, $_.ClientUserName, $_.Dialect, $_.NumOpens, $_.SecondsExists)
}
Get-SmbOpenFile -ErrorAction SilentlyContinue | Select-Object -First 10 | ForEach-Object {
    Say ("    打开：{0}  用户：{1}" -f $_.Path, $_.ClientUserName)
}

Section "SMB 服务端最近 30 分钟的警告和错误"
$since = (Get-Date).AddMinutes(-30)
foreach ($log in "Microsoft-Windows-SMBServer/Operational", "Microsoft-Windows-SMBServer/Security", "Microsoft-Windows-SMBServer/Connectivity") {
    try {
        Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $since; Level = 1, 2, 3 } -MaxEvents 8 -ErrorAction Stop | ForEach-Object {
            $msg = ($_.Message -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 6) -join " | "
            Say ("[{0}] {1} 事件 {2}：{3}" -f ($log -replace '.*/', ''), $_.TimeCreated.ToString("HH:mm:ss"), $_.Id, $msg)
        }
    } catch { Say "[$($log -replace '.*/', '')] 没有记录" }
}

Section "本机自测：用 media 账号访问自己的共享"
Write-Host "    下面会让你输入 media 的密码，用来在这台电脑上模拟一次手机的连接。直接回车可跳过。" -ForegroundColor Yellow
$sec = Read-Host "    media 的密码" -AsSecureString
if ($sec.Length -gt 0) {
    $cred = New-Object Management.Automation.PSCredential("$env:COMPUTERNAME\$ShareUser", $sec)
    $ip = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -match '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[01])\.)' } | Select-Object -First 1).IPAddress
    foreach ($share in (Get-SmbShare | Where-Object { -not $_.Special }).Name) {
        $root = "\\$ip\$share"
        try {
            New-PSDrive -Name "DiagTest" -PSProvider FileSystem -Root $root -Credential $cred -ErrorAction Stop | Out-Null
            $n = @(Get-ChildItem "DiagTest:\" -ErrorAction Stop).Count
            Say "$root ：能打开，看到 $n 个项目"
        } catch {
            Say "$root ：打开失败：$($_.Exception.Message)"
        } finally {
            Remove-PSDrive -Name "DiagTest" -ErrorAction SilentlyContinue
        }
    }
} else { Say "跳过本机自测" }

$file = Join-Path ([Environment]::GetFolderPath("Desktop")) "共享诊断.txt"
$out | Out-File -FilePath $file -Encoding UTF8
Write-Host "`n结果已保存到 $file ，把这个文件或这个窗口的截图发给我就行。" -ForegroundColor Green
Read-Host "按回车键退出"
