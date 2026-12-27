#Requires -Version 5.1
$ErrorActionPreference='Stop'
. "$PSScriptRoot\App.ps1" -Role Server -Preview
function Check-Report4($Test,$Reason){if (!$Test){throw $Reason}}
$dir=Join-Path ([IO.Path]::GetTempPath()) ('StationDesk.Report.'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($dir)
function DataDir {$dir}
function Notice {}
try {
    $ui.Draft='test announcement content'
    $ui.Log=@();$ui.Demo=$false
    Log-Action 'PC-01 Message' 'arbitrary text'
    Log-Action 'PC-02 Message' 'Accepted'
    Log-Action 'Peer' 'Operator@invalid.example 76561199999999999 test announcement content Password=hidden!'
    Log-Action 'Selection' 'C:\Users\fixture\private-file.csv'
    Log-Action 'UI' '=SUM(100,2)'
    $rows=@(Get-ReportRows4 exportLog)
    Check-Report4 ($rows.Count -eq 5) 'All recent entries'
    Write-Report4 "$dir\Activity.csv" $rows
    $log=@(Get-ChildItem -LiteralPath $dir -Filter 'activity-*.jsonl' -File)
    Check-Report4 ($log.Count -eq 1) 'Persisted log'
    $body=[IO.File]::ReadAllText("$dir\Activity.csv")
    $disk=[IO.File]::ReadAllText($log[0].FullName)
    foreach ($text in $body,$disk){
        Check-Report4 ($text -notmatch 'arbitrary text|announcement content|hidden!|private-file|76561199999999999|Operator@invalid') 'Private data in log'
        Check-Report4 ($text.Contains('Accepted')) 'Delivery status missing'
    }
    Check-Report4 ($body.Contains("'=SUM")) 'CSV formula guard'
    $safe=Protect-ReportText4 ('USB\VID_1000&PID_1010\UNIQUE-SERIAL 01:23:45:67:89:AB') -Table
    Check-Report4 (!$safe.Contains('UNIQUE-SERIAL') -and !$safe.Contains('01:23:45:67:89:AB') -and $safe.Contains('VID_1000')) 'Hardware redaction'
    'PASS message, account, profile path, adapter and serial redaction in JSON and CSV, formula refusal'
    $diag=@(Get-ReportRows4 exportReport)
    Check-Report4 ($diag.Count -gt 0 -and $diag[0].ClientManifestSHA256 -ceq ('41AB'*16) -and $diag[0].Image -ceq 'Stage 18') 'Separate application and image identifiers'
    'PASS separate Client manifest and deployment image in readiness evidence'
    $ui.Focus='PC-03'
    $ui.Files['PC-03']="$dir\samples.jsonl"
    foreach ($i in 1..220){Sample-Add 'PC-03' $ui.Status['PC-03']}
    $points=@(Get-ReportRows4 exportCsv)
    Check-Report4 ($points.Count -eq 240 -and $points[0].Seat -ceq 'PC-03' -and $points[-1].SampleUTC.EndsWith('Z')) 'Wrong series or timestamp'
    Write-Report4 "$dir\Activity.csv" $points
    Check-Report4 (@(Import-Csv -LiteralPath "$dir\Activity.csv" -UseCulture).Count -eq 240) 'CSV round-trip'
    $ui.Times['PC-01']=(Get-Date).AddSeconds(-130)
    $diagnostics=@(Get-ReportRows4 exportReport)
    Check-Report4 (@($diagnostics | Where-Object {$_.Seat -eq 'PC-01' -and $_.State -eq 'FAIL' -and $_.Reading -eq 'Stale'}).Count -eq 1) 'Stale report not flagged'
    Check-Report4 (@($diagnostics|Where-Object {$_.Seat -eq 'PC-02' -and $_.CheckedUTC -like '*Z'}).Count -ge 5) 'Fresh checks missing'
    $key=Get-MaintenanceKey4 (Get-Seat4 PC-02)
    $ui.Servicing=@{}
    $ui.Servicing[$key]=@{
        Hardware=@{Ok=$true;At=Get-Date;Rows=@((New-MaintenanceRow4 'Net' 'Error 28' 'Sample adapter'))}
        ScanWindows=@{Ok=$false;At=Get-Date;Text='Timed out'}
    }
    $inventory=@(Get-ReportRows4 exportInventory)
    Check-Report4 ($inventory.Count -eq 2 -and $inventory[-1].Status -ceq 'Failed' -and $inventory[0].Seat -eq 'PC-02') 'Missing inventory failure'
    $ui.Status['PC-02'].BootId='1800000001'
    $ui.Times['PC-02']=(Get-Date).AddSeconds(-130)
    Check-Report4 (@(Get-ReportRows4 exportInventory|Where-Object Evidence -eq 'Expired - export only').Count -eq 2) 'Expired original presented as current'
    $prior=$ui.Status['PC-02']
    Save-Reading PC-02 $prior
    $archive=@(Get-ReportRows4 exportInventory)
    Check-Report4 (!$ui.Servicing[$key] -and $ui.ExpiredService[$key] -and $archive.Count -eq 2 -and
        @($archive|Where-Object Evidence -ne 'Expired - export only').Count -eq 0) 'Expired inventory was lost or available for approval'
    Check-Report4 ($archive[0].ClientManifestSHA256 -ceq $prior.ClientBuild) 'Previous inventory missing manifest'
    $swapped=$prior.PSObject.Copy();$swapped.BootId='1800000400'
    Save-Reading PC-02 $swapped
    Check-Report4 (!@(Get-ReportRows4 exportInventory).Count -and !$ui.ExpiredService.Count) 'Different boot retained inventory'
    'PASS expired scan available only as historical evidence until a new check, restart or package change'
    foreach ($n in 0xFF1D,0xFF0B,0xFF20,0xFF0D){
        if (!(Protect-ReportText4 (' '+[char]$n+'123') -Table).StartsWith("'")){throw 'Full-width spreadsheet prefix'}
    }
    'PASS exact seat, UTC timestamps, 240-sample maximum, readable CSV, failed scan and stale diagnostics'

    # Exercise the shared diagnostics UI against isolated seats. DataDir is the disposable fixture above.
    $ui.Page='Diagnostics';$ui.Focus='PC-01';$ui.Inspect='PC-01';$ui.Admin=$false
    $ui.Times['PC-01']=Get-Date;$ui.Times['PC-02']=Get-Date
    $fault=[pscustomobject]@{Name='Device faults';Status='REVIEW';Detail='RAID controller (code 28)'}
    $vg=[pscustomobject]@{Name='Vanguard';Status='REVIEW';Detail='Stopped'}
    $ui.Reports['PC-01']=@{Time=Get-Date;Rows=@($fault,$vg)}
    $ui.Reports['PC-02']=@{Time=Get-Date;Rows=@($fault,$vg)}
    function Get-TestChoice4($Name) {
        $panel=Panel $null
        Draw-Checks $panel @(Get-Checks PC-01) (Get-DiagnosticPreferences4 PC-01)
        $choices=@(foreach($row in $panel.Children){foreach($button in $row.Children){
            if ($button.Tag.Key -ceq 'diagnosticPreference' -and $button.Tag.Data.Check -ceq $Name){$button.Tag.Data}
        }})
        if ($choices.Count -ne 1){throw "Missing or duplicate controls for $Name."}
        return $choices[0]
    }
    foreach ($isServer in $true,$false) {
        $ui.Server=$isServer
        $ui.Demo=$true
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW') 'No demo exclusions by default'
        Dispatch diagnosticPreference (Get-TestChoice4 Vanguard)
        Check-Report4 ((Get-TestChoice4 Vanguard).Restore) 'Restore control absent in preview'
        $ui.Demo=$false
        Check-Report4 (!(Get-TestChoice4 Vanguard).Restore) 'Preview wrote a live suppression'
        $deviceChoice=Get-TestChoice4 'Device faults'
        Set-DiagnosticSuppression4 $deviceChoice
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW') 'Unrelated review disappeared'
        Set-DiagnosticSuppression4 (Get-TestChoice4 Vanguard)
        $prefs=Get-DiagnosticPreferences4 PC-01
        $ui.CheckPreferences=@{}
        Check-Report4 ((Readiness PC-01) -ceq 'PASS' -and (Readiness PC-02) -ceq 'REVIEW') 'Per-station settings did not reload'
        Check-Report4 (![IO.File]::ReadAllText($prefs.Path).Contains('RAID')) 'Persisted raw device details'
        $rows=@(Get-ReportRows4 exportReport|Where-Object {$_.Seat -ceq 'PC-01' -and $_.Suppressed -and $_.State -ceq 'REVIEW'})
        Check-Report4 ($rows.Count -eq 2 -and $rows.Detail -contains $fault.Detail) 'Suppressed evidence lost'
        $sample=$ui.Status['PC-01'].PSObject.Copy()
        $scan=$ui.Reports['PC-01']
        $scan.Time=(Get-Date).AddSeconds(-30)
        $at=$scan.Time
        $sample.ValorantState='Running';$sample.VanguardState='Stopped'
        Save-Reading PC-01 $sample
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW' -and (Get-Issues $sample) -like 'VALORANT is running*') 'In-game warning suppressed'
        $sample.VanguardState='Standby'
        Save-Reading PC-01 $sample
        Check-Report4 ($sample.VanguardState -ceq 'Unknown' -and (Readiness PC-01) -ceq 'REVIEW') 'Contradictory standby passed'
        $sample.VanguardState='Running'
        Save-Reading PC-01 $sample
        Check-Report4 ((Get-Checks PC-01|Where-Object Name -eq Vanguard).Detail -like 'Running.*') 'Live protection did not refresh'
        $sample.ValorantState='Files present';$sample.VanguardState='Standby'
        Save-Reading PC-01 $sample
        $live=@(Get-ReportRows4 exportReport|Where-Object {$_.Seat -ceq 'PC-01' -and $_.Check -ceq 'Vanguard'})
        Check-Report4 ($live.Count -eq 1 -and $live[0].State -ceq 'PASS' -and $live[0].Detail -like 'Standby.*' -and
            $live[0].CheckedUTC -ceq $ui.Times['PC-01'].ToUniversalTime().ToString('o') -and $scan.Time -eq $at -and $vg.Status -ceq 'REVIEW') 'Wrong standby evidence or freshness'
        $vg.Status='FAIL'
        Check-Report4 ((Readiness PC-01) -ceq 'FAIL') 'Standby masked a hard failure'
        $vg.Status='REVIEW';$scan.Remove('LiveVanguard')
        'PASS live Vanguard transitions, suppressed advisory during play, export time and hard failure'
        $ssh=[pscustomobject]@{Name='SSH errors and critical events';Status='REVIEW';Detail='18 in OpenSSH/Admin over the last 24 hours.'}
        $prior=$ui.Reports['PC-01'].Rows
        $ui.Reports['PC-01'].Rows=@($prior)+@($ssh)
        Set-DiagnosticSuppression4 (Get-TestChoice4 $ssh.Name)
        Check-Report4 ((Readiness PC-01) -ceq 'PASS') 'Known SSH history still counted'
        $ssh.Detail='19 in OpenSSH/Admin over the last 24 hours.'
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW') 'New SSH error count hidden'
        $ssh.Detail='18 in OpenSSH/Admin over the last 24 hours.'
        Set-DiagnosticSuppression4 (Get-TestChoice4 $ssh.Name)
        $ui.Reports['PC-01'].Rows=$prior
        $fault.Detail='RAID controller (code 31)'
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW' -and !(Get-TestChoice4 'Device faults').Restore) 'Changed device issue hidden'
        $refused=$false
        try {Set-DiagnosticSuppression4 $deviceChoice} catch {$refused=$true}
        Check-Report4 $refused 'Stale button accepted'
        $fault.Detail='RAID controller (code 28)'
        $vg.Status='FAIL'
        Check-Report4 ((Readiness PC-01) -ceq 'FAIL') 'Hard failure suppressed'
        $vg.Status='REVIEW'
        $ui.Reports['PC-01'].Time=(Get-Date).AddMinutes(-11)
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW') 'Expired report passed'
        $ui.Reports['PC-01'].Time=Get-Date
        $ui.Status['PC-01'].Ok=$false
        Check-Report4 ((Readiness PC-01) -ceq 'FAIL') 'Disconnected seat passed'
        $ui.Status['PC-01'].Ok=$true
        $ui.Status['PC-01'].SteamState='Sign-in required';$ui.Status['PC-01'].Assignment='Signed out'
        Set-DiagnosticSuppression4 (Get-TestChoice4 'Steam sign-in')
        Check-Report4 ((Readiness PC-01) -ceq 'PASS' -and (Get-State PC-01) -ceq 'Review') 'Sign-in advisory changed operational health'
        $ui.Status['PC-01'].SteamState='Account mismatch';$ui.Status['PC-01'].Assignment='Wrong account'
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW') 'Wrong Steam account hidden'
        $ui.Status['PC-01'].SteamState='Account active';$ui.Status['PC-01'].Assignment='Matched'
        $ui.Reports['PC-01'].Rows+=[pscustomobject]@{Name='RDP / NLA';Status='REVIEW';Detail='Check access'}
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW' -and !(Get-Checks PC-01|Where-Object Name -eq 'RDP / NLA').Advisory) 'Access warning suppressible'
        $ui.Reports['PC-01'].Rows=@($fault,$vg)
        Set-DiagnosticSuppression4 (Get-TestChoice4 Vanguard)
        $ui.CheckPreferences=@{}
        Check-Report4 ((Readiness PC-01) -ceq 'REVIEW' -and !(Get-TestChoice4 Vanguard).Restore) 'Restore was not persistent'
        if ($isServer) {
            $ui.Event.Fingerprint='Different preview event'
            Check-Report4 (!(Get-TestChoice4 'Device faults').Restore) 'Preference leaked to another event'
            $ui.Event.Fingerprint='Preview only'
        }
        [IO.File]::WriteAllText($prefs.Path,"StationDesk-Readiness-1"+[Environment]::NewLine+'UAC|REVIEW')
        $ui.CheckPreferences=@{}
        Check-Report4 ((Get-DiagnosticPreferences4 PC-01).Problem -and (Readiness PC-01) -ceq 'REVIEW') 'Malformed preferences failed open'
    }
    'PASS Server and Client per-seat advisory suppression, restore, fresh evidence, report export and protected checks'
} finally {
    $path=(Resolve-Path -LiteralPath $dir).Path
    if ($path -ine $dir -or [IO.Path]::GetDirectoryName($path) -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($path) -cnotmatch '^StationDesk\.Report\.[a-f0-9]{32}\z'){throw 'Invalid report fixture folder.'}
    Remove-Item -LiteralPath $path -Recurse -Force
}
