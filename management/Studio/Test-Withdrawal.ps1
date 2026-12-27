# Local teardown tests. No access, profile, launcher or registry operations.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\Withdrawal.ps1"
function Check-Teardown4($Condition,$Reason){if (!$Condition){throw $Reason}}
$base=Join-Path ([IO.Path]::GetTempPath()) ('StationDesk.Withdraw.'+[guid]::NewGuid().ToString('N'))
$stateDir="$base\StationDesk Data\Seats"
$null=[IO.Directory]::CreateDirectory($stateDir)
function Get-StationData4($child){if ($child -cne 'Seats'){throw 'Invalid fixture'};return $stateDir}
function Get-FieldInstall {return $base}
function Remove-ManagementPing4 {
    if ($script:registered){throw 'Only remove ping after withdrawal.'}
    $script:events+='Ping'
    if ($script:conflict){throw 'Not a managed rule.'}
}
function Remove-AutoCapture4 {
    if ($script:registered){throw 'Remove telemetry only after withdrawal.'}
    $script:events+='Sensors'
}
function Get-FieldStation {return @{Seat='PC-01';Enrolled=$script:registered}}
function Remove-FieldSshRetry($Seat) {
    if ($script:registered -or $Seat -cne 'PC-01') {throw 'Wrong task cleanup scope.'}
    $script:events+='SSH retry'
    if ($script:conflict) {throw 'Unexpected task.'}
}
function Unregister-FieldStation($Seat){
    if (!$script:permit){throw 'External session open.'}
    $script:registered=$false;$script:events+='Withdraw'
}
function Set-PlayerChrome4([bool]$Enable){
    if ($Enable -or $script:registered){throw 'Wrong operation.'}
    $script:events+='Chrome'
    if ($script:conflict){throw 'External policy conflict.'}
}
function Set-DriverPolicy4([bool]$Enable){
    if ($Enable -or $script:registered){throw 'Wrong operation.'}
    $script:events+='Driver'
}
function Invoke-FieldNotifications($Seat,$Mode){
    if ($Seat -cne 'PC-01' -or $Mode -cne 'Restore' -or $script:registered){throw 'Wrong notification scope.'}
    $script:events+='Notifications'
}
try {
    $script:events=@();$script:registered=$true;$script:permit=$false;$script:conflict=$true
    $sample="$stateDir\1765423980.$('A'*64).csv"
    [IO.File]::WriteAllText($sample,'fixture')
    [IO.File]::WriteAllText("$base\StationDeskNotifications.txt",'fixture')
    $reject=$false
    try {Invoke-StationWithdrawal4 PC-01|Out-Null}catch{$reject=$true}
    Check-Teardown4 ($reject -and !$events.Count -and [IO.File]::Exists($sample)) 'No cleanup on withdrawal error'
    $script:permit=$true
    $result=Invoke-StationWithdrawal4 PC-01
    Check-Teardown4 (!$result.Ok -and $result.Detail -like '*Chrome policy*' -and !$script:registered -and
        $result.Detail -like '*SSH boot retry task*' -and
        $result.Detail -like '*Management ping rule*' -and
        ($events -join ',') -ceq 'Withdraw,Ping,SSH retry,Sensors,Chrome,Driver,Notifications') 'Conflicts must not block other steps'
    $archived=@(Get-ChildItem -LiteralPath "$base\StationDesk Data" -Directory -Filter 'Withdrawn-Seats-*')
    Check-Teardown4 (![IO.Directory]::Exists($stateDir) -and $archived.Count -eq 1 -and @(Get-ChildItem -LiteralPath $archived[0].FullName -File).Count -eq 1) 'Deactivate previous assignments'
    $script:conflict=$false
    $result=Restore-StationEvent4 PC-01
    Check-Teardown4 ($result.Ok -and @($events|Where-Object {$_ -ceq 'Withdraw'}).Count -eq 1) 'No duplicate withdrawal'
    $null=[IO.Directory]::CreateDirectory($stateDir)
    [IO.File]::WriteAllText("$stateDir\unrelated.txt",'Keep')
    $review=Restore-StationEvent4 PC-01
    Check-Teardown4 (!$review.Ok -and $review.Detail -like '*Steam seat list*' -and [IO.File]::Exists("$stateDir\unrelated.txt")) 'Preserve unexpected files'
    'PASS withdrawal ordering, partial cleanup, retry without re-enrollment, previous assignments, unrelated data'
} finally {
    if ([IO.Path]::GetDirectoryName($base) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or [IO.Path]::GetFileName($base) -cnotmatch '^StationDesk\.Withdraw\.[a-f0-9]{32}\z' -or
        ([IO.File]::GetAttributes($base) -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid withdrawal fixture path.'}
    Remove-Item -LiteralPath $base -Recurse -Force
}
