@echo off
setlocal
cd /d "%~dp0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File "%~dp0Set-StationBranding.ps1" -Restore
if errorlevel 1 echo Operation failed. Check the message above.
pause
