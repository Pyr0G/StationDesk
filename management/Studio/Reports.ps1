# Only explicit fields cross the reporting boundary. Keep evidence useful
# without writing a message, credentials, profile ID or account path to disk.
function Protect-ReportText4([string]$Text,[switch]$Table) {
    if (!$Text){return ''}
    $text=$Text -replace '[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069\ufeff]',' '
    if ($ui -and $ui.Draft -and $ui.Draft.Length -gt 3){
        $body=([string]$ui.Draft -replace '[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069\ufeff]',' ').Trim()
        if ($body.Length -gt 3){$text=$text.Replace($body,'[message]')}
    }
    $text=$text -replace '(?i)\b(?:authorization|bearer|password|passphrase|access[_ -]?token|refresh[_ -]?token|sessionid|cookie|secret|guard code|messagebase64)\b\s*(?:[=:]\s*|\s+).*$','[private data]'
    $text=$text -replace '(?i)(?:ssh-(?:ed25519|rsa)|ecdsa-sha2-\S+)\s+[A-Za-z0-9+/=]+.*$','[public key]'
    $text=$text -replace '(?i)\b(?:https?://)?steamcommunity\.com/(?:profiles|id)/[^\s]+','[public profile]'
    $text=$text -replace '(?i)\b(?:steam(?:id)?(?:64)?\s*[=:]\s*|accountid\s*[=:]\s*)[0-9]+|\b76561[0-9]{12}\b','[profile]'
    $text=$text -replace '(?i)[a-z]:\\users\\[^\\\s]+\\[^|\r\n]*','[user path]'
    $text=$text -replace '(?i)\b[^@\s]+@[^@\s]+\.[a-z]{2,}\b','[email]'
    $text=$text -replace '(?i)\blaptop\b','management server'
    if ($Table){
        $text=$text -replace '(?i)\b[0-9a-f]{2}(?:[:-][0-9a-f]{2}){5}\b','[adapter]'
        $text=$text -replace '(?i)(?<=\b(?:USB|USBSTOR|HID|SCSI)\\)([^\s\\]+)\\[^\s]+','$1\[device]'
        if ($text -match '^\s*[=+@\-\uFF1D\uFF0B\uFF20\uFF0D]'){$text="'"+$text}
    }
    return $text
}
function Get-ReportRows4([string]$Kind) {
    switch ($Kind){
        exportLog {
            foreach ($r in $ui.Log){
                [pscustomobject][ordered]@{AtUTC=$r.AtUTC;LocalTime=$r.At;Action=$r.Task;Result=$r.Text}
            }
        }
        exportReport {
            foreach($seat in $ui.Seats){
                $n=$seat.Host;$report=$ui.Reports[$n]
                foreach($r in @(Get-Checks $n)){
                    $live=$r.Name -in 'Connection','Live status','Steam','Steam sign-in'
                    if ($r.Name -ceq 'Vanguard' -and $r.Status -cne 'FAIL' -and $report.LiveVanguard){$live=$true}
                    $time=if ($live){$ui.Times[$n]}elseif ($r.Name -like '* update'){$ui.GameAt[$n]}else{$report.Time}
                    [pscustomobject][ordered]@{
                        Seat=$n;State=$r.Status;Check=$r.Name;Detail=$r.Detail;Suppressed=[bool]$r.Suppressed
                        CheckedUTC=if ($time){$time.ToUniversalTime().ToString('o')}else{''}
                        Reading=Get-State $n;Image=$ui.Status[$n].ImageVersion;ClientManifestSHA256=$ui.Status[$n].ClientBuild
                    }
                }
            }
        }
        exportGames {
            foreach ($seat in $ui.Seats){
                $n=$seat.Host;$state=Get-State $n
                $rows=@(Get-GameRows4 $n)
                if (!$rows.Count){$rows=@([pscustomobject]@{Name='Games';Status=$state;Detail='No current game report.'})}
                foreach ($row in $rows){
                    [pscustomobject][ordered]@{
                        Seat=$n;Reading=$state;Title=$row.Name;Status=$row.Status;Build=Get-GameBuild4 $row;Detail=$row.Detail
                        LocalCheckUTC=if ($ui.GameAt[$n]){$ui.GameAt[$n].ToUniversalTime().ToString('o')}else{''}
                        OnlineCheckUTC=if ($ui.UpdateAt[$n]){$ui.UpdateAt[$n].ToUniversalTime().ToString('o')}else{''}
                        Image=$ui.Status[$n].ImageVersion;ClientManifestSHA256=$ui.Status[$n].ClientBuild
                    }
                }
            }
        }
        exportRehearsal {
            if (!$ui.Server){throw 'Use the management dashboard.'}
            foreach ($row in $ui.GameLedger){
                [pscustomobject][ordered]@{
                    ObservationUTC=$row.AtUTC;Seat=$row.Seat;Title=$row.Title;Image=$row.Image;ClientManifestSHA256=$row.ClientBuild;Build=$row.Build
                    BootUTC=[datetimeoffset]::FromUnixTimeSeconds([long]$row.BootId).UtcDateTime.ToString('o')
                    Step=$row.Step;OperatorResult=$row.Result;Method=$row.Method;DownloadMiB=$row.DownloadMiB;Minutes=$row.Minutes
                }
            }
        }
        exportInventory {
            foreach($seat in $ui.Seats){
                $id=Get-MaintenanceKey4 $seat
                $record=$ui.Servicing[$id]
                $state=Get-State $seat.Host
                $expired=$state -in 'Pending','Offline','Stale'
                if (!$record -and $ui.ExpiredService -and $ui.ExpiredService[$id]){
                    $record=$ui.ExpiredService[$id];$expired=$true
                }
                $scope=if ($expired){'Expired - export only'}else{'Recorded'}
                foreach($key in 'Hardware','ScanWindows','Journal'){
                    $snapshot=$record.$key
                    if (!$snapshot){continue}
                    $time=$snapshot.At.ToUniversalTime().ToString('o')
                    $rows=if ($snapshot.Ok -and $snapshot.Rows){$snapshot.Rows}
                        else{@{Name='Request';Status='Failed';Detail=$snapshot.Text}}
                    foreach ($row in $rows){
                        [pscustomobject][ordered]@{
                            Seat=$seat.Host;CheckedUTC=$time;Source=$key;Category=$row.Name;Status=$row.Status;Detail=$row.Detail
                            Reading=$state;Evidence=$scope;ClientManifestSHA256=$ui.Status[$seat.Host].ClientBuild
                        }
                    }
                }
            }
        }
        exportCsv {
            $n=$ui.Focus
            if ($ui.History[$n]){
                foreach ($point in $ui.History[$n].ToArray()){
                    $values=[ordered]@{Seat=$n;SampleUTC=[datetime]::new([long]$point.Stamp,[DateTimeKind]::Utc).ToString('o')}
                    foreach ($key in $metrics.Keys){$values[$key]=$point.$key}
                    [pscustomobject]$values
                }
            }
        }
        default {throw 'Unsupported report.'}
    }
}
function Write-Report4([string]$Path,[object[]]$Rows){
    $ErrorActionPreference='Stop'
    if (!$Rows.Count){throw 'No data to export.'}
    if ($Path -notmatch '^[A-Za-z]:\\[^:]+\.csv\z' -or [IO.Path]::GetFullPath($Path) -ine $Path){throw 'Choose a local CSV file.'}
    $parent=[IO.Path]::GetDirectoryName($Path)
    if (![IO.Directory]::Exists($parent)){throw 'Choose an existing folder.'}
    $part=$Path
    while ($part){
        if ((Test-Path -LiteralPath $part) -and ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint)){
            throw 'Choose a report destination without links.'
        }
        $part=[IO.Path]::GetDirectoryName($part)
    }
    $tmp=Join-Path $parent ('StationDesk-report-'+[guid]::NewGuid().ToString('N')+'.part')
    try {
        $Rows|ForEach-Object {
            $clean=[ordered]@{}
            foreach ($prop in $_.PSObject.Properties){
                $val=$prop.Value
                if ($val -is [string]){$val=Protect-ReportText4 $val -Table}
                $clean[$prop.Name]=$val
            }
            [pscustomobject]$clean
        }|Export-Csv -LiteralPath $tmp -NoTypeInformation -Encoding UTF8 -UseCulture -NoClobber
        if ([IO.File]::Exists($Path)){[IO.File]::Replace($tmp,$Path,[NullString]::Value)}
        else {[IO.File]::Move($tmp,$Path)}
    } finally {if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function Save-Report4([string]$kind) {
    if ($ui.Demo){throw 'Preview cannot export data.'}
    if ($kind -eq 'exportInventory' -and !$ui.Server -and !$ui.Admin){throw 'Use the administrator view for the hardware inventory.'}
    $lines=@(Get-ReportRows4 $kind)
    if (!$lines.Count){throw 'No data to export.'}
    $file=switch ($kind){exportCsv {"$($ui.Focus)-measurements"};exportLog {'activity'};exportInventory{'servicing'};exportGames{'games'};exportRehearsal{'rehearsal'};default{'readiness'}}
    $d=[Microsoft.Win32.SaveFileDialog]::new()
    $d.Filter='CSV table|*.csv';$d.FileName="StationDesk-$file-$(Get-Date -Format yyyyMMdd-HHmmss).csv"
    if(!$d.ShowDialog($w)){return}
    Write-Report4 $d.FileName $lines
    Notice "Saved $($lines.Count) rows to $($d.FileName)" $good
}
