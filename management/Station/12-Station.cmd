@echo off
setlocal
title StationDesk - Local station setup
set "Engine=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if defined PROCESSOR_ARCHITEW6432 set "Engine=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%Engine%" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp012-Station.ps1"
if errorlevel 1 (
    echo.
    echo Setup could not finish. Check the message above.
    pause
    exit /b 1
)
exit /b 0
