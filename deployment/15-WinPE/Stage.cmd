@echo off
setlocal
powershell.exe -NoProfile -NoLogo -ExecutionPolicy RemoteSigned -File "%~dp0Stage-LabAccounts.ps1"
if errorlevel 1 (
  echo STOP. Do not boot a partially provisioned target.
  exit /b 1
)
echo After verifying the success message, shut down WinPE and detach the installation media.
