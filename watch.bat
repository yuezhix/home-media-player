@echo off
rem Double-click: watch what the PC receives while the phone connects
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\watch.ps1" %*
