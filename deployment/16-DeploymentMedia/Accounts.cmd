@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Deploy-Station.ps1" -Mode Accounts
if errorlevel 1 (
  echo STOP. Inspect the error. Never boot an incomplete installation.
  exit /b 1
)
exit /b 0
