#Requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('Server','Client')][string]$Role,[switch]$Elevated,[switch]$Quiet,
      [ValidatePattern('^[0-9a-fA-F]{64}\z')][string]$ManifestSHA256,[switch]$Repair)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework
. "$PSScriptRoot\Installation.ps1"
$source=Split-Path -Parent $PSScriptRoot
$engine=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$options='-NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File'
try {
    if (!$Role) {$Role=if ([IO.File]::Exists("$source\StationDesk.Server.exe")) {'Server'} else {'Client'}}
    $admin=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($Role -eq 'Client') {
        $destination='C:\Program Files\StationDesk'
        $menu=[Environment]::GetFolderPath('CommonPrograms')
        $desktop=[Environment]::GetFolderPath('CommonDesktopDirectory')
    } else {
        if ($admin) {throw 'Launch the server installer under the standard operator account.'}
        $destination=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'StationDesk\Application'
        $menu=[Environment]::GetFolderPath('Programs')
        $desktop=[Environment]::GetFolderPath('DesktopDirectory')
    }
    if (($Quiet -or $Elevated) -and !$ManifestSHA256){throw 'Supply the approved manifest SHA-256 for unattended or elevated setup.'}
    $items=Confirm-AppRelease4 $source $Role $ManifestSHA256 -Installed:($source -ieq $destination)
    $digest=$items['SHA256SUMS.txt']
    if (!$Quiet -and !$Elevated -and !$Repair -and $source -ine $destination -and [IO.Directory]::Exists($destination)){
        try {$null=Confirm-AppRelease4 $destination $Role -Installed}
        catch {
            if (![IO.File]::Exists("$destination\SHA256SUMS.txt") -or (Get-FileHash -LiteralPath "$destination\SHA256SUMS.txt").Hash -ine $digest){throw 'Use the matching original package to repair the current installation before upgrading.'}
            $Repair=$true
        }
    }
    $verb=if ($Repair){'Repair'}elseif ([IO.Directory]::Exists($destination)){'Update or verify'}else{'Install'}
    $autoFrames=$Role -eq 'Client' -and [IO.Directory]::Exists("$source\Studio\PresentMon")
    $captureText=if ($Role -eq 'Client'){' Enrolled PCs allow IPv4 ping on Ethernet from the reserved management addresses.'}
    if ($autoFrames){$captureText+=' A SYSTEM task runs PresentMon at User sign-in and cleans up completed HWiNFO recordings older than seven days.'}
    if (!$Quiet -and !$Elevated -and [Windows.MessageBox]::Show("$verb StationDesk $Role in $destination and add Start and desktop shortcuts? Close the app first. Previous versions are retained beside the installed folder. Event data stays separate.$captureText`r`n`r`nManifest SHA-256   $digest","StationDesk $Role",'YesNo','Question','No') -ne 'Yes'){return}
    if ($Role -eq 'Client' -and !$admin) {
        if ($Elevated -or $Quiet) {throw 'Administrator approval required for station setup.'}
        $arg="$options ""$PSCommandPath"" -Role Client -Elevated -ManifestSHA256 $digest"
        if ($Repair){$arg+=' -Repair'}
        try {$elevatedSetup=Start-Process -FilePath $engine -ArgumentList $arg -Verb RunAs -WindowStyle Hidden -Wait -PassThru}
        catch {if ($_.Exception.NativeErrorCode -eq 1223){return};throw}
        if ($elevatedSetup.ExitCode -ne 0){exit 1}
        return
    }
    if ($Role -eq 'Client'){
        $required=@{'12-Actions.ps1'='BB095B4930B37D25C757AC86544EA7F84B2345D5D28E62569B05A2D7C5297E8D';'12-Player.ps1'='24E1B7AF0DE7DAA471D539FC5E9FCF4897423D7EF42F549B755B9EF0D9786B7D'}
        foreach($key in $required.Keys){
            if ((Get-FileHash -LiteralPath "C:\Program Files\Station Maintenance\$key").Hash -cne $required[$key]){throw 'Install the compatible Station Maintenance files first.'}
        }
        if (Get-Process -Name cs2,VALORANT,VALORANT-Win64-Shipping,FortniteClient-Win64-Shipping -ErrorAction SilentlyContinue){throw 'Close the running game first.'}
    }
    $menu=Join-Path $menu 'StationDesk'
    $result=Install-AppTree4 $source $destination $Role $digest -Repair:$Repair -OnInstalled {
        if ($Role -eq 'Client'){
            . "$PSScriptRoot\SeatMap.ps1"
            $null=Get-StationData4 Incoming -Create
        }
        Set-AppShortcuts4 $desktop $menu $destination $Role
    }
    if ($Role -eq 'Client' -and [IO.File]::Exists('C:\Program Files\Station Maintenance\ManagementState.json')){
        # Configure only after setup commits. A provider problem must not
        # remove working station access or leave a task pointing into staging.
        try {
            . "$destination\Studio\Games.ps1"
            . "$destination\Studio\Sensors.ps1"
            if (Test-AutoSeat4){
                try {
                    . "$destination\Studio\ManagementPing.ps1"
                    Set-ManagementPing4
                    $result+=" Management ping verified."
                } catch {$result+=" Review management ping. $($_.Exception.Message)"}
                try {Initialize-HwInfoFolder4}
                catch {$result+=" Review the manual HWiNFO log folder permissions."}
            }
            if ($autoFrames){
                $sensors=Get-StationData4 Sensors
                if (Test-AutoCapture4 $sensors){
                    $task=Get-AutoTask4 (Get-AutoTaskSpec4)
                    if ($task -and $task.State -eq 'Running'){$null=Invoke-AutoControl4 $sensors -Stop}
                }
                $result+=" "+(Enable-AutoCapture4)
            }
        } catch {$result+=" Review automatic monitoring. $($_.Exception.Message)"}
    }
    if ($Quiet){Write-Output $result}
    else {[void][Windows.MessageBox]::Show("$result`r`nOpen StationDesk $Role from Start or the desktop.",'StationDesk','OK','Information')}
} catch {
    if ($Quiet){throw}
    [void][Windows.MessageBox]::Show($_.Exception.Message,"StationDesk $Role setup",'OK','Error')
    exit 1
}
