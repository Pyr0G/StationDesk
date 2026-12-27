@echo off
setlocal
cd /d "C:\Program Files\Station Maintenance" || exit /b 2
echo Station accounts - run as Administrator from the User desktop
"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "C:\Program Files\Station Maintenance\10-Accounts.ps1" -Finish
if errorlevel 1 goto failed
"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "C:\Program Files\Station Maintenance\11-Restrictions.ps1" -Mode Verify -Tools Standard
if errorlevel 1 goto failed
echo Checks passed. Test a full shutdown and startup.
pause
exit /b 0
:failed
echo Check failed. Keep the PC out of service until reviewed.
pause
exit /b 1
