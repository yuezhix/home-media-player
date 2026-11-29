<#
.SYNOPSIS
  一键配置：把媒体文件夹设成家庭局域网共享（默认可读可写），各设备用 VLC 浏览播放。

.DESCRIPTION
  1. 关闭插电时的自动睡眠（电脑睡着后其他设备会连不上）
  2. 如果装过 Jellyfin，卸载它并关闭它的端口（scripts\uninstall-jellyfin.ps1）
  3. 创建共享（scripts\share.ps1）

.EXAMPLE
    .\scripts\install.ps1
    .\scripts\install.ps1 -MediaPaths "E:\Media","F:\电影"
#>
[CmdletBinding()]
param(
    [string[]]$MediaPaths = @("E:\Media", "C:\Users\kioskUser0\Downloads"),
    [string]$ShareUser = "media",
    [switch]$KeepSleep,
    [switch]$ReadOnly
)

$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "需要管理员权限，正在请求提升……"
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"",
                 "-MediaPaths", "`"$($MediaPaths -join ';')`"", "-ShareUser", "`"$ShareUser`"")
    if ($KeepSleep) { $argList += "-KeepSleep" }
    if ($ReadOnly) { $argList += "-ReadOnly" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

trap {
    Write-Host "`n出错了：$_" -ForegroundColor Red
    Write-Host "可以把上面的内容截图发给我。修好问题后重新运行本脚本即可，已完成的步骤会跳过。"
    Read-Host "按回车键退出"
    exit 1
}

$MediaPaths = @($MediaPaths | ForEach-Object { $_ -split ';' } | ForEach-Object { $_.Trim().TrimEnd('\') } | Where-Object { $_ })

Write-Host "`n==> 电源设置" -ForegroundColor Cyan
if ($KeepSleep) {
    Write-Host "    按你的要求保留自动睡眠。电脑睡着后其他设备会连不上。" -ForegroundColor Yellow
} else {
    powercfg /change standby-timeout-ac 0 | Out-Null
    Write-Host "    已关闭插电时的自动睡眠（屏幕仍会照常关闭）。" -ForegroundColor Green
}

& "$PSScriptRoot\uninstall-jellyfin.ps1" -MediaPaths $MediaPaths -NoPause
if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw "卸载 Jellyfin 这一步没有完成。" }

& "$PSScriptRoot\share.ps1" -MediaPaths $MediaPaths -ShareUser $ShareUser -ReadOnly:$ReadOnly -NoPause
if ($LASTEXITCODE -and $LASTEXITCODE -ne 0) { throw "创建共享这一步没有完成。" }

Read-Host "`n全部完成，按回车键退出"
