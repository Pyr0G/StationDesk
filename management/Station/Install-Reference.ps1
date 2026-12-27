#Requires -Version 5.1
[CmdletBinding()]
param([string]$Source)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$base='C:\Program Files\Station Maintenance'
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
   ![Security.Principal.WindowsIdentity]::GetCurrent().User.Value.EndsWith('-500') -or
   !(Test-Path "$base\11-Restrictions.ps1") -or !(Test-Path "$base\UserPolicy-Before.json") -or
   !(Test-Path "$base\Finish-Accounts.cmd")){throw 'Expected the stage 11 reference and built-in Administrator in Windows PowerShell 5.1.'}
$image=Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' ImageState
$inAudit=(Get-ItemProperty 'HKLM:\SYSTEM\Setup' -ErrorAction Stop).AuditInProgress
if ($image -notlike '*AUDIT*' -and !$inAudit -and !(Get-Process sysprep -ErrorAction SilentlyContinue)){throw "Verify the Audit Mode reference before continuing. Windows state $image"}
if ((Get-Item -LiteralPath $base -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected maintenance path.'}
if (Test-Path "$base\ManagementState.json"){throw 'Active deployment. This installer is for the clean reference only.'}
$names='12-Management.ps1','12-Actions.ps1','12-Player.ps1','12-Station.ps1','12-Station.cmd'
foreach ($name in $names) {
    $from=Join-Path $PSScriptRoot $name
    $final=Join-Path $base $name
    if(!(Test-Path -LiteralPath $from -PathType Leaf)){throw "Missing $name"}
    if(Test-Path -LiteralPath $final){
        if((Get-Item -LiteralPath $final -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw "Unexpected link for $name"}
        if((Get-FileHash $from).Hash -ne (Get-FileHash $final).Hash){throw "A different copy exists. Check $final first."}
    }
}
foreach ($name in $names) {
    $from=Join-Path $PSScriptRoot $name
    $final=Join-Path $base $name
    if(!(Test-Path -LiteralPath $final)){
        Copy-Item -LiteralPath $from -Destination $final
        (Get-Item -LiteralPath $final).IsReadOnly=$false
    }
    if ((Get-FileHash $from).Hash -ne (Get-FileHash $final).Hash){throw "Copy check failed $name"}
}
Write-Host "Files verified. Windows state $image"
& "$base\12-Station.ps1" -Check
Write-Host 'Installing or verifying the Windows OpenSSH Server capability. Leave the VM running.'
& "$base\12-Management.ps1" -Mode PrepareImage -Source $Source
& "$base\11-Restrictions.ps1" -Mode Verify -Tools Standard | Select-Object -Last 2
# Stage 03 disables solicited assistance by machine policy, which takes precedence over the local preference.
$policy=Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
if ($policy.fAllowToGetHelp -ne 0 -or $policy.fAllowUnsolicited -eq 1 -or $policy.fDenyTSConnections -eq 0 -or
    (Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections) -ne 1 -or
    (Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction SilentlyContinue)){throw 'Review the Remote Assistance or Remote Desktop baseline.'}
'PASS stage 12 preparation. Remote Desktop and Assistance disabled. Local tools only.'
