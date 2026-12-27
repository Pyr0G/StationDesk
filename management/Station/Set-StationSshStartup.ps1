#Requires -Version 5.1
#Requires -RunAsAdministrator
# Check enforces the original delayed policy. Inspect verifies either automatic mode.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat,
    [ValidateSet('Check','Inspect','Apply','Restore')][string]$Mode='Check',
    [switch]$Field
)
$ErrorActionPreference='Stop'

function Get-InstalledDelayCore([string]$Folder) {
    $programFiles=[Environment]::GetFolderPath('ProgramFiles')
    foreach ($product in 'StationDesk','StationDesk Field'){
        $root=Join-Path $programFiles $product
        if ($Folder -ieq "$root\Station"){return "$root\Station\12-Management.ps1"}
    }
    throw 'Use the installed station tool in Program Files.'
}
function Get-VerifiedDelay {
    # The installed verifier checks station identity, NIC, firewall, credentials,
    # sshd binary and the exact listener. It refuses to run over SSH.
    $core='C:\Program Files\Station Maintenance\12-Management.ps1'
    if ((Get-FileHash -LiteralPath $core -Algorithm SHA256).Hash -ne
        'CA16E2A8909401D7F4DD07C898EA4389B1A8FC4EFAC7CC3062A1E3B1470396F8') {
        throw 'Unexpected Stage 16 station verifier. Check the installed release.'
    }
    if ($Field) {
        $core=Get-InstalledDelayCore $PSScriptRoot
        if ($PSScriptRoot -ine (Split-Path -Parent $core) -or
            (Get-FileHash -LiteralPath $core -Algorithm SHA256).Hash -cne '40F6D57A20AEBD6C42336EB422866A0DC9007D13A12FF35CE6D77D4EDD739849') {
            throw 'Unexpected station verifier. Reinstall the matching station package.'
        }
    }
    $result=@(& $core -Mode Verify)
    if (!($result -like "PASS SSH. $Seat *")) {throw 'Station verification did not pass.'}
    $svc=Get-CimInstance Win32_Service -Filter "Name='sshd'"
    if ($svc.State -ne 'Running' -or $svc.StartMode -ne 'Auto' -or $svc.DelayedAutoStart -isnot [bool]) {
        throw 'Expected a running automatic station SSH service with a readable startup setting.'
    }
    return $svc.DelayedAutoStart
}

function Set-Delay([bool]$Delayed) {
    $start=if ($Delayed) {'delayed-auto'} else {'auto'}
    $sc=Join-Path ([Environment]::SystemDirectory) 'sc.exe'
    $response=& $sc config sshd start= $start
    if ($LASTEXITCODE -ne 0) {throw "Cannot set sshd startup to $start. $response"}
}

function Invoke-StartupPolicy([ValidateSet('Check','Inspect','Apply','Restore')][string]$Mode) {
    $before=Get-VerifiedDelay
    if ($Mode -eq 'Inspect') {return $before}
    $wanted=$Mode -ne 'Restore'
    if ($before -eq $wanted) {return $before}
    if ($Mode -eq 'Check') {throw 'Delayed startup is off. Review the seat before using -Mode Apply.'}
    Set-Delay $wanted
    try {
        if ((Get-VerifiedDelay) -ne $wanted) {throw 'The startup setting did not persist.'}
    } catch {
        $reason=$_.Exception.Message
        try {
            Set-Delay $before
            if ((Get-VerifiedDelay) -ne $before) {throw 'Startup setting mismatch.'}
        } catch {throw "$reason Review sshd locally. Rollback could not be verified. $($_.Exception.Message)"}
        throw "$reason Restored the previous startup setting."
    }
    return $wanted
}

if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
    $env:COMPUTERNAME -ne $Seat -or $env:SSH_CONNECTION -or $PSSenderInfo -or
    ![Security.Principal.WindowsIdentity]::GetCurrent().User.Value.EndsWith('-500')) {
    throw 'Use local elevated x64 Windows PowerShell 5.1 as the built-in Administrator on the named seat.'
}
$delayed=Invoke-StartupPolicy $Mode
if ($delayed -isnot [bool]) {throw 'Cannot determine SSH startup timing.'}
if ($delayed) {"PASS $Seat has delayed automatic SSH startup. Test a restart and a cold boot from the laptop."}
else {"PASS $Seat uses ordinary automatic SSH startup."}
