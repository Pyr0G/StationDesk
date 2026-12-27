@echo off
powershell.exe -NoProfile -NoLogo -ExecutionPolicy RemoteSigned -File "%~dp0Capture-Windows.ps1" -Capture -Shutdown
if errorlevel 1 echo Capture stopped. Review errors above before retrying.
