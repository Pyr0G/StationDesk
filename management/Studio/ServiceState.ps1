# Local source of truth for update state. A lost SSH reply never starts a
# second installer. The operator reads this journal before the next approval.
function Set-StationJob4([string]$State,[string]$Detail) {
    $job=Get-Variable -Name StationJob4 -ValueOnly -ErrorAction SilentlyContinue
    if (!$job){return}
    $job.State=$State
    $job.Updated=[datetime]::UtcNow.ToString('o')
    $job.Detail=Format-MaintenanceText4 $Detail 480
    $job.Steps=@($job.Steps)+@("$($job.Updated) $State")
    $file="$(Get-StationData4 Servicing -Create)\job-$($job.Id).json"
    Write-StudioGameBytes $file ([Text.Encoding]::UTF8.GetBytes(($job|ConvertTo-Json -Compress -Depth 4))) -Replace:([IO.File]::Exists($file))
}
function Get-StationJobs4 {
    $folder=Get-StationData4 Servicing
    if (![IO.Directory]::Exists($folder)){return}
    foreach($f in @(Get-ChildItem -LiteralPath $folder -Filter 'job-*.json' -File | Sort-Object LastWriteTimeUtc -Descending)){
        $job=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes $f.FullName 32768))|ConvertFrom-Json
        if ($job.Id -cnotmatch '^[a-f0-9]{32}\z' -or $f.Name -cne "job-$($job.Id).json" -or $job.Host -cne [Environment]::MachineName){
            throw 'Unexpected maintenance journal. Inspect this PC before proceeding.'
        }
        $job
    }
}
function Get-StationServiceState4 {
    $jobs=@(Get-StationJobs4|Where-Object State -NotIn 'Complete','Failed','Reconciled','Cancelled')
    if (!$jobs.Count){return 'Idle'}
    if ($jobs.Count -gt 1){return 'Review'}
    if ($jobs[0].State -in 'Scanning','Downloading','Installing','Verifying','Review','Restart required'){return [string]$jobs[0].State}
    return 'Review'
}
function Assert-StationAvailable4([string]$Action) {
    $state=Get-StationServiceState4
    if ($state -ne 'Idle' -and !($state -eq 'Restart required' -and $Action -eq 'Restart')){
        throw "Station servicing is $state. Read history or reconcile the job first."
    }
}
function Start-StationJob4([string]$Operation,[string]$Token,[string]$Id,[string]$Expires) {
    if (!$Id){$Id=[guid]::NewGuid().ToString('N')}
    if ($Id -cnotmatch '^[a-f0-9]{32}\z'){throw 'Invalid job identifier.'}
    if ($Expires -and ($Expires -cnotmatch '^[0-9]{10}\z' -or [long]$Expires -le [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() -or
        [long]$Expires -gt [DateTimeOffset]::UtcNow.AddMinutes(16).ToUnixTimeSeconds())){throw 'Expired approval or station clock mismatch.'}
    foreach ($old in Get-StationJobs4){
        if ($old.Id -ceq $Id){throw 'Job already recorded. Read history instead of resubmitting.'}
        if ($old.State -notin 'Complete','Failed','Reconciled','Cancelled'){throw 'Reconcile the previous job and any required restart first.'}
    }
    return [ordered]@{Id=$Id;Host=[Environment]::MachineName;Token=$Token;Operation=$Operation;Expires=$Expires
        Started=[datetime]::UtcNow.ToString('o');Updated='';State='';Steps=@();Detail='';Hardware='';Version='';Provider=''}
}
function Assert-JobTime4 {
    $job=Get-Variable -Name StationJob4 -ValueOnly -ErrorAction SilentlyContinue
    if ($job -and $job.Expires -and [long]$job.Expires -le [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()){
        throw 'Approval expired during preparation. Review the refreshed offer again.'
    }
}
function Get-StationHistory4 {
    $rows=@(foreach($j in @(Get-StationJobs4|Select-Object -First 16)){
        New-MaintenanceRow4 $j.Operation $j.State "$($j.Updated)   /   $($j.Id)   /   $($j.Token)   /   $($j.Detail)"
    })
    if (!$rows.Count){$rows=@(New-MaintenanceRow4 'Station history' Clear 'No recorded installations on this station.')}
    [pscustomobject]@{Host=[Environment]::MachineName;Ok=$true;Detail='Station job journal read.';Maintenance=$rows}
}
function Test-ActiveDriver4($Devices,$Job) {
    if (!$Job.Hardware){return $true}
    $found=@($Devices|Where-Object {$_.IDs -contains $Job.Hardware})
    return ($found.Count -eq 1 -and $found[0].State -eq 'Installed' -and !$found[0].Fault -and
        $found[0].Version -eq $Job.Version -and $found[0].Provider -eq $Job.Provider)
}
function Test-StationUpdateHistory4($Row,$Job){
    if (!$Row -or !$Job.Started -or $Row.Operation -ne 1 -or $Row.ResultCode -ne 2 -or
        $Row.ClientApplicationID -cne 'StationDesk' -or !$Row.Date -or
        "$($Row.UpdateIdentity.UpdateID).$($Row.UpdateIdentity.RevisionNumber)" -ine $Job.Token){return $false}
    # Windows Update history exposes UTC through COM with Kind=Unspecified.
    # Preserve that clock value. Only a tagged local time needs conversion.
    $when=[datetime]$Row.Date
    if ($when.Kind -eq [DateTimeKind]::Unspecified) {
        $when=[datetime]::SpecifyKind($when,[DateTimeKind]::Utc)
    } else {
        $when=$when.ToUniversalTime()
    }
    $start=[DateTimeOffset]::Parse($Job.Started,[Globalization.CultureInfo]::InvariantCulture).UtcDateTime
    return ($when -ge $start.AddSeconds(-5) -and $when -le [datetime]::UtcNow.AddMinutes(2))
}
function Resolve-StationJob4([string]$CloseFailed='') {
    $gate=[Threading.Mutex]::new($false,'Global\StationDesk-WindowsUpdate-Pilot')
    $held=$false
    try {
        try {$held=$gate.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if (!$held){throw 'A station installer is still running. Read progress instead.'}
        $pending=@(Get-StationJobs4 | Where-Object State -NotIn 'Failed','Complete','Cancelled','Reconciled')
        if (!$pending.Count){
            if ($CloseFailed){throw 'This job is no longer unresolved. Refresh station history.'}
            return Get-StationHistory4
        }
        if ($pending.Count -ne 1){throw 'Conflicting job records. Review locally.'}
        $StationJob4=$pending[0]
        if ($CloseFailed -and ($CloseFailed -cnotmatch '^[a-f0-9]{32}\z' -or $CloseFailed -cne $StationJob4.Id)){throw 'Station job changed. Recheck history.'}
        if ($StationJob4.State -in 'Scanning','Downloading'){
            # Installing is persisted immediately before the first call that can
            # change Windows. Holding the gate proves its preparer is no longer running.
            Set-StationJob4 Cancelled 'Interrupted before the installer was called. Rescan before making a new approval.'
            return Get-StationHistory4
        }
        if (Test-MaintenanceRestart4){
            if ($StationJob4.State -ne 'Restart required'){
                Set-StationJob4 'Restart required' 'Windows reports a pending restart. Installation outcome remains unverified.'
            }
            throw 'Windows reports a pending restart. Approve it separately before reconciliation.'
        }
        if ($CloseFailed){
            Assert-MaintenanceIdle4
            if (Get-Process -Name pnputil -ErrorAction SilentlyContinue){throw 'A driver operation is still running.'}
            $localSession=New-Object -ComObject Microsoft.Update.Session
            if ($localSession.CreateUpdateInstaller().IsBusy -ne $false){throw 'Windows is still servicing this PC.'}
            Set-StationJob4 Failed 'A local administrator reviewed an interrupted or unsuccessful installation. Recheck hardware and Windows Update before any new approval.'
            return Get-StationHistory4
        }
        $devices=@(Read-MaintenanceDevices4)
        if (!(Test-ActiveDriver4 $devices $StationJob4)){throw 'The expected driver is not active. Review installed versions and recovery locally.'}
        if ($StationJob4.Operation -eq 'InstallWindows'){
            $session=New-Object -ComObject Microsoft.Update.Session
            $session.ClientApplicationID='StationDesk'
            $installer=$session.CreateUpdateInstaller()
            if ($installer.IsBusy -ne $false){throw 'Windows is still servicing this PC.'}
            $offers=@(Read-MaintenanceSearch4 $session $devices)
            $search=$session.CreateUpdateSearcher()
            $count=[Math]::Min(100,[int]$search.GetTotalHistoryCount())
            $history=if ($count){@($search.QueryHistory(0,$count) | Where-Object {
                "$($_.UpdateIdentity.UpdateID).$($_.UpdateIdentity.RevisionNumber)" -eq $StationJob4.Token
            }|Select-Object -First 1)}
            if ($offers.Token -contains $StationJob4.Token -or !(Test-StationUpdateHistory4 $history $StationJob4)){
                throw 'No confirmed installation for this revision. Check Windows Update history on the physical PC.'
            }
        }
        Set-StationJob4 Reconciled 'Rechecked the installation after reconnect. Verify peripherals, services and gameplay locally.'
        return Get-StationHistory4
    } finally {if($held){$gate.ReleaseMutex()};$gate.Dispose()}
}
function Get-DriverPolicyState4 {
    $path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $name='ExcludeWUDriversInQualityUpdate'
    $mdm='HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update'
    $key=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    $value=if ($key){$key.GetValue($name)}
    $device=Get-ItemProperty -LiteralPath $mdm -ErrorAction SilentlyContinue
    $computer=Get-CimInstance Win32_ComputerSystem -Property PartOfDomain -ErrorAction Stop
    $external=$computer.PartOfDomain -ne $false -or $device.ExcludeWUDriversInQualityUpdate_ProviderSet -or
        $device.ExcludeWUDriversInQualityUpdate_WinningProvider -or
        (Get-ItemPropertyValue "$path\AU" -Name UseWUServer -ErrorAction SilentlyContinue) -eq 1 -or
        (Test-Path -LiteralPath "$env:windir\System32\GroupPolicy\Machine\Registry.pol")
    if ($null -ne $value -and ($key.GetValueKind($name) -ne 'DWord' -or $value -notin 0,1)){throw 'Unexpected Windows driver policy value.'}
    return @{Path=$path;Name=$name;Present=$null -ne $value;Value=$value;External=[bool]$external}
}
function Set-DriverPolicy4([bool]$Enable) {
    $root=Get-StationData4 Servicing -Create
    $file="$root\driver-policy.json"
    if (!$Enable -and ![IO.File]::Exists($file)){return 'No temporary StationDesk driver policy.'}
    $s=Get-DriverPolicyState4
    if ($s.External){throw 'Managed driver policy detected. Ask the Windows administrator to review it. No change made.'}
    if ($Enable){
        if ([IO.File]::Exists($file)){throw 'Driver policy already recorded. Restore or reconcile it first.'}
        if ($s.Value -eq 1){return 'Driver exclusion already enabled outside StationDesk. Left unchanged.'}
        $snapshot=@{Present=$s.Present;Value=$s.Value;Host=[Environment]::MachineName}|ConvertTo-Json -Compress
        Write-StudioGameBytes $file ([Text.Encoding]::ASCII.GetBytes($snapshot))
        if (!(Test-Path -LiteralPath $s.Path)){$null=New-Item $s.Path -Force}
        $null=New-ItemProperty -LiteralPath $s.Path -Name $s.Name -PropertyType DWord -Value 1 -Force -ErrorAction Stop
        if ((Get-DriverPolicyState4).Value -ne 1){throw 'Policy write not confirmed. Inspect Windows locally.'}
        return 'Driver exclusion requested for quality updates. Windows servicing and restart schedules are unchanged.'
    }
    $previous=[Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $file 512))|ConvertFrom-Json
    if ($previous.Host -cne [Environment]::MachineName -or $previous.Present -isnot [bool] -or
        ($previous.Present -and $previous.Value -ne 0)){throw 'Invalid saved driver policy.'}
    if ($s.Value -eq 1){
        if ($previous.Present){$null=New-ItemProperty -LiteralPath $s.Path -Name $s.Name -PropertyType DWord -Value 0 -Force -ErrorAction Stop}
        else {Remove-ItemProperty -LiteralPath $s.Path -Name $s.Name -ErrorAction Stop}
    }
    $now=Get-DriverPolicyState4
    if ($now.Present -ne $previous.Present -or $now.Value -ne $previous.Value){throw 'Driver policy changed externally. Review locally.'}
    [IO.File]::Delete($file)
    return 'Previous driver policy restored and verified.'
}
