@echo off
rem Double-click: diagnose LAN share connection problems (read-only)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\diagnose.ps1" %*
