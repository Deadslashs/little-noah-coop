@echo off
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Start-Dual.ps1" -SteamBridge %*
if errorlevel 1 pause
