@echo off
setlocal
set "Engine=C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "C:\Windows\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "Engine=C:\Windows\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%Engine%" -NoProfile -NoLogo -STA -ExecutionPolicy RemoteSigned -File "%~dp0Collect-Games.ps1"
if errorlevel 1 (
  echo Collection could not start. Check the message above.
  pause
  exit /b 1
)
