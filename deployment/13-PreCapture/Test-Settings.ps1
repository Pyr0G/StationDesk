# Windows PowerShell 5.1. The caller owns any temporary HKU\Stage13User mount.
function Invoke-SettingsChecks {
    $ErrorActionPreference='Stop'
    $WarningPreference='SilentlyContinue'
    $ProgressPreference='SilentlyContinue'
    function Emit([string]$state,[string]$text) {
        $line=($state+' '+$text) -replace '[^\x20-\x7e]','?'
        $line.Substring(0,[Math]::Min(90,$line.Length))
    }
    function ReadSetting([string]$path,[string]$name) {
        $key=$null
        try {
            $key=Get-Item -LiteralPath ('Registry::'+$path) -ErrorAction Stop
            $val=$key.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -eq $val) { return 'unset' }
            if ($val -is [int] -or $val -is [string]) { return [string]$val }
            return 'invalid'
        } catch [System.Management.Automation.ItemNotFoundException] { return 'unset' }
          catch { return 'unreadable' }
        finally { if ($null -ne $key) { $key.Close() } }
    }
    function CheckValue([string]$label,[string]$path,[string]$name,[string]$want) {
        $v=ReadSetting $path $name
        if ($v -in $want.Split('|')) { Emit PASS "$label = $v" }
        else {
            if ($v -notmatch '^(?:-?[0-9]{1,10}|Allow|Deny|Prompt|unset|unreadable|invalid)$') { $v='other' }
            Emit REVIEW "$label = $v (expected $want)"
        }
    }
    $lm='HKEY_LOCAL_MACHINE'
    $cc="$lm\SYSTEM\CurrentControlSet"
    $machine="$lm\SOFTWARE\Microsoft\Windows\CurrentVersion"
    $policy="$lm\SOFTWARE\Policies\Microsoft"
    $win="$policy\Windows"
    $power="$env:SystemRoot\System32\powercfg.exe"
    foreach ($kind in 'Display','Sleep') {
        try {
            if ($kind -eq 'Display') { $sub='SUB_VIDEO'; $setting='VIDEOIDLE' }
            else { $sub='SUB_SLEEP'; $setting='STANDBYIDLE' }
            $raw=(& $power /query SCHEME_CURRENT $sub $setting 2>&1) -join ' '
            $hex=[regex]::Matches($raw,'(?i)0x([a-f0-9]{8})\b')
            if ($LASTEXITCODE -ne 0 -or $hex.Count -lt 2) { throw 'unavailable' }
            $ac=[Convert]::ToUInt32($hex[$hex.Count-2].Groups[1].Value,16)
            $dc=[Convert]::ToUInt32($hex[$hex.Count-1].Groups[1].Value,16)
            $state='PASS'
            if ($ac -or $dc) { $state='REVIEW' }
            Emit $state "$kind timeout AC=$ac sec, DC=$dc sec (0 = never)"
        } catch { Emit REVIEW "$kind timeout unavailable from active power plan" }
    }
    foreach ($s in 'AC','DC') {
        $overlay=ReadSetting "$cc\Control\Power\User\PowerSchemes" ('ActiveOverlay'+$s+'PowerScheme')
        if ($overlay.Trim('{}') -eq 'ded574b5-45a0-4f42-8737-46345c09c238') { Emit PASS "$s configured power overlay = Best performance" }
        elseif ($overlay -eq 'unset') { Emit INFO "$s power overlay absent. Verify Best performance on hardware." }
        else { Emit REVIEW "$s power overlay differs from Best performance or unreadable" }
    }
    CheckValue 'Long paths' "$cc\Control\FileSystem" LongPathsEnabled 1
    $uac="$machine\Policies\System"
    CheckValue 'UAC enabled' $uac EnableLUA 1
    CheckValue 'UAC secure desktop' $uac PromptOnSecureDesktop 1
    CheckValue 'UAC admin prompt policy' $uac ConsentPromptBehaviorAdmin '1|2|3|4|5'
    CheckValue 'UAC standard user credential prompt' $uac ConsentPromptBehaviorUser '1|3'
    CheckValue 'Blank passwords restricted to console' "$cc\Control\Lsa" LimitBlankPasswordUse 1
    CheckValue 'Remote Desktop denied' "$cc\Control\Terminal Server" fDenyTSConnections 1
    $allow=ReadSetting "$cc\Control\Remote Assistance" fAllowToGetHelp
    CheckValue 'Remote Assistance policy' "$policy\Windows NT\Terminal Services" fAllowToGetHelp 0
    if ($allow -eq '1') {Emit INFO 'Remote Assistance local preference is on. Machine policy overrides it.'}
    CheckValue 'Defender service start' "$cc\Services\WinDefend" Start 2
    CheckValue 'Windows Update service start' "$cc\Services\wuauserv" Start 3
    CheckValue 'Windows Update disable policy' "$win\WindowsUpdate\AU" NoAutoUpdate 'unset|0'
    CheckValue 'Windows Update access block' "$win\WindowsUpdate" DisableWindowsUpdateAccess 'unset|0'
    CheckValue 'Temporary driver exclusion' "$win\WindowsUpdate" ExcludeWUDriversInQualityUpdate 'unset|0'
    CheckValue 'Store automatic downloads paused in Audit Mode' "$policy\WindowsStore" AutoDownload 2
    Emit INFO 'Review the Store update policy on the deployed PC after the event.'
    try {
        $mp=Get-MpComputerStatus -ErrorAction Stop
        foreach ($item in 'AMServiceEnabled','AntivirusEnabled','RealTimeProtectionEnabled','BehaviorMonitorEnabled','IsTamperProtected') {
            $prop=$mp.PSObject.Properties[$item]
            if ($null -eq $prop -or $null -eq $prop.Value) { Emit REVIEW "Defender $item unavailable" }
            elseif ($prop.Value -eq $true) { Emit PASS "Defender $item" }
            else { Emit REVIEW "Defender $item is off" }
        }
        if ($null -ne $mp.AntivirusSignatureAge) {
            Emit INFO ('Defender signature age in days = '+[uint32]$mp.AntivirusSignatureAge)
        }
    } catch { Emit REVIEW 'Defender health data incomplete. Verify after Windows initialization.' }
    try {
        $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)
        foreach ($name in 'Domain','Private','Public') {
            $profile=@($profiles | Where-Object { $_.Name -eq $name })
            if ($profile.Count -eq 1 -and [string]$profile[0].Enabled -eq 'True') { Emit PASS "Firewall $name enabled" }
            else { Emit REVIEW "Firewall $name disabled or unverified" }
        }
    } catch { Emit REVIEW 'Cannot read active firewall profiles' }
    CheckValue 'DiagTrack service start' "$cc\Services\DiagTrack" Start 4
    CheckValue 'OneDrive sync disabled' "$win\OneDrive" DisableFileSyncNGSC 1
    CheckValue 'Delivery Optimization download mode' "$win\DeliveryOptimization" DODownloadMode 0
    foreach ($name in 'AllowClipboardHistory','AllowCrossDeviceClipboard','EnableActivityFeed','PublishUserActivities','UploadUserActivities') {
        CheckValue $name "$win\System" $name 0
    }
    try {
        $edge=@(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskName -like 'MicrosoftEdgeUpdateTaskMachine*' })
        $enabled=@($edge | Where-Object { $_.Settings.Enabled -ne $false }).Count
        if ($enabled) { Emit REVIEW "Edge Update enabled or unverified machine tasks = $enabled" }
        elseif ($edge.Count) { Emit PASS ('Edge Update disabled machine tasks = '+$edge.Count) }
        else { Emit INFO 'Edge Update machine tasks absent. Previous baseline had two disabled.' }
    } catch { Emit REVIEW 'Cannot check Edge Update scheduled tasks' }
    $roots=[ordered]@{Machine=$lm;Administrator='HKEY_CURRENT_USER'}
    try {
        $sid=(Get-LocalUser -Name 'User' -ErrorAction Stop).SID.Value
        if (Test-Path -LiteralPath "Registry::HKEY_USERS\$sid") { $roots['User']="HKEY_USERS\$sid" }
    } catch { }
    if (-not $roots.Contains('User')) {
        if (Test-Path -LiteralPath 'Registry::HKEY_USERS\Stage13User') { $roots['User']='HKEY_USERS\Stage13User' }
        else { Emit REVIEW 'User hive unavailable. Player settings unverified.' }
    }
    foreach ($scope in $roots.Keys) {
        $h=$roots[$scope]
        $ms="$h\Software\Microsoft"
        $cv="$ms\Windows\CurrentVersion"
        $cam="$cv\CapabilityAccessManager\ConsentStore"
        $pol="$h\Software\Policies\Microsoft"
        CheckValue "$scope microphone" "$cam\microphone" Value Allow
        CheckValue "$scope app diagnostics" "$cam\appDiagnostics" Value Deny
        CheckValue "$scope Edge password saving" "$pol\Edge" PasswordManagerEnabled 0
        CheckValue "$scope Copilot off" "$pol\Windows\WindowsCopilot" TurnOffWindowsCopilot 1
        CheckValue "$scope Recall snapshots off" "$pol\Windows\WindowsAI" DisableAIDataAnalysis 1
        if ($scope -ne 'Machine') {
            CheckValue "$scope location" "$cam\location" Value Deny
            if ($scope -eq 'User') { CheckValue 'User Game Mode' "$ms\GameBar" AutoGameModeEnabled 1 }
            else { CheckValue 'Administrator Game Mode' "$ms\GameBar" AutoGameModeEnabled 'unset|1' }
            CheckValue "$scope game recording" "$h\System\GameConfigStore" GameDVR_Enabled 0
            CheckValue "$scope game capture" "$cv\GameDVR" AppCaptureEnabled 0
            if ($scope -eq 'User') { CheckValue 'User background recording' "$cv\GameDVR" HistoricalCaptureEnabled 0 }
            else { CheckValue 'Administrator background recording' "$cv\GameDVR" HistoricalCaptureEnabled 'unset|0' }
            CheckValue "$scope controller shortcut" "$ms\GameBar" UseNexusForGameBarEnabled 0
            CheckValue "$scope mouse acceleration" "$h\Control Panel\Mouse" MouseSpeed 0
            CheckValue "$scope Phone Link" "$cv\Mobility" PhoneLinkEnabled 0
            CheckValue "$scope search history" "$cv\SearchSettings" IsDeviceSearchHistoryEnabled 0
            CheckValue "$scope clipboard history" "$ms\Clipboard" EnableClipboardHistory 0
            $dx=ReadSetting "$ms\DirectX\UserGpuPreferences" DirectXUserGlobalSettings
            if ($dx -match '(?:^|;)\s*SwapEffectUpgradeEnable\s*=\s*1\s*(?:;|$)') { Emit PASS "$scope windowed game optimizations on" }
            elseif ($scope -eq 'Administrator' -and $dx -eq 'unset') { Emit INFO 'Administrator has no windowed game override, as in stage 05' }
            else { Emit REVIEW "$scope windowed game optimizations off or unset" }
        }
        $run=$null
        try {
            $entries=@()
            if (Test-Path -LiteralPath "Registry::$cv\Run") {
                $run=Get-Item -LiteralPath "Registry::$cv\Run"
                $entries=@($run.GetValueNames())
            }
            foreach ($target in 'OneDrive','Steam','EpicGamesLauncher','RiotClient') {
                $matching=@($entries | Where-Object { $_ -like "$target*" })
                if ($matching.Count -eq 1 -and $scope -eq 'Administrator' -and $matching[0] -eq 'Steam') {
                    $status=Get-ItemPropertyValue -LiteralPath "Registry::$cv\Explorer\StartupApproved\Run" -Name Steam -ErrorAction SilentlyContinue
                    if($status -and $status[0] -eq 3 -and !(Get-Process steam -ErrorAction SilentlyContinue)){
                        Emit INFO 'Administrator Steam startup approval flag 03. No Steam process.'
                    }else{Emit REVIEW 'Check Steam startup in the Administrator profile'}
                }
                elseif ($matching.Count) { Emit REVIEW "$scope $target Run entry present. Check startup approval." }
                else { Emit PASS "$scope $target Run entry absent" }
            }
            if ($scope -eq 'User') {
                if ($entries -match 'lghub|g hub') { Emit PASS 'User G HUB Run entry present' }
                else { Emit INFO 'Check G HUB startup at sign-in. No User Run entry detected.' }
            }
        } catch { Emit REVIEW "$scope startup entries unreadable" }
        finally { if ($null -ne $run) { $run.Close() } }
    }
    Emit INFO 'Policy samples only. Test updates, voice, elevation and games after deployment.'
}
