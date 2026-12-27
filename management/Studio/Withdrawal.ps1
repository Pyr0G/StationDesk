# Withdrawal is a physical-console action. A policy conflict must not leave
# remote access enabled. Preserve any modified user or administrator settings.
function Disable-SeatMap4 {
    $root=Get-StationData4 Seats
    if (![IO.Directory]::Exists($root)){return}
    Assert-StudioGamePath $root -Folder
    $parent=[IO.Path]::GetDirectoryName($root)
    if ([IO.Path]::GetFileName($root) -cne 'Seats' -or
        [IO.Path]::GetFileName($parent) -cne 'StationDesk Data'){throw 'Verify the event assignment folder locally.'}
    foreach ($item in [IO.Directory]::EnumerateFileSystemEntries($root)){
        if ([IO.Path]::GetFileName($item) -cnotmatch '^(?:[1-9][0-9]{9}\.[A-F0-9]{64}\.csv|pending-[a-f0-9]{32})\z'){
            throw 'Unexpected seat data. Review the assignment folder locally.'
        }
        Assert-StudioGamePath $item
    }
    $archive=[IO.Path]::Combine($parent,'Withdrawn-Seats-'+[guid]::NewGuid().ToString('N'))
    if ([IO.Path]::GetFullPath($archive) -cne $archive -or [IO.Path]::GetDirectoryName($archive) -cne $parent){throw 'Unexpected archive location.'}
    [IO.Directory]::Move($root,$archive)
    if ([IO.Directory]::Exists($root) -or ![IO.Directory]::Exists($archive)){throw 'Confirm assignment deactivation locally.'}
}
function Restore-StationEvent4([string]$Seat) {
    $state=Get-FieldStation
    if ($state.Seat -cne $Seat -or $state.Enrolled){throw 'Withdraw the matching station before completing cleanup.'}
    $review=@()
    try {Remove-ManagementPing4}catch{$review+='Management ping rule'}
    try {Remove-FieldSshRetry $Seat}catch{$review+='SSH boot retry task'}
    try {Remove-AutoCapture4}catch{$review+='Automatic game telemetry'}
    try {Disable-SeatMap4}catch{$review+='Steam seat list'}
    try {$null=Set-PlayerChrome4 $false}catch{$review+='Chrome policy'}
    try {$null=Set-DriverPolicy4 $false}catch{$review+='Windows driver policy'}
    try {
        $path=Join-Path (Get-FieldInstall) 'StationDeskNotifications.txt'
        if ([IO.File]::Exists($path)){$null=Invoke-FieldNotifications -Seat $Seat -Mode Restore}
    } catch {$review+='User notifications'}
    $text=if ($review.Count){"Still needs local review. $($review -join ', '). Close Chrome and check for external changes before retrying cleanup."}
        else{'Seat assignments deactivated. Temporary policies and saved notification settings checked.'}
    return [pscustomobject]@{Ok=(!$review.Count);Detail="$Seat event access withdrawn. $text Restart and confirm SSH and RDP are closed before retirement."}
}
function Invoke-StationWithdrawal4([string]$Seat){
    $null=Unregister-FieldStation $Seat
    return Restore-StationEvent4 $Seat
}
