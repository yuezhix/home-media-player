@echo off
rem Double-click: set up read-only LAN share for VLC and remove Jellyfin
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\install.ps1" %*
