# 家庭媒体播放方案

把 Windows 电脑上的视频和音乐，在家里同一个 Wi-Fi 下用 iPhone、iPad、Mac 和 Windows 播放，并支持后台播放。

方案基于开源项目 [Jellyfin](https://jellyfin.org)：Windows 电脑当服务端，其他设备用现成的开源 App 播放。

| 设备 | 视频 | 音乐（后台播放） |
|---|---|---|
| iPhone / iPad | Swiftfin（App Store） | Finamp（App Store） |
| Mac | Jellyfin Desktop，或浏览器打开 | Jellyfin Desktop，或 Finamp（Apple 芯片 Mac 可装 iPad 版） |
| Windows | Jellyfin Desktop，或浏览器打开 | 同左 |

## 一键安装（推荐）

1. 在 GitHub 页面点 **Code > Download ZIP**，下载后解压到任意位置。
2. 双击 `install.bat`，在弹出的窗口里允许管理员权限。
3. 按提示设置管理员密码。脚本会自动完成：安装 Jellyfin、放行防火墙、关闭插电时的自动睡眠、设置中文界面，并添加“视频”和“音乐”两个媒体库，读取 `E:\Media` 和 `C:\Users\kioskUser0\Downloads` 这两个文件夹。视频库只收视频，音乐库只收音频，所以两种文件混放在一起也没关系。
4. 最后窗口会显示一个地址（例如 `http://192.168.1.20:8096`），在其他设备的 App 里填这个地址登录即可，然后直接看下面的“第 4 步：各设备连接”。

想读取别的文件夹，可以在 PowerShell 里运行（多个文件夹用逗号隔开）：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 -MediaPaths "E:\Media","F:\电影" -AdminUser "我的名字"
```

不想关闭自动睡眠就加上 `-KeepSleep`。脚本可以重复运行，已经完成的步骤会自动跳过。

下面是手动安装的步骤，一键安装成功的话可以跳过第 1 到第 3 步。

## 第 1 步：整理媒体文件夹

Jellyfin 按文件夹和文件名识别内容，建议这样放：

```
D:\Media\
  电影\
    盗梦空间 (2010)\
      盗梦空间 (2010).mkv
  剧集\
    某部剧 (2020)\
      Season 01\
        某部剧 S01E01.mkv
  音乐\
    歌手名\
      专辑名\
        01 歌名.flac
```

## 第 2 步：在 Windows 上安装服务端

1. 到 https://jellyfin.org/downloads/server 下载 Windows 安装包（x64）。
2. 安装时选择“以服务方式运行”（Install as a Service），这样不登录 Windows 也会在后台运行。
3. 安装完成后，浏览器打开 http://localhost:8096 ，按向导创建管理员账号。
4. 添加媒体库：类型分别选“电影”“节目”“音乐”，文件夹指向第 1 步的目录。
5. 语言和元数据地区选“中文 / 中国”。

## 第 3 步：让家里其他设备能连上

1. 以管理员身份打开 PowerShell，运行 `scripts\setup-firewall.ps1`，放行局域网访问端口 8096。
2. 运行 `scripts\check.ps1`，它会显示服务是否在运行，以及其他设备该填的地址（例如 `http://192.168.1.20:8096`）。
3. 建议在路由器里给这台 Windows 电脑设置固定 IP，地址就不会变。
4. Windows 电源设置里关掉“自动睡眠”，否则电脑睡着后其他设备会连不上。

## 第 4 步：各设备连接

在 App 里填第 3 步得到的地址，用第 2 步创建的账号登录。同一局域网下，App 通常也能自动发现服务器。

- **iPhone / iPad 听音乐**：Finamp 支持锁屏和控制中心控制，切到后台、锁屏后都会继续播放。也可以把专辑下载到手机离线听。
- **iPhone / iPad 看视频**：Swiftfin 支持画中画。iOS 系统不允许视频画面在纯后台继续播放，切走时请用画中画。
- **Mac / Windows**：安装 Jellyfin Desktop（https://jellyfin.org/downloads/clients ），或直接用浏览器打开地址。

## 常见问题

- **连不上**：确认手机和电脑在同一个 Wi-Fi，电脑没睡眠，运行 `check.ps1` 看服务状态和防火墙。
- **视频卡顿**：在 Jellyfin 后台“播放 > 转码”里开启硬件加速（有独显或 Intel 核显时选对应选项）。
- **只在家里用**：不要在路由器上做端口转发，这样服务不会暴露到外网。
