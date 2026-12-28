@echo off
setlocal EnableExtensions DisableDelayedExpansion
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Send.ps1"
set "ret=%errorlevel%"
if not "%ret%"=="0" echo STOP. Batch incomplete.
pause
exit /b %ret%
