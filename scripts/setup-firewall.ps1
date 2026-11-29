# 以管理员身份运行：放行 Jellyfin 局域网访问（仅限专用/局域网配置文件）
$ruleName = "Jellyfin LAN 8096"
if (-not (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Protocol TCP -LocalPort 8096 -Profile Private -RemoteAddress LocalSubnet -Action Allow | Out-Null
}
$discovery = "Jellyfin LAN Discovery 7359"
if (-not (Get-NetFirewallRule -DisplayName $discovery -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName $discovery -Direction Inbound -Protocol UDP -LocalPort 7359 -Profile Private -RemoteAddress LocalSubnet -Action Allow | Out-Null
}
Write-Host "防火墙规则已就绪。请确认当前网络在 Windows 设置里是「专用网络」。"
Get-NetConnectionProfile | Select-Object Name, NetworkCategory | Format-Table
