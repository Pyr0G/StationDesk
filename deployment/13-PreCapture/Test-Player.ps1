# Windows PowerShell 5.1. Dot-source, then call Invoke-PlayerChecks in the reference VM.
# Reads only named reference artifacts. No player preference or account changes.
function Invoke-PlayerChecks {
    $ErrorActionPreference='Stop'
    $WarningPreference='SilentlyContinue'
    $ProgressPreference='SilentlyContinue'
    $VerbosePreference='SilentlyContinue'
    $InformationPreference='SilentlyContinue'
    $pf=[Environment]::GetFolderPath('ProgramFiles')
    $x86=[Environment]::GetFolderPath('ProgramFilesX86')
    $userDir='C:\Users\User'
    $tools=Join-Path $pf 'Station Maintenance'
    function Report([string]$Line) {
        $text=$Line -replace '[^\x20-\x7E]','?'
        $text.Substring(0,[Math]::Min(90,$text.Length))
    }
    function CheckGroup([string]$Label,[scriptblock]$Body) {
        try { & $Body } catch { Report "REVIEW $Label failed ($($_.Exception.GetType().Name), line $($_.InvocationInfo.ScriptLineNumber))" }
    }
    function HasFile([string]$Path) {
        if (![IO.File]::Exists($Path)) {return $false}
        $item=Get-Item -LiteralPath $Path -Force
        return ($item.Length -gt 0 -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint))
    }
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    if (!$identity.User.Value.EndsWith('-500') -or
        ![Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        'REVIEW Player checks need the elevated built-in Administrator.'
        return
    }

    CheckGroup 'Player roles' {
        $accounts=@(Get-LocalUser)
        $player=@($accounts | Where-Object Name -eq 'User')
        $admins=@((Get-LocalGroupMember -SID 'S-1-5-32-544').SID.Value)
        $extra=@($accounts | Where-Object {$_.Enabled -and $_.Name -ne 'User' -and $_.SID.Value -ne $identity.User.Value})
        $valid=$player.Count -eq 1 -and $player[0].Enabled -and $player[0].SID.Value -notin $admins
        if($valid -and $admins.Count -eq 1 -and $identity.User.Value -in $admins -and !$extra.Count){
            'PASS Player roles User standard, built-in Administrator only'
        } else {
            Report "REVIEW Player roles standard=$valid adminCount=$($admins.Count) otherEnabled=$($extra.Count)"
        }
        $limit=Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' LimitBlankPasswordUse
        if($limit -eq 1){'PASS Blank-password console restriction enabled'}
        else{Report "REVIEW LimitBlankPasswordUse=$limit expected 1"}
    }

    CheckGroup 'Player restrictions' {
        $script=Join-Path $tools '11-Restrictions.ps1'
        if(!(HasFile $script)){ 'REVIEW Player restrictions missing 11-Restrictions.ps1';return }
        if(!(HasFile (Join-Path $tools 'UserPolicy-Before.json'))){'REVIEW Player restrictions backup missing'}
        # Verify opens the policy hive read-only. Its finally block unloads only its own mount.
        $before=@([Microsoft.Win32.Registry]::Users.GetSubKeyNames() | Where-Object {$_ -like 'Station11_*'})
        $warnings=@()
        try {
            $lines=@(& $script -Mode Verify -Tools Standard -WarningVariable warnings -WarningAction SilentlyContinue 2>&1)
            if($lines -contains 'PASS 46 User registry settings (Standard).'){'PASS Player restrictions 46/46'}
            else{Report "REVIEW Player restrictions missing pass marker, output lines=$($lines.Count)"}
        } catch {
            if($_.Exception.Message -match '^(\d+) policy values'){Report "REVIEW Player restrictions $($Matches[1]) of 46 differ"}
            else{Report "REVIEW Player restrictions verification failed at line $($_.InvocationInfo.ScriptLineNumber)"}
            foreach($w in @($warnings | Select-Object -First 4)){
                Report ('REVIEW Policy '+([string]$w -split ' / ')[-1])
            }
        } finally {
            $left=@([Microsoft.Win32.Registry]::Users.GetSubKeyNames() | Where-Object {$_ -like 'Station11_*' -and $_ -notin $before})
            if($left.Count){Report "REVIEW Player verification leftover hive mounts=$($left.Count)"}
        }
    }

    CheckGroup 'Branding' {
        $brand='C:\ProgramData\Branding'
        $files='Base\Desktop.png','Base\LockScreen.png','Active\Desktop.bmp','Apply-StationBranding.ps1',
               'Set-StationBranding.ps1','Change.cmd','Restore.cmd','Refresh.cmd'
        $missing=@($files | Where-Object {!(HasFile (Join-Path $brand $_))})
        foreach($file in $missing){Report "REVIEW Branding missing or empty $file"}
        $locks=@(Get-ChildItem -LiteralPath "$brand\Active" -Filter 'Lock-*.png' -File)
        if($locks.Count -ne 1){Report "REVIEW Branding active lock PNG count=$($locks.Count)";return}
        $jpg=Join-Path $env:SystemRoot ('Web\Screen\Station08-'+$locks[0].BaseName+'.jpg')
        $configured=Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP' LockScreenImagePath
        if(!(HasFile $locks[0].FullName) -or !(HasFile $jpg)){'REVIEW Branding active lock PNG or Windows JPEG missing'}
        elseif($configured -ne $jpg){'REVIEW Branding lock path differs from the active Windows JPEG'}
        elseif(!$missing.Count){'PASS Branding base, desktop BMP, lock PNG/JPEG and helper files'}
        'INFO Confirm the visible lock screen on hardware after activation.'
    }

    $targets=[ordered]@{
        Chrome=@("$pf\Google\Chrome\Application\chrome.exe","$x86\Google\Chrome\Application\chrome.exe")
        Steam=@("$x86\Steam\steam.exe","$pf\Steam\steam.exe")
        Epic=@("$userDir\AppData\Local\Epic Games\Launcher\EpicGamesLauncher.exe")
        Riot=@('C:\Riot Games\Riot Client\RiotClientServices.exe','C:\Riot Games\Riot Client\RiotClientElectron\Riot Client.exe')
        'G HUB'=@("$pf\LGHUB\lghub.exe")
        HWiNFO64=@("$pf\HWiNFO64\HWiNFO64.exe","$pf\HWiNFO\HWiNFO64.exe")
    }
    CheckGroup 'Player software' {
        $missing=@(foreach($app in $targets.Keys){
            if(!@($targets[$app] | Where-Object {HasFile $_}).Count){$app}
        })
        if($missing.Count){Report ('REVIEW Player software missing '+($missing -join ', '))}
        else{'PASS Player software Chrome, Steam, Epic, Riot, G HUB and HWiNFO64'}
        $vc=@(foreach($arch in 'x86','x64'){
            $key="HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\$arch"
            $key32="HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes\$arch"
            if(!@(@($key,$key32) | Where-Object {(Get-ItemProperty -LiteralPath $_ -ErrorAction SilentlyContinue).Installed -eq 1}).Count){$arch}
        })
        if($vc.Count){Report ('REVIEW VC++ v14 runtime missing '+($vc -join ', '))}
        else{'PASS VC++ v14 runtimes x86 and x64'}
    }

    CheckGroup 'Player pins' {
        $folder="$userDir\AppData\Roaming\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
        $links=@(Get-ChildItem -LiteralPath $folder -Filter '*.lnk' -File -Force)
        $shell=New-Object -ComObject WScript.Shell
        $good=@()
        foreach($app in 'Chrome','Riot','Epic','Steam'){
            foreach($link in $links){
                if($link.BaseName -notlike "*$app*" -or ($link.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
                # Existing link only. Do not call Save, Resolve, or run its target.
                $target=$shell.CreateShortcut($link.FullName).TargetPath
                # WScript expands an environment-based target in the caller's profile.
                # Confirm that the link also stores the intended player's absolute path.
                if($app -eq 'Epic' -and $target -eq "$env:LOCALAPPDATA\Epic Games\Launcher\EpicGamesLauncher.exe"){
                    $data=[IO.File]::ReadAllBytes($link.FullName)
                    $raw=[Text.Encoding]::ASCII.GetString($data)+[Text.Encoding]::Unicode.GetString($data)+[Text.Encoding]::Unicode.GetString($data,1,($data.Length-1))
                    if($raw -match '%(USERPROFILE|LOCALAPPDATA)%' -and $raw -notmatch 'Users\\Administrator\\' -and
                       $raw.IndexOf($targets.Epic[0],[StringComparison]::OrdinalIgnoreCase) -ge 0){
                        $target=$targets.Epic[0]
                    }
                }
                if($target -in $targets[$app] -and (HasFile $target)){$good+=$app;break}
            }
        }
        $missing=@('Chrome','Riot','Epic' | Where-Object {$_ -notin $good})
        if($missing.Count){Report ('REVIEW Player pins missing or wrong target '+($missing -join ', '))}
        else{'PASS Player pins Chrome, Riot and Epic targets'}
        if('Steam' -in $good){'INFO Steam pin target present'}else{'INFO Check Steam pin visually after player sign-in'}
    }

    CheckGroup 'Removed apps' {
        $blocked=@()
        $roots=$pf,$x86,"$userDir\AppData\Local","$env:USERPROFILE\AppData\Local"
        foreach($file in 'Microsoft\Edge\Application\msedge.exe','Microsoft OneDrive\OneDrive.exe','Microsoft\OneDrive\OneDrive.exe'){
            if(@($roots | Where-Object {[IO.File]::Exists((Join-Path $_ $file))}).Count){$blocked+=[IO.Path]::GetFileName($file)}
        }
        # Edge registration alone is expected. WebView2 is intentionally retained.
        $packages=@((Get-AppxPackage -AllUsers -PackageTypeFilter Main).Name)
        $packages+=@((Get-AppxProvisionedPackage -Online).DisplayName)
        $blocked+=@($packages | Where-Object {$_ -in 'Microsoft.Paint','Microsoft.MSPaint','Microsoft.Copilot','Microsoft.OneDriveSync'})
        if($blocked.Count){
            foreach($item in @($blocked | Sort-Object -Unique)){Report "REVIEW Removed apps detected $item"}
        } else {'PASS Removed apps Edge browser, OneDrive, Paint and Copilot absent'}
    }
    CheckGroup 'Edge updater' {
        $tasks=@(Get-ScheduledTask | Where-Object TaskName -like 'MicrosoftEdgeUpdateTaskMachine*')
        $enabled=@($tasks | Where-Object {$_.Settings.Enabled -or $_.State -ne 'Disabled'})
        if($enabled.Count){Report "REVIEW Edge updater enabled tasks=$($enabled.Count) total=$($tasks.Count)"}
        else{Report "PASS Edge updater enabled tasks=0 total=$($tasks.Count)"}
    }
    CheckGroup 'Cleanup' {
        $remnants=@(foreach($dir in 'Desktop','Downloads'){
            Get-ChildItem -LiteralPath (Join-Path $env:USERPROFILE $dir) -Force -Filter '*Revo*'
        })
        $list=Test-Path -LiteralPath "$env:USERPROFILE\Downloads\User-Apps.txt"
        if($remnants.Count -or $list){Report "REVIEW Cleanup Revo items=$($remnants.Count) User-Apps.txt=$list"}
        else{'PASS Cleanup no temporary Revo or User-Apps.txt in admin staging locations'}
    }
}
