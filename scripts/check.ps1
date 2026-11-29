# 检查 Jellyfin 服务状态，并列出其他设备可用的访问地址
$svc = Get-Service -Name "JellyfinServer" -ErrorAction SilentlyContinue
if ($svc) { Write-Host "服务状态：$($svc.Status)" } else { Write-Host "未找到 Jellyfin 服务（可能是以托盘程序方式安装）" }
try {
    $r = Invoke-WebRequest -Uri "http://localhost:8096/System/Info/Public" -UseBasicParsing -TimeoutSec 5
    $info = $r.Content | ConvertFrom-Json
    Write-Host "服务器名称：$($info.ServerName)  版本：$($info.Version)"
} catch { Write-Host "本机无法访问 http://localhost:8096 ，请确认 Jellyfin 已启动。" }
Write-Host "`n在其他设备上填写以下任一地址："
Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -match '^(192\.168|10\.|172\.(1[6-9]|2[0-9]|3[01]))' } |
    ForEach-Object { Write-Host "  http://$($_.IPAddress):8096" }
