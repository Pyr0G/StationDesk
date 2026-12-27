#requires -Version 5.1
# Launch from the trusted Ventoy data SSD after wpeinit. No disk commands here.
# Stage 16 retains its own safety checks, disk confirmation and masked password prompts.
[CmdletBinding()]
param([switch]$Console)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'

function Assert-PeItem([string]$Path,[bool]$Directory,[string]$Hash) {
    $item=Get-Item -LiteralPath $Path -Force
    if ($item.PSIsContainer -ne $Directory -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Unexpected file type or link at $Path."
    }
    if ($Hash -and (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Hash) {
        throw "Checksum mismatch at $Path. Use the verified media."
    }
}

function Get-PeKit([string]$Kit) {
    # Never use manifest entries as paths. Only these station files can leave the SSD.
    $files=@('Field/Station.ps1','Field/StationDesk.ps1','Field/View.xaml',
             'Field/Chrome.ps1','Field/Diagnostics.ps1','Field/PlayerTools.ps1','Field/Notifications.ps1','Field/RemoteDesktop.ps1',
             'Station/12-Management.ps1','Station/Set-StationSshStartup.ps1','Field/Player.cmd','Field/Station.cmd')
    foreach ($folder in $Kit,"$Kit\Field","$Kit\Station") {Assert-PeItem $folder $true}
    $manifest=Join-Path $Kit 'SHA256SUMS.txt'
    Assert-PeItem $manifest $false
    $lines=[IO.File]::ReadAllLines($manifest)
    $payload=[ordered]@{}
    foreach ($name in $files+@('Field/PE.cmd','Field/PE.ps1')) {
        $pattern='^([a-f0-9]{64})  '+[regex]::Escape($name)+'\z'
        $rows=@($lines -imatch $pattern)
        if ($rows.Count -ne 1 -or $rows[0] -cnotmatch $pattern) {throw "Missing or ambiguous manifest entry for $name."}
        $hash=$Matches[1]
        Assert-PeItem (Join-Path $Kit $name) $false $hash
        if ($name -in $files) {$payload[$name]=$hash}
    }
    return $payload
}

function Invoke-PeStage([ValidateSet('Inspect','Deploy','Accounts')][string]$Mode) {
    Assert-PeItem $media $true
    # Pinned to the physical Stage 16 media release. Its own code rechecks all other inputs.
    Assert-PeItem "$media\SHA256SUMS.txt" $false 'C8F676503801680AE1579468E6E42D239E9E7E61BE841AA936EA1ACFD334836F'
    $entry=Join-Path $media 'Deploy-Station.ps1'
    Assert-PeItem $entry $false 'BF811C08ACF4C960788A07B191DC9B4EC15B41BCD8B77AE336144CABF40AC6A9'
    & $entry -Mode $Mode | Out-Host
}

function Assert-PeTarget($Record) {
    Update-HostStorageCache
    $source=Get-Partition -DriveLetter $media[0] | Get-Disk
    $part=Get-Partition -DriveLetter W
    $disk=$part | Get-Disk
    if (@(Get-Disk).Count -ne 2 -or $source.BusType -ne 'USB' -or
        !$source.UniqueId -or $source.UniqueId -cne $Record.Media -or $source.Number -eq $disk.Number -or
        !$disk.UniqueId -or !$disk.SerialNumber -or $disk.UniqueId -cne $Record.Disk -or $disk.SerialNumber -cne $Record.Serial -or
        $disk.BusType -notin 'NVMe','SATA' -or $disk.PartitionStyle -ne 'GPT' -or
        $disk.IsBoot -or $disk.IsSystem -or $disk.IsOffline -or $disk.IsReadOnly -or $disk.HealthStatus -ne 'Healthy' -or
        [guid]$disk.Guid -eq [guid]::Empty -or [guid]$disk.Guid -ne [guid]$Record.Guid -or
        $part.PartitionNumber -ne 3 -or [guid]$part.Guid -eq [guid]::Empty -or [guid]$part.Guid -ne [guid]$Record.Partition -or
        $Record.Image -cne 'C6F41BFDA6DF5F0985D55CB29E8F9E062ED1634CEE9F6C9305D8383BFE6AFE3A') {
        throw 'The verified Stage 16 source, Windows partition or disk changed. Stop.'
    }
}

function Install-PeStation($Record,$Payload) {
    Assert-PeTarget $Record
    $base='W:\Program Files'
    $final=Join-Path $base 'StationDesk Field'
    Assert-PeItem $base $true
    if (Test-Path -LiteralPath $final) {throw "Already present at $final. No overwrite."}
    $pending=Join-Path $base ('StationDesk.pending-'+[guid]::NewGuid().ToString('N'))
    foreach ($dir in $pending,"$pending\Field","$pending\Station") {
        $null=New-Item -ItemType Directory -Path $dir
        Assert-PeItem $dir $true
    }
    foreach ($name in $Payload.Keys) {
        $target=Join-Path $pending $name
        $from=Join-Path $kit $name
        Assert-PeItem $from $false $Payload[$name]
        [IO.File]::Copy($from,$target,$false)
        Assert-PeItem $target $false $Payload[$name]
    }
    # Publish only a complete verified directory. Never replace existing tools.
    Assert-PeTarget $Record
    foreach ($dir in $base,$pending,"$pending\Field","$pending\Station") {Assert-PeItem $dir $true}
    [IO.Directory]::Move($pending,$final)
    Write-Host 'PASS Station GUI installed. After setup, open C:\Program Files\StationDesk Field\Field\Station.cmd.'
}

function Stop-PeMachine {
    & "$env:SystemRoot\System32\wpeutil.exe" shutdown
    if ($LASTEXITCODE) {throw 'WinPE shutdown failed. Check the console.'}
}

function Confirm-PeStep([string]$Title,[string]$Question) {
    Write-Host ('StationDesk   /   '+$Title) -ForegroundColor Cyan
    Write-Host $Question
    if (!$script:Console) {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $answer=[System.Windows.Forms.MessageBox]::Show($Question,('StationDesk   /   '+$Title),'YesNo','Question','Button2')
            return $answer -eq 'Yes'
        } catch {
            $script:Console=$true
            Write-Host 'Using the console on this WinPE build.'
        }
    }
    return (Read-Host 'Continue [y/N]') -eq 'y'
}

function Start-FieldDeployment {
    $payload=Get-PeKit $kit
    if (!(Confirm-PeStep '1   Inspect' 'Check media and inspect storage without writing to the destination disk?')) {return}
    Invoke-PeStage Inspect
    if (!(Confirm-PeStep '2   Deploy' 'Only proceed for an authorized, empty RAW disk. Have you checked the physical inventory, backups and target serial? Confirm the exact serial and disk again in the console.')) {
        Write-Host 'Stopped after inspection. No deployment requested.'
        return
    }
    Invoke-PeStage Deploy
    $marker='X:\Windows\Temp\Event16.applied'
    Assert-PeItem $marker $false
    # Accounts independently validates this record and consumes the marker on success.
    $record=Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
    if (!(Confirm-PeStep '3   Accounts' 'Assign the unused PC label and enter the event Administrator password twice in the console? Stay in WinPE until staging succeeds.')) {
        throw "Accounts pending. Stay in WinPE and run $media\Accounts.cmd before shutdown. Use the manual station procedure."
    }
    Invoke-PeStage Accounts
    if (Test-Path -LiteralPath $marker) {throw 'Accounts did not complete. Remain in WinPE.'}
    Assert-PeTarget $record
    Assert-PeItem 'W:\Windows\Panther\unattend.xml' $false
    Assert-PeItem 'W:\Windows\Setup\StationProvision.xml' $false
    if (Confirm-PeStep '4   Station tools' 'Install the verified station GUI on this deployed PC? Choose No only for the manual post-boot procedure.') {
        Install-PeStation $record $payload
    }
    Write-Host 'Keep this machine under administrator control until setup and local account checks finish.'
    if (Confirm-PeStep '5   Power off' 'Shut down now? After power-off detach the external SSD before starting Windows.') {
        Stop-PeMachine
    } else {
        Write-Host 'Run wpeutil shutdown when ready. Detach the SSD after power-off.'
    }
}

if ($env:SystemDrive -ne 'X:' -or $PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
    !(Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -or ![Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) {
    throw 'Use this launcher only in x64 Windows PE after wpeinit.'
}
if ($PSScriptRoot -notmatch '^[A-Z]:\\StationDesk\\Field\z') {throw 'Expected the StationDesk\Field folder at the root of the trusted Stage 16 SSD.'}
$kit=Split-Path -Parent $PSScriptRoot
$media=$PSScriptRoot.Substring(0,3)+'Event16'
Start-FieldDeployment
