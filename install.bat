@echo off
rem Double-click to install and configure Jellyfin
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\install.ps1" %*
