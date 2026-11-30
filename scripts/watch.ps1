<#
.SYNOPSIS
  边连边看：你在手机上连接共享的同时，记录电脑实际收到了什么。
  会临时打开防火墙的「记录被拦截的连接」，结束后恢复原设置。不修改其他任何设置。
  结果显示在窗口里，同时保存到桌面的「连接监视.txt」。
#>
[CmdletBinding()]
param(
    [string]$PhoneIp = "192.168.0.160",
    [int]$Seconds = 45
)

[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = "Continue"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "-PhoneIp", $PhoneIp, "-Seconds", $Seconds)
    exit
}

$out = New-Object System.Collections.Generic.List[string]
function Say([string]$t) { $out.Add($t); Write-Host $t }
function Section([string]$t) { Say ""; Say "== $t ==" }

$ans = Read-Host "手机的 IP 是 $PhoneIp 吗？是就直接回车，不是就输入手机的 IP"
if ($ans.Trim()) { $PhoneIp = $ans.Trim() }

Section "连接前：电脑能不能找到手机"
$ping = Test-Connection -ComputerName $PhoneIp -Count 2 -Quiet -ErrorAction SilentlyContinue
Say "ping $PhoneIp ：$(if ($ping) { '通' } else { '不通（iPhone 锁屏时常常不回应 ping，仅供参考）' })"
Get-NetNeighbor -IPAddress $PhoneIp -ErrorAction SilentlyContinue | ForEach-Object { Say "ARP：$($_.LinkLayerAddress)  状态：$($_.State)  网卡：$($_.InterfaceAlias)" }

# 临时打开拦截日志
$profiles = Get-NetFirewallProfile -Profile Private, Public
$saved = $profiles | ForEach-Object { [pscustomobject]@{ Name = $_.Name; LogBlocked = $_.LogBlocked } }
Set-NetFirewallProfile -Profile Private, Public -LogBlocked True
$logFiles = @($profiles | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.LogFileName) } | Select-Object -Unique)
$start = Get-Date

try {
    Write-Host ""
    Write-Host "现在请在 iPhone 的 VLC 里连接共享，等它转圈退回。我会监视 $Seconds 秒……" -ForegroundColor Yellow
    $seen = @{}
    $deadline = $start.AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        Get-NetTCPConnection -RemoteAddress $PhoneIp -ErrorAction SilentlyContinue | ForEach-Object {
            $key = "$($_.LocalPort)-$($_.RemotePort)-$($_.State)"
            if (-not $seen.ContainsKey($key)) {
                $seen[$key] = $true
                Say ("{0}  TCP 本机端口 {1} ← 手机端口 {2}  状态 {3}" -f (Get-Date).ToString("HH:mm:ss.f"), $_.LocalPort, $_.RemotePort, $_.State)
            }
        }
        Start-Sleep -Milliseconds 300
    }
    Section "监视期间手机发来的 TCP 连接"
    if ($seen.Count -eq 0) { Say "没有看到任何来自 $PhoneIp 的 TCP 连接" }

    Section "监视期间防火墙拦截的来自手机的数据包"
    $blocked = 0
    foreach ($f in $logFiles) {
        if (-not (Test-Path $f)) { Say "日志文件不存在：$f"; continue }
        Get-Content $f -Tail 3000 | Where-Object { $_ -match " $([regex]::Escape($PhoneIp)) " -and $_ -match 'DROP' } | ForEach-Object {
            $p = $_ -split ' '
            # 格式：date time action protocol src-ip dst-ip src-port dst-port ...
            try { $t = [datetime]::Parse("$($p[0]) $($p[1])") } catch { $t = $start }
            if ($t -ge $start.AddSeconds(-2)) { $blocked++; if ($blocked -le 15) { Say $_ } }
        }
    }
    Say "共拦截 $blocked 条"

    Section "监视期间文件共享服务的记录"
    foreach ($log in "Microsoft-Windows-SMBServer/Security", "Microsoft-Windows-SMBServer/Operational", "Microsoft-Windows-SMBServer/Connectivity") {
        try {
            Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = $start } -MaxEvents 10 -ErrorAction Stop | ForEach-Object {
                $msg = ($_.Message -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 6) -join " | "
                Say ("[{0}] {1} 事件 {2}：{3}" -f ($log -replace '.*/', ''), $_.TimeCreated.ToString("HH:mm:ss"), $_.Id, $msg)
            }
        } catch { Say "[$($log -replace '.*/', '')] 没有记录" }
    }
    try {
        Get-WinEvent -FilterHashtable @{ LogName = "Security"; Id = 4624, 4625; StartTime = $start } -MaxEvents 10 -ErrorAction Stop | ForEach-Object {
            $x = [xml]$_.ToXml(); $d = @{}; $x.Event.EventData.Data | ForEach-Object { $d[$_.Name] = $_.'#text' }
            if ($d.IpAddress -eq $PhoneIp) { Say ("{0} 登录{1}  用户：{2}  原因代码：{3}" -f $_.TimeCreated.ToString("HH:mm:ss"), $(if ($_.Id -eq 4624) { '成功' } else { '失败' }), $d.TargetUserName, $d.SubStatus) }
        }
    } catch { }
    Get-SmbSession -ErrorAction SilentlyContinue | ForEach-Object { Say ("当前 SMB 会话：{0}  用户：{1}  协议：{2}" -f $_.ClientComputerName, $_.ClientUserName, $_.Dialect) }
}
finally {
    foreach ($s in $saved) { Set-NetFirewallProfile -Profile $s.Name -LogBlocked $s.LogBlocked }
    Say ""
    Say "（已恢复防火墙日志设置）"
}

$file = Join-Path ([Environment]::GetFolderPath("Desktop")) "连接监视.txt"
$out | Out-File -FilePath $file -Encoding UTF8
Write-Host "`n结果已保存到 $file ，把这个文件发给我就行。" -ForegroundColor Green
Read-Host "按回车键退出"
