#requires -Version 5.1
<#
.SYNOPSIS
  Make read-only Windows inventories and compare two captures.
.DESCRIPTION
  Run Capture in elevated 64-bit Windows PowerShell as the account to inspect.
  Compare is local and can run without elevation. Configuration is never applied.
  Optional O&O inputs are user-exported .cfg files. They are never executed.
#>
[CmdletBinding(DefaultParameterSetName='Capture')]
param(
    [Parameter(ParameterSetName='Capture', Mandatory=$true)]
    [string]$Capture,
    [Parameter(ParameterSetName='Capture')][string]$OOCfg,
    [Parameter(ParameterSetName='Diff',Mandatory=$true)][string]$Before,
    [Parameter(ParameterSetName='Diff',Mandatory=$true)][string]$After,
    [Parameter(ParameterSetName='Diff',Mandatory=$true)][string]$Report,
    [Parameter(ParameterSetName='Diff')][string]$BeforeCfg,
    [Parameter(ParameterSetName='Diff')][string]$AfterCfg
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$entries=@{}
$failures=New-Object 'System.Collections.Generic.List[object]'

function Add-Entry([string]$Section,[string]$Key,[string]$Value) {
    $id=$Section+[char]31+$Key
    if ($entries.ContainsKey($id)) {throw "Duplicate entry in $Section / $Key"}
    $entries[$id]=[pscustomobject]@{Section=$Section; Key=$Key; Value=$Value}
}
function Add-Issue([string]$Section,[string]$Message) {
    $failures.Add([pscustomobject]@{Section=$Section; Message=$Message})
}
function Read-OOFile([string]$Path) {
    $items=@{}
    $full=(Get-Item -LiteralPath $Path -ErrorAction Stop).FullName
    foreach($line in [IO.File]::ReadAllLines($full)){
        if ($line -match '^\s*(#.*)?$') {continue}
        if ($line -notmatch '^\s*([A-Za-z]+\d+)\s+([+-])(?:\s*(?:#.*)?)?$') {throw "Unrecognized O&O entry in $Path"}
        $code=$Matches[1].ToUpperInvariant()
        $state=$Matches[2]
        if ($items.ContainsKey($code)) {throw "Duplicate O&O ID $code"}
        $items[$code]=[pscustomobject]@{Section='O&O'; Key=$code; Value=$state}
    }
    if ($items.Count -eq 0){throw "No switches in $Path"}
    return $items.Values
}
function Write-Artifact([string]$FileName,[string]$Content) {
    $dest=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($FileName)
    $stream=[IO.File]::Open($dest,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{
        $writer=[IO.StreamWriter]::new($stream,[Text.UTF8Encoding]::new($true))
        try {$writer.WriteLine($Content)} finally {$writer.Dispose()}
    }finally{$stream.Dispose()}
    Write-Host "Saved $dest"
}
function Get-Inventory([string]$Source,[string]$ExtraCfg) {
    $doc=Get-Content -Raw -Encoding UTF8 -LiteralPath $Source | ConvertFrom-Json
    if ($doc.Schema -ne 'WindowsBaseline/1' -or -not $doc.Entries){throw "Invalid inventory in $Source"}
    $map=@{}
    $rows=@($doc.Entries)
    if ($ExtraCfg){$rows=@($rows | Where-Object Section -ne 'O&O')+@(Read-OOFile $ExtraCfg)}
    foreach($row in $rows) {
        if (-not $row.Section -or -not $row.Key -or $null -eq $row.Value) {throw "Incomplete record in $Source"}
        $id=[string]$row.Section+[char]31+[string]$row.Key
        if ($map.ContainsKey($id)) {throw "Duplicate record in $Source"}
        $map[$id]=$row
    }
    return [pscustomobject]@{Items=$map; Warnings=$doc.Issues; Time=$doc.TimeUtc; Context=$doc.Context}
}
function Format-Cell([string]$Value) {
    return (($Value -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;' -replace '\|','&#124;' -replace '\r?\n',' ' -replace '\x60','&#96;' -replace '\*','&#42;') -replace '\[','&#91;')
}
function Compare-Inventory {
    if($Report -notmatch '\.md$'){throw 'Choose a .md report.'}
    if([bool]$BeforeCfg -ne [bool]$AfterCfg){throw 'Supply both BeforeCfg and AfterCfg, or neither.'}
    $left=Get-Inventory $Before $BeforeCfg
    $right=Get-Inventory $After $AfterCfg
    $notes=New-Object 'System.Collections.Generic.List[string]'
    $skip=@{}
    foreach ($side in @($left,$right)){
        foreach ($warning in $side.Warnings) {
            $notes.Add(('{0} / {1} / {2}' -f $side.Time,$warning.Section,$warning.Message))
            $skip[$warning.Section]=$true
            if ($warning.Section -like 'AppX *'){$skip['Presence']=$true}
        }
    }
    if ($left.Context -and $right.Context -and $left.Context -ne $right.Context){
        $notes.Add('The machine or account changed. Current-user differences may be unrelated to updates.')
    }
    $ooL=@($left.Items.Values | Where-Object Section -eq 'O&O').Count
    $ooR=@($right.Items.Values | Where-Object Section -eq 'O&O').Count
    if (!$ooL -or !$ooR) {
        $skip['O&O']=$true
        $notes.Add('No pair of O&O exports was supplied. Switch comparison omitted.')
    }
    $counts=@{Added=0;Removed=0;Changed=0;Unchanged=0}
    $changes=New-Object 'System.Collections.Generic.List[object]'
    $ids=@($left.Items.Keys)+@($right.Items.Keys)
    foreach ($id in ($ids | Sort-Object -Unique)){
        $a=$left.Items[$id]
        $b=$right.Items[$id]
        $row=if ($null -ne $a){$a}else{$b}
        if ($skip.ContainsKey($row.Section)){continue}
        $action=if($null -eq $a){'Added'}elseif($null -eq $b){'Removed'}elseif([string]$a.Value -cne [string]$b.Value){'Changed'}else{'Unchanged'}
        $counts[$action]++
        if ($action -ne 'Unchanged'){
            $changes.Add([pscustomobject]@{Section=$row.Section; Key=$row.Key; Change=$action; Before=$a.Value; After=$b.Value})
        }
    }
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('# Windows baseline comparison')
    $lines.Add('')
    $lines.Add("Compared $($left.Time) with $($right.Time) (UTC).")
    $lines.Add('')
    $lines.Add('| Added | Removed | Changed | Unchanged |')
    $lines.Add('| ---: | ---: | ---: | ---: |')
    $lines.Add("| $($counts.Added) | $($counts.Removed) | $($counts.Changed) | $($counts.Unchanged) |")
    $lines.Add('')
    if ($ooL -and $ooR) {
        $ooDiff=@($changes | Where-Object Section -eq 'O&O').Count
        $lines.Add("O&O exports contained $ooL and $ooR switches. Differences by ID and switch position total $ooDiff.")
        $lines.Add('')
    }
    if ($notes.Count) {
        $lines.Add('## Coverage notes')
        $lines.Add('')
        foreach($item in $notes){$lines.Add('- '+(Format-Cell $item))}
        $lines.Add('')
        $lines.Add('Sections with collection failures are excluded from totals to avoid false removals.')
        $lines.Add('')
    }
    if($changes.Count -eq 0){$lines.Add('No differences in the compared sections.')}
    foreach ($group in ($changes | Group-Object Section | Sort-Object Name)){
        $lines.Add('## '+(Format-Cell $group.Name))
        $lines.Add('')
        $lines.Add('| Item | Change | Before | After |')
        $lines.Add('| --- | --- | --- | --- |')
        foreach ($row in $group.Group) {
            $lines.Add(('| {0} | {1} | {2} | {3} |' -f (Format-Cell $row.Key),$row.Change,(Format-Cell $row.Before),(Format-Cell $row.After)))
        }
        $lines.Add('')
    }
    Write-Artifact $Report ($lines -join [Environment]::NewLine)
    Write-Host "Differences $($changes.Count) / coverage notes $($notes.Count)"
}


function Read-SoftwareState {
    # Keep one stable record even when several package versions or user instances coexist.
    $inventoryRows = @{}
    function Save-InventoryRow([string]$area, [string]$label, [string]$detail) {
        if ([string]::IsNullOrWhiteSpace($label)) { $label = '(default)' }
        $label = $label -replace 'S-1-\d+(?:-\d+){2,}', '<sid>'
        $label = $label -replace '(?i)[a-z]:\\Users\\[^\\]+', '<profile>'
        foreach ($identityPart in @($env:USERNAME, $env:COMPUTERNAME)) {
            if ($identityPart -and $identityPart.Length -ge 3) {
                $label = $label -replace ('(?<![a-z0-9])' + [regex]::Escape($identityPart) + '(?![a-z0-9])'), '<local>'
            }
        }
        if (-not $inventoryRows.ContainsKey($area)) { $inventoryRows[$area] = @{} }
        if (-not $inventoryRows[$area].ContainsKey($label)) { $inventoryRows[$area][$label] = @() }
        $inventoryRows[$area][$label] += $detail
    }

    try {
        $osKey = Get-Item -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        foreach ($field in @('EditionID','DisplayVersion','CurrentBuild','UBR')) {
            Save-InventoryRow 'Windows' $field ($osKey.GetValue($field, 'Unknown'))
        }
    } catch { Add-Issue -Section 'Windows' -Message $_.Exception.Message }
    try {
        # QFE omits some servicing activity. Build + UBR are recorded separately.
        foreach ($fix in (Get-CimInstance -ClassName Win32_QuickFixEngineering -ErrorAction Stop)) {
            if ($fix.HotFixID -match '^KB\d+$') { Save-InventoryRow 'Installed KBs' $fix.HotFixID 'Present' }
        }
    } catch { Add-Issue -Section 'Installed KBs' -Message $_.Exception.Message }

    $roots = [ordered]@{
        'Machine64' = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion'
        'Machine32' = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion'
        'User'      = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion'
        'User32'    = 'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion'
    }
    $hasher = [Security.Cryptography.SHA256]::Create()
    try {
        foreach ($scope in $roots.Keys) {
            $basePath = $roots[$scope]
            $area = "Programs $scope"
            try {
                $path = "$basePath\Uninstall"
                if (Test-Path -LiteralPath $path -ErrorAction Stop) {
                    foreach ($app in (Get-ChildItem -LiteralPath $path -ErrorAction Stop)) {
                        $name = [string]$app.GetValue('DisplayName')
                        if (-not [string]::IsNullOrWhiteSpace($name)) {
                            Save-InventoryRow $area $name ($app.GetValue('DisplayVersion', 'Present'))
                        }
                    }
                }
            } catch { Add-Issue -Section $area -Message $_.Exception.Message }
            foreach ($branch in @('Run','RunOnce','Explorer\StartupApproved\Run','Explorer\StartupApproved\Run32','Explorer\StartupApproved\StartupFolder')) {
                $area = "Startup $scope"
                try {
                    $path = "$basePath\$branch"
                    if (-not (Test-Path -LiteralPath $path -ErrorAction Stop)) { continue }
                    $key = Get-Item -LiteralPath $path -ErrorAction Stop
                    foreach ($name in $key.GetValueNames()) {
                        $raw = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                        if ($branch -like 'Explorer\*') {
                            # The first DWORD is the flag. Ignore volatile timestamps.
                            $detail = 'Unknown'
                            if (($raw -is [byte[]]) -and $raw.Length -ge 4) {
                                $detail = 'Flag ' + [BitConverter]::ToUInt32($raw, 0)
                            }
                        } else {
                            # Detect command changes without storing paths, arguments or tokens.
                            $hash = $hasher.ComputeHash([Text.Encoding]::UTF8.GetBytes([string]$raw))
                            $detail = 'SHA256 ' + [BitConverter]::ToString($hash).Replace('-','')
                        }
                        Save-InventoryRow $area "$branch\$name" $detail
                    }
                } catch { Add-Issue -Section $area -Message $_.Exception.Message }
            }
        }
    } finally { $hasher.Dispose() }
    foreach ($folder in @('Startup','CommonStartup')) {
        try {
            $directory = [Environment]::GetFolderPath([Environment+SpecialFolder]$folder)
            if ($directory -and (Test-Path -LiteralPath $directory -ErrorAction Stop)) {
                foreach ($file in (Get-ChildItem -LiteralPath $directory -Force -File -ErrorAction Stop)) {
                    if ($file.Name -ne 'desktop.ini') { Save-InventoryRow 'Startup folders' "$folder\$($file.Name)" 'Present' }
                }
            }
        } catch { Add-Issue -Section 'Startup folders' -Message $_.Exception.Message }
    }

    $watchedApps = @('Microsoft.Paint','Microsoft.Copilot','Microsoft.MicrosoftOfficeHub','Microsoft.OneDriveSync')
    foreach ($kind in @('Current user','All users','Provisioned')) {
        $area = "AppX $kind"
        try {
            $present = @{}
            if ($kind -eq 'Provisioned') {
                foreach ($pkg in (Get-AppxProvisionedPackage -Online -ErrorAction Stop)) {
                    $present[$pkg.DisplayName] = $true
                    Save-InventoryRow $area $pkg.DisplayName ([string]$pkg.Version + ' ' + [string]$pkg.Architecture)
                }
            } else {
                $query = @{ ErrorAction = 'Stop' }
                if ($kind -eq 'All users') { $query.AllUsers = $true }
                foreach ($pkg in (Get-AppxPackage @query)) {
                    $detail = [string]$pkg.Version + ' ' + [string]$pkg.Architecture
                    $installed = $true
                    if ($kind -eq 'All users' -and $pkg.PackageUserInformation) {
                        $states = @($pkg.PackageUserInformation | ForEach-Object { [string]$_.InstallState } | Sort-Object -Unique)
                        $detail += ' ' + ($states -join ',')
                        $installed = $states -contains 'Installed'
                    }
                    if ($installed) { $present[$pkg.Name] = $true }
                    Save-InventoryRow $area $pkg.Name $detail
                }
            }
            foreach ($name in $watchedApps) {
                Save-InventoryRow 'Presence' "$kind / $name" ($present.ContainsKey($name))
            }
        } catch { Add-Issue -Section $area -Message $_.Exception.Message }
    }
    $programRoots = @($env:ProgramFiles, [Environment]::GetEnvironmentVariable('ProgramFiles(x86)'), $env:LOCALAPPDATA) |
        Where-Object { $_ } | Sort-Object -Unique
    $binaries = [ordered]@{
        'Edge browser' = 'Microsoft\Edge\Application\msedge.exe'
        'Edge updater' = 'Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe'
        'OneDrive'     = 'Microsoft OneDrive\OneDrive.exe'
        'OneDrive (per user)' = 'Microsoft\OneDrive\OneDrive.exe'
    }
    foreach ($appName in $binaries.Keys) {
        try {
            $found = $false
            foreach ($path in $programRoots) {
                if (Test-Path -LiteralPath (Join-Path $path $binaries[$appName]) -PathType Leaf -ErrorAction Stop) {
                    $found = $true
                }
            }
            Save-InventoryRow 'Presence' "$appName executable" $found
        } catch { Add-Issue -Section 'Presence' -Message $_.Exception.Message }
    }
    try {
        $found = $false
        foreach ($path in $programRoots) {
            $target = Join-Path $path 'Microsoft\EdgeWebView\Application'
            if (-not (Test-Path -LiteralPath $target -ErrorAction Stop)) { continue }
            foreach ($dir in (Get-ChildItem -LiteralPath $target -Directory -ErrorAction Stop)) {
                if ($dir.Name -match '^\d+(?:\.\d+){3}$' -and
                    (Test-Path -LiteralPath (Join-Path $dir.FullName 'msedgewebview2.exe') -PathType Leaf -ErrorAction Stop)) {
                    $found = $true
                    Save-InventoryRow 'Presence' 'WebView2 versions on disk' $dir.Name
                }
            }
        }
        Save-InventoryRow 'Presence' 'WebView2 executable' $found
    } catch { Add-Issue -Section 'Presence' -Message $_.Exception.Message }

    try {
        foreach ($task in (Get-ScheduledTask -ErrorAction Stop)) {
            $label = $task.TaskPath + $task.TaskName
            if ($label -match '^\\MicrosoftEdgeUpdateTaskMachine(Core|UA)\{[a-f0-9-]+\}$') {
                $label = $label -replace '\{[a-f0-9-]+\}$',''
            }
            $mode = if ($task.Settings.Enabled) { 'Enabled' } else { 'Disabled' }
            Save-InventoryRow 'Scheduled tasks' $label $mode
        }
    } catch { Add-Issue -Section 'Scheduled tasks' -Message $_.Exception.Message }
    try {
        foreach ($service in (Get-CimInstance -ClassName Win32_Service -ErrorAction Stop)) {
            $name = $service.Name
            if ($name -match '^(.+)_[0-9a-f]{4,}$') {
                $template = $Matches[1]
                if (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$template") {
                    $name = $template + '_<instance>'
                }
            }
            $mode = [string]$service.StartMode
            if ($mode -eq 'Auto' -and $service.PSObject.Properties['DelayedAutoStart'] -and $service.DelayedAutoStart) {
                $mode = 'Auto (delayed)'
            }
            Save-InventoryRow 'Services' $name $mode
        }
    } catch { Add-Issue -Section 'Services' -Message $_.Exception.Message }
    foreach ($area in ($inventoryRows.Keys | Sort-Object)) {
        foreach ($label in ($inventoryRows[$area].Keys | Sort-Object)) {
            $details = ($inventoryRows[$area][$label] | Sort-Object -Unique) -join ' | '
            Add-Entry -Section $area -Key $label -Value $details
        }
    }
}

function Read-ProfileState {
    # Allow-listed values only. Keep an unset policy distinct from an explicit zero.
    $userRoot = 'HKEY_CURRENT_USER\Software\Microsoft'
    $machineRoot = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft'
    $cvRoot = "$userRoot\Windows\CurrentVersion"
    $explorer = "$cvRoot\Explorer"
    $userPolicy = 'HKEY_CURRENT_USER\Software\Policies\Microsoft'
    $machinePolicy = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft'
    $control = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control'
    $binIcon = '{645FF040-5081-101B-9F08-00AA002F954E}'
    $settings = [ordered]@{
        "$explorer\Advanced" = 'Hidden ShowSuperHidden HideFileExt HideDrivesWithNoMedia MultiTaskingAltTabFilter IsBatteryPercentageEnabled Start_TrackDocs Start_IrisRecommendations Start_AccountNotifications TaskbarAl ShowTaskViewButton TaskbarDa IsEnabled ShowSyncProviderNotifications'
        "$explorer\Advanced\TaskbarDeveloperSettings" = 'TaskbarEndTask'
        "$explorer\CabinetState" = 'FullPath'
        $explorer = 'ShowRecent ShowFrequent'
        "$explorer\HideDesktopIcons\NewStartPanel" = $binIcon
        "$explorer\HideDesktopIcons\ClassicStartMenu" = $binIcon
        "$explorer\Accent" = 'AccentColorMenu StartColorMenu AccentPalette'
        "$cvRoot\Start" = 'ShowFrequentList ShowRecentList VisiblePlaces'
        "$cvRoot\Search" = 'SearchboxTaskbarMode'
        "$cvRoot\SearchSettings" = 'IsMSACloudSearchEnabled IsAADCloudSearchEnabled IsDeviceSearchHistoryEnabled'
        "$cvRoot\StorageSense\Parameters\StoragePolicy" = '01'
        "$cvRoot\CDP" = 'NearShareChannelUserAuthzPolicy'
        "$cvRoot\Mobility" = 'CrossDeviceEnabled PhoneLinkEnabled OptedIn'
        "$cvRoot\CrossDeviceResume\Configuration" = 'IsResumeAllowed'
        "$cvRoot\GameDVR" = 'HistoricalCaptureEnabled AppCaptureEnabled'
        "$cvRoot\Themes\Personalize" = 'AppsUseLightTheme SystemUsesLightTheme EnableTransparency ColorPrevalence'
        "$cvRoot\ContentDeliveryManager" = 'RotatingLockScreenEnabled RotatingLockScreenOverlayEnabled SystemPaneSuggestionsEnabled SubscribedContent-338387Enabled SubscribedContent-338388Enabled SubscribedContent-338389Enabled'
        "$cvRoot\Lock Screen" = 'LockScreenWidgetsEnabled'
        "$cvRoot\Notifications\Settings" = 'NOC_GLOBAL_SETTING_ALLOW_TOASTS_ABOVE_LOCK'
        "$cvRoot\AdvertisingInfo" = 'Enabled'
        "$userRoot\Windows\DWM" = 'ColorPrevalence EnableWindowColorization AccentColor ColorizationColor ColorizationAfterglow'
        "$userRoot\Clipboard" = 'EnableClipboardHistory'
        "$userRoot\Lighting" = 'AmbientLightingEnabled ControlledByForegroundApp'
        "$userRoot\GameBar" = 'AutoGameModeEnabled UseNexusForGameBarEnabled GamepadNexusChordEnabled'
        "$userRoot\DirectX\UserGpuPreferences" = 'DirectXUserGlobalSettings'
        'HKEY_CURRENT_USER\System\GameConfigStore' = 'GameDVR_Enabled'
        'HKEY_CURRENT_USER\Control Panel\Mouse' = 'MouseSpeed MouseThreshold1 MouseThreshold2'
        'HKEY_CURRENT_USER\Control Panel\Accessibility\StickyKeys' = 'Flags'
        'HKEY_CURRENT_USER\Control Panel\Desktop' = 'WallPaper'
        "$userPolicy\Windows\Explorer" = 'ShowRunAsDifferentUserInStart'
        "$control\FileSystem" = 'LongPathsEnabled'
        "$control\Terminal Server" = 'fDenyTSConnections'
        "$control\Session Manager\Power" = 'HiberbootEnabled'
        "$control\Power\User\PowerSchemes" = 'ActiveOverlayAcPowerScheme ActiveOverlayDcPowerScheme'
        "$machineRoot\Windows\Windows Error Reporting" = 'Disabled'
        "$machineRoot\Windows\CurrentVersion\Policies\System" = 'EnableLUA ConsentPromptBehaviorAdmin PromptOnSecureDesktop'
        "$machinePolicy\Windows\System" = 'EnableAppUriHandlers DisableLogonBackgroundImage AllowClipboardHistory AllowCrossDeviceClipboard EnableActivityFeed PublishUserActivities UploadUserActivities EnableMmx EnableSmartScreen'
        "$machinePolicy\Windows\TabletPC" = 'PreventHandwritingDataSharing'
        "$machinePolicy\Windows\AppCompat" = 'DisableInventory DisableInstallTracing'
        "$machinePolicy\Windows\OneDrive" = 'DisableFileSyncNGSC'
        "$machinePolicy\Windows\DataCollection" = 'AllowTelemetry'
        "$machinePolicy\Windows\DeliveryOptimization" = 'DODownloadMode'
        "$machinePolicy\Windows\WindowsUpdate\AU" = 'NoAutoUpdate AUOptions'
        "$machinePolicy\Windows\WindowsUpdate" = 'ExcludeWUDriversInQualityUpdate DisableWindowsUpdateAccess'
        "$machinePolicy\WindowsStore" = 'AutoDownload RemoveWindowsStore'
        "$machinePolicy\Windows NT\Terminal Services" = 'fAllowToGetHelp'
        "$machinePolicy\Windows NT\SystemRestore" = 'DisableSR DisableConfig'
        "$machinePolicy\WindowsNotepad" = 'DisableAIFeatures'
    }
    foreach ($branch in $machinePolicy,$userPolicy) {
        $settings["$branch\Windows\WindowsAI"] = 'AllowRecallEnablement DisableAIDataAnalysis DisableClickToDo'
        $settings["$branch\Windows\WindowsCopilot"] = 'TurnOffWindowsCopilot'
        $settings["$branch\Edge"] = 'StartupBoostEnabled BackgroundModeEnabled PasswordManagerEnabled SmartScreenEnabled ConfigureDoNotTrack'
    }
    foreach ($branch in $userRoot,$machineRoot) {
        foreach ($permission in 'microphone','webcam','location') {
            $settings["$branch\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$permission"] = 'Value'
        }
    }
    foreach ($row in $settings.GetEnumerator()) {
        $section = if ($row.Key.StartsWith('HKEY_CURRENT_USER\')) { 'Profile.HKCU' } else { 'Profile.HKLM' }
        $relative = $row.Key.Substring($row.Key.IndexOf('\') + 1)
        foreach ($name in $row.Value.Split(' ')) {
            $label = "$relative\$name"
            try {
                $data = [Microsoft.Win32.Registry]::GetValue($row.Key,$name,$null)
                if ($null -eq $data) { $data = '<unset>' }
                elseif ($name -eq 'WallPaper') {
                    # Do not publish paths to personal images.
                    $data = if (!$data) { '<none>' }
                            elseif ($data -ieq "$env:SystemRoot\Web\Wallpaper\Windows\img19.jpg") { 'Windows dark' }
                            elseif ($data -ieq "$env:SystemRoot\Web\Wallpaper\Windows\img0.jpg") { 'Windows light' }
                            else { 'Other wallpaper' }
                } elseif ($data -is [byte[]]) { $data = [BitConverter]::ToString($data) }
                elseif ($data -is [array]) { $data = '<unexpected type>' }
                elseif ([string]$data -eq '') { $data = '<empty>' }
                Add-Entry -Section $section -Key $label -Value $data
            } catch {
                Add-Issue -Section $section -Message "Could not read $label."
            }
        }
    }

    # Avoid localized power plan names and labels. The last two hexadecimal
    # values in each individual powercfg query are the AC and DC indices.
    $powerCfg = "$env:SystemRoot\System32\powercfg.exe"
    try {
        $scheme = (& $powerCfg /getactivescheme 2>&1) -join ' '
        if ($LASTEXITCODE -ne 0 -or $scheme -notmatch '[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}') { throw 'No scheme' }
        $plan = $Matches[0]
        Add-Entry -Section 'Power' -Key 'ActiveScheme' -Value $plan
        $timeouts = [ordered]@{
            Display = 'SUB_VIDEO VIDEOIDLE'
            Sleep = 'SUB_SLEEP STANDBYIDLE'
            Hibernate = 'SUB_SLEEP HIBERNATEIDLE'
        }
        foreach ($item in $timeouts.GetEnumerator()) {
            try {
                $group,$setting = $item.Value.Split(' ')
                $raw = (& $powerCfg /query $plan $group $setting 2>&1) -join ' '
                $hex = [regex]::Matches($raw,'(?i)0x([a-f0-9]{8})\b')
                if ($LASTEXITCODE -ne 0 -or $hex.Count -lt 2) { throw 'Unavailable' }
                Add-Entry -Section 'Power' -Key "$($item.Key).AC.Seconds" -Value ([Convert]::ToUInt32($hex[$hex.Count-2].Groups[1].Value,16))
                Add-Entry -Section 'Power' -Key "$($item.Key).DC.Seconds" -Value ([Convert]::ToUInt32($hex[$hex.Count-1].Groups[1].Value,16))
            } catch {
                Add-Issue -Section 'Power' -Message "Could not read $($item.Key) timeout."
            }
        }
    } catch { Add-Issue -Section 'Power' -Message 'Could not query the active power plan.' }

    try {
        $mpStatus = Get-MpComputerStatus -ErrorAction Stop
        foreach ($name in 'AMServiceEnabled','AntivirusEnabled','RealTimeProtectionEnabled','BehaviorMonitorEnabled','IoavProtectionEnabled','IsTamperProtected','AntivirusSignatureVersion','AMEngineVersion','AMProductVersion') {
            $attribute = $mpStatus.PSObject.Properties[$name]
            if ($null -ne $attribute -and $null -ne $attribute.Value) {
                Add-Entry -Section 'Defender' -Key $name -Value $attribute.Value
            } else { Add-Issue -Section 'Defender' -Message "Status $name unavailable." }
        }
    } catch { Add-Issue -Section 'Defender' -Message 'Microsoft Defender status query failed.' }
    try {
        $firewall = @(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)
        foreach ($network in 'Domain','Private','Public') {
            $f = $firewall | Where-Object { $_.Name -eq $network } | Select-Object -First 1
            if ($null -eq $f) {
                Add-Issue -Section 'Firewall' -Message "Missing $network profile."
                continue
            }
            foreach ($name in 'Enabled','DefaultInboundAction','DefaultOutboundAction') {
                Add-Entry -Section 'Firewall' -Key "$network.$name" -Value ([string]$f.$name)
            }
        }
    } catch { Add-Issue -Section 'Firewall' -Message 'Effective firewall profile query failed.' }
}

if ($PSCmdlet.ParameterSetName -eq 'Diff') { Compare-Inventory; return }
if ($Capture -notmatch '\.json$') {throw 'Choose a .json file for the inventory.'}
if (Test-Path -LiteralPath $Capture) {throw 'Capture already exists. Choose a new name.'}
if ($PSVersionTable.PSEdition -ne 'Desktop' -or -not [Environment]::Is64BitProcess) {throw 'Use 64-bit Windows PowerShell 5.1 for capture.'}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {throw 'Start Windows PowerShell as administrator.'}
$hasher=[Security.Cryptography.SHA256]::Create()
try {
    $contextId=[BitConverter]::ToString($hasher.ComputeHash([Text.Encoding]::UTF8.GetBytes($identity.User.Value+'|'+$env:COMPUTERNAME))).Replace('-','').Substring(0,16)
} finally { $hasher.Dispose() }
if ($OOCfg) {
    foreach ($switchRow in (Read-OOFile $OOCfg)) {Add-Entry 'O&O' $switchRow.Key $switchRow.Value}
}
Write-Host 'Reading Windows, applications, startup, services and scheduled tasks...'
Read-SoftwareState
Write-Host 'Reading profile, machine, power and security settings...'
Read-ProfileState
$doc=[ordered]@{
    Schema='WindowsBaseline/1'
    TimeUtc=[DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    Context=$contextId
    Entries=@($entries.Values | Sort-Object Section,Key)
    Issues=@($failures.ToArray())
}
Write-Artifact $Capture (ConvertTo-Json -InputObject $doc -Depth 6)
Write-Host "$($entries.Count) entries, $($failures.Count) issues."
foreach($issue in $failures) {Write-Warning "$($issue.Section) - $($issue.Message)"}
