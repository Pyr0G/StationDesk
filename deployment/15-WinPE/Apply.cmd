@echo off
setlocal
set "digest="
set /p digest=<"%~dp0Expected.sha256"
if not defined digest exit /b 1
powershell.exe -NoProfile -NoLogo -ExecutionPolicy RemoteSigned -File "%~dp0Apply-LabImage.ps1" -ExpectedSHA256 "%digest%" -Apply
if errorlevel 1 (
  echo STOP. Inspect the error before booting Windows.
  exit /b 1
)
echo Ready for Stage.cmd from this disc.
