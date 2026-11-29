<#
.SYNOPSIS
  卸载 Jellyfin，并撤销之前为它做的设置。

.DESCRIPTION
  1. 停止 Jellyfin 服务和托盘程序
  2. 卸载 Jellyfin 服务端（winget，失败时用自带的卸载程序）
  3. 删除 8096、7359 两条防火墙规则
  4. 撤销之前给 Jellyfin 服务账号（NetworkService）加的媒体文件夹读取权限
  5. 询问是否删除 Jellyfin 的数据（媒体库记录、封面缓存，不含你的媒体文件）

  只动 Jellyfin 自己的东西，不会删除或修改你的视频和音乐。
#>
[CmdletBinding()]
param(
    [string[]]$MediaPaths = @("E:\Media", "C:\Users\kioskUser0\Downloads"),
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
                 "-MediaPaths", "`"$($MediaPaths -join ';')`"")
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

trap {
    Write-Host "`n出错了：$_" -ForegroundColor Red
    Write-Host "可以把上面的内容截图发给我。修好问题后重新运行本脚本即可。"
    if (-not $NoPause) { Read-Host "按回车键退出" }
    exit 1
}

$MediaPaths = @($MediaPaths | ForEach-Object { $_ -split ';' } | ForEach-Object { $_.Trim().TrimEnd('\') } | Where-Object { $_ })

# ---------- 1. 停止 ----------
Write-Step "停止 Jellyfin"
$svc = Get-Service -Name "JellyfinServer" -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -ne "Stopped") { Stop-Service -Name JellyfinServer -Force; Write-Ok "已停止服务。" }
Get-Process | Where-Object { $_.ProcessName -match '^(jellyfin|Jellyfin\.Windows\.Tray)$' } | ForEach-Object {
    Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
    Write-Ok "已关闭 $($_.ProcessName)"
}

# ---------- 2. 卸载 ----------
Write-Step "卸载 Jellyfin 服务端"
function Get-JellyfinUninstall {
    $keys = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
            "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match '^Jellyfin( Server)?' }
}
$entry = Get-JellyfinUninstall | Select-Object -First 1
if (-not $entry -and -not $svc -and -not (Test-Path "$env:ProgramFiles\Jellyfin\Server")) {
    Write-Ok "没有安装 Jellyfin，跳过。"
} else {
    $done = $false
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget uninstall --id Jellyfin.Server --exact --silent --accept-source-agreements
        if ($LASTEXITCODE -eq 0) { $done = $true }
    }
    if (-not $done -and $entry -and $entry.UninstallString) {
        $exe = ($entry.UninstallString -replace '^"([^"]+)".*$', '$1')
        Write-Host "    使用自带的卸载程序：$exe"
        $p = Start-Process -FilePath $exe -ArgumentList "/S" -Wait -PassThru
        Start-Sleep -Seconds 5   # NSIS 卸载程序会把自己复制到临时目录再运行，稍等它完成
        $done = ($p.ExitCode -eq 0)
    }
    if (Get-JellyfinUninstall) {
        Write-Warn2 "Jellyfin 似乎还没卸载干净，请到「设置 > 应用」里手动卸载 Jellyfin Server。"
    } else {
        Write-Ok "已卸载。"
    }
    # 服务残留时一并删除
    if (Get-Service -Name "JellyfinServer" -ErrorAction SilentlyContinue) {
        sc.exe delete JellyfinServer | Out-Null
        Write-Ok "已删除残留的 JellyfinServer 服务。"
    }
}

# ---------- 3. 防火墙 ----------
Write-Step "关闭 Jellyfin 的端口"
foreach ($name in @("Jellyfin LAN 8096", "Jellyfin LAN Discovery 7359")) {
    $r = Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue
    if ($r) { $r | Remove-NetFirewallRule; Write-Ok "已删除规则 $name" } else { Write-Ok "规则不存在：$name" }
}
# 安装程序自己可能也加了放行 jellyfin.exe 的规则
Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'jellyfin' } | ForEach-Object {
    Remove-NetFirewallRule -Name $_.Name
    Write-Ok "已删除规则 $($_.DisplayName)"
}

# ---------- 4. 权限 ----------
Write-Step "撤销 Jellyfin 服务账号的读取权限"
foreach ($p in $MediaPaths) {
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { continue }
    icacls $p /remove:g "*S-1-5-20" /C /Q | Out-Null
    Write-Ok "已撤销 NetworkService 对 $p 的权限"
}

# ---------- 5. 数据 ----------
$dataDir = "$env:ProgramData\Jellyfin"
if (Test-Path $dataDir) {
    Write-Step "Jellyfin 数据"
    Write-Host "    $dataDir 里是 Jellyfin 的媒体库记录、账号和封面缓存，不包含你的视频和音乐。"
    $ans = Read-Host "    要一起删除吗？(Y/N)"
    if ($ans -match '^[Yy]') {
        # 这些文件归 Jellyfin 服务账号所有，先由管理员接管所有权、加完全控制，再去掉只读属性
        takeown /F $dataDir /A /R 2>&1 | Out-Null
        icacls $dataDir /grant "*S-1-5-32-544:(OI)(CI)F" /T /C /Q 2>&1 | Out-Null
        attrib -R -S -H "$dataDir\*" /S /D 2>&1 | Out-Null
        try {
            Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction Stop
        } catch {
            cmd /c "rd /s /q `"$dataDir`"" 2>&1 | Out-Null
        }
        if (Test-Path -LiteralPath $dataDir) {
            Write-Warn2 "有部分文件没删掉，不影响使用。重启电脑后可以手动删除 $dataDir 。"
        } else { Write-Ok "已删除。" }
    }
    else { Write-Ok "已保留。" }
}

Write-Step "Jellyfin 已卸载"
if (-not $NoPause) { Read-Host "`n按回车键退出" }
exit 0
