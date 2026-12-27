#Requires -Version 5.1
# One local WUA operation. There is no trigger, network listener or input script.
[CmdletBinding()]
param([ValidateSet('ScanWindows','InstallWindows','InstallDriver','Reconcile')][string]$Operation,
      [ValidatePattern('^[0-9a-f]{32}\z')][string]$Receipt,
      [ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat,
      [string]$Revision,[string]$ApprovalId,[string]$ValidUntil)
$ErrorActionPreference='Stop'
function New-UpdateArguments4([string]$Operation,[string]$Receipt,[string]$Seat,[string]$Revision,[string]$ApprovalId,[string]$ValidUntil) {
    if ($Operation -cnotin 'ScanWindows','InstallWindows','InstallDriver','Reconcile' -or
        $Seat -cnotmatch '^PC-(0[1-9]|1[0-5])\z' -or $Receipt -cnotmatch '^[a-f0-9]{32}\z'){throw 'Invalid station worker request.'}
    $opts="-Operation $Operation -Receipt $Receipt -Seat $Seat"
    if ($Operation -cin 'InstallWindows','InstallDriver'){
        if ($ApprovalId -cnotmatch '^[a-f0-9]{32}\z' -or $ValidUntil -cnotmatch '^[0-9]{10}\z' -or
            ($Operation -ceq 'InstallDriver' -and $Revision -cnotmatch '^[A-F0-9]{64}\z') -or
            ($Operation -ceq 'InstallWindows' -and !(Test-MaintenanceToken4 $Revision))){throw 'Only approve a reviewed update revision.'}
        $opts+=" -Revision $Revision -ApprovalId $ApprovalId -ValidUntil $ValidUntil"
    } elseif ($Revision -or $ApprovalId -or $ValidUntil){throw 'Unexpected scan parameters.'}
    return $opts
}
function Invoke-UpdateWorker4([string]$Work,[string]$Token,[string]$Id,[string]$Expiry) {
    $pc=[Environment]::MachineName
    $guid=[guid]::NewGuid().ToString('N')
    $opts=New-UpdateArguments4 $Work $guid $pc $Token $Id $Expiry
    $dir=Get-StationData4 Servicing -Create
    $answer="$dir\result-$guid.json"
    $name="StationDesk-Servicing-$guid"
    $path='C:\Program Files\StationDesk\Studio\UpdateWorker.ps1'
    if ($PSScriptRoot -ine [IO.Path]::GetDirectoryName($path) -or !(Test-StudioSensorPath $path)){throw 'Verify the installed local update worker.'}
    $engine=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $taskAction=New-ScheduledTaskAction -Execute $engine -Argument ('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$path+'" '+$opts)
    $local=New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 2) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $task=Register-ScheduledTask -TaskName $name -Action $taskAction -Principal $local -Settings $settings
    $deadline=if ($Work -in 'ScanWindows','Reconcile'){[datetime]::UtcNow.AddMinutes(9)}else{[datetime]::UtcNow.AddMinutes(58)}
    try {
        $null=Start-ScheduledTask -InputObject $task
        $watch=[Diagnostics.Stopwatch]::StartNew()
        while([datetime]::UtcNow -lt $deadline) {
            Start-Sleep -Milliseconds 500
            if ([IO.File]::Exists($answer)){
                $record=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes $answer 196608))|ConvertFrom-Json
                if ($record.Id -cne $guid -or $record.Operation -cne $Work -or $record.Reply.Host -cne $pc -or $record.Reply.Ok -isnot [bool]){
                    throw 'Local update receipt did not match the request.'
                }
                return $record.Reply
            }
            if ($watch.Elapsed.TotalSeconds -gt 6 -and (Get-ScheduledTask -TaskName $name).State -ne 'Running'){
                if ([IO.File]::Exists($answer)){continue}
                $code=(Get-ScheduledTaskInfo -TaskName $name).LastTaskResult
                throw "Local update worker ended without a receipt ($code). Read the station journal."
            }
        }
        throw 'Station servicing may still be running. Reconcile this job before proceeding.'
    } finally {
        Unregister-ScheduledTask -InputObject $task -Confirm:$false -ErrorAction SilentlyContinue
        if ([IO.File]::Exists($answer)){Assert-StudioGamePath $answer;[IO.File]::Delete($answer)}
    }
}
if ($MyInvocation.InvocationName -eq '.'){return}
if ($PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio' -or
    [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-18' -or $Seat -cne [Environment]::MachineName){exit 11}
foreach ($part in 'Games','Sensors','Maintenance','Drivers'){. "$PSScriptRoot\$part.ps1"}
$null=New-UpdateArguments4 $Operation $Receipt $Seat $Revision $ApprovalId $ValidUntil
$enrollment='C:\Program Files\Station Maintenance\ManagementState.json'
if (!(Test-StudioSensorPath $enrollment) -or ([IO.File]::ReadAllText($enrollment)|ConvertFrom-Json).Host -cne $Seat){exit 12}
$answer="$(Get-StationData4 Servicing -Create)\result-$Receipt.json"
try {$reply=Invoke-Maintenance4 $Operation $Revision $ApprovalId $ValidUntil}
catch {$reply=[pscustomobject]@{Host=$Seat;Ok=$false;Detail=(Format-MaintenanceText4 $_.Exception.Message 370);Maintenance=@()}}
$record=@{Id=$Receipt;Operation=$Operation;Reply=$reply}|ConvertTo-Json -Compress -Depth 7
Write-StudioGameBytes $answer ([Text.Encoding]::UTF8.GetBytes($record))
