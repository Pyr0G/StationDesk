@echo off
setlocal EnableExtensions DisableDelayedExpansion
if /i not "%SystemDrive%"=="X:" goto wrongpe
if /i not "%SystemRoot%"=="X:\Windows" goto wrongpe
if /i not "%PROCESSOR_ARCHITECTURE%"=="AMD64" goto wrongpe
set "PS=X:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
cd /d X:\Windows\System32 || exit /b 1
if /i "%~dp0"=="X:\StationNet\" goto menu
"%PS%" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0Menu.ps1" -Load
if not "%errorlevel%"=="0" exit /b 1
rem Transfer control without CALL. No more batch lines will be read from USB.
X:\StationNet\Load.cmd
exit /b 1

:menu
cd /d X:\StationNet || exit /b 1
"%PS%" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "X:\StationNet\Menu.ps1"
exit /b %errorlevel%

:wrongpe
echo STOP. Boot the native x64 WinPE key and wait for wpeinit.
exit /b 1
