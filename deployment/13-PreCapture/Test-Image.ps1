# Windows PowerShell 5.1. Called from Test-PreCapture.ps1.
function Invoke-ImageChecks {
    $ErrorActionPreference='Stop'
    $station='C:\Program Files\Station Maintenance'
    Invoke-VerifiedSection 'Remote access' {
        $svc=Get-Service -Name sshd
        $ports=@(Get-NetTCPConnection -State Listen | Where-Object LocalPort -eq 22)
        $rules=@(Get-NetFirewallRule -PolicyStore ActiveStore | Where-Object {
            $_.Name -eq 'Station12-Operator-SSH' -or ($_.Name -like 'OpenSSH*' -and [string]$_.Enabled -eq 'True')
        })
        $tasks=@(Get-ScheduledTask | Where-Object TaskName -like 'Station12-*')
        $keys=@(Get-ChildItem -LiteralPath 'C:\ProgramData\ssh' -Force | Where-Object {
            $_.Name -like 'ssh_host_*' -or $_.Name -like '*authorized_keys*'
        })
        $enrollment=@('ManagementState.json','StationIdentity.json' | Where-Object {Test-Path -LiteralPath "$station\$_"})
        if($svc.Status -eq 'Stopped' -and $svc.StartType -eq 'Disabled' -and !$ports.Count -and !$rules.Count -and
           !$tasks.Count -and !$keys.Count -and !$enrollment.Count){
            'PASS SSH stopped and disabled, no listener, event rules, keys, tasks or enrollment'
        } else {
            "REVIEW SSH $($svc.Status)/$($svc.StartType) listeners=$($ports.Count) rules=$($rules.Count)"
            "REVIEW Station keys=$($keys.Count) tasks=$($tasks.Count) state files=$($enrollment.Count)"
        }
        $ra=Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
        if($ra.fAllowToGetHelp -eq 0 -and $ra.fAllowUnsolicited -ne 1 -and $ra.fDenyTSConnections -ne 0){
            'PASS Machine policy blocks solicited assistance, no policy enabling RDP or offers'
        } else {'REVIEW Check assistance policy and RDP override'}
    }
    Invoke-VerifiedSection 'Credential markers' {
        $markers=0
        foreach($file in 'C:\Windows\Setup\StationProvision.xml','C:\Windows\Setup\PilotSignin.xml','C:\unattend.xml','C:\autounattend.xml'){
            if(Test-Path -LiteralPath $file){$markers++}
        }
        $logon=Get-Item 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
        try {if($logon.GetValueNames() -contains 'DefaultPassword'){$markers++}} finally {$logon.Dispose()}
        $checked=0
        foreach($file in 'C:\Windows\Panther\unattend.xml','C:\Windows\Panther\unattend-original.xml',
            'C:\Windows\Panther\Unattend\unattend.xml','C:\Windows\System32\Sysprep\unattend.xml'){
            if(!(Test-Path -LiteralPath $file -PathType Leaf)){continue}
            $doc=New-Object System.Xml.XmlDocument
            $doc.XmlResolver=$null
            $doc.Load($file)
            $checked++
            # Only count non-blank, non-redacted entries. Never emit their values.
            $found=@($doc.SelectNodes("//*[local-name()='Password' or local-name()='AdministratorPassword' or local-name()='ProductKey']/*[local-name()='Key' or local-name()='Value'] | //*[local-name()='ProductKey' and not(*)]") |
                Where-Object {$_.InnerText.Trim() -and $_.InnerText -notmatch '^\*+$|sensitive data deleted|^REDACTED$'})
            if($found.Count){$markers++}
        }
        "INFO Windows Setup answer files inspected=$checked"
        if($markers){"REVIEW Provisioning, Winlogon or setup markers=$markers. Inspect locally"}
        else {'PASS No staged event password, Winlogon password name or flagged Setup entries'}
        $wireless=@(Get-ChildItem 'C:\ProgramData\Microsoft\Wlansvc\Profiles\Interfaces\*\*.xml' -File -ErrorAction SilentlyContinue)
        if($wireless.Count){'REVIEW Saved wireless profile files present'}else{'INFO No saved wireless profile files detected'}
    }
    Invoke-VerifiedSection 'Profile residues' {
        $profiles=@(Get-CimInstance Win32_UserProfile | Where-Object {!$_.Special -and $_.LocalPath -notin 'C:\Users\User','C:\Users\Administrator'})
        if($profiles.Count){"REVIEW Other ordinary user profiles=$($profiles.Count)"}else{'PASS No additional ordinary Windows profiles'}
        foreach($role in 'Administrator','User'){
            $homeDir="C:\Users\$role"
            $markers=@(foreach($relative in '.ssh','.aws','.azure','.git-credentials','AppData\Local\StationDesk\Event',
                'AppData\Local\StationDesk\Audit','AppData\Local\StationDesk\Archive','AppData\Local\StationDesk\Transfers',
                'AppData\Local\EpicGamesLauncher\Saved\Config\Windows\GameUserSettings.ini',
                'AppData\Local\Riot Games\Riot Client\Data\RiotClientPrivateSettings.yaml'){
                if(Test-Path -LiteralPath "$homeDir\$relative"){$relative}
            })
            if($markers.Count){"REVIEW $role profile markers=$($markers.Count). Verify locally before capture"}
            else{"PASS $role no named SSH, cloud, event or game account markers"}
            $visible=@(foreach($dir in 'Desktop','Downloads','Documents','Pictures','Videos','Music'){
                $path=Join-Path $homeDir $dir
                if(Test-Path -LiteralPath $path){
                    foreach($it in Get-ChildItem -LiteralPath $path -Force){
                        if ($it.Name -eq 'desktop.ini' -or ($it.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
                        if ($it.PSIsContainer -and "$dir\$($it.Name)" -in 'Pictures\Screenshots','Videos\Captures' -and
                            !@(Get-ChildItem -LiteralPath $it.FullName -Force | Where-Object Name -ne 'desktop.ini').Count){continue}
                        $it
                    }
                }
            })
            if($visible.Count){"REVIEW $role known folder entries=$($visible.Count) excluding desktop.ini and links"}
            else {"PASS $role no extra entries in standard document and download folders"}
            $history="$homeDir\AppData\Roaming\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt"
            if([IO.File]::Exists($history) -and (Get-Item -LiteralPath $history -Force).Length){"REVIEW $role PowerShell history present"}
            $browser="$homeDir\AppData\Local\Google\Chrome\User Data"
            $browsers=@(Get-ChildItem -LiteralPath $browser -Directory -ErrorAction SilentlyContinue | Where-Object Name -Match '^(Default|Profile \d+)$')
            $accounts=0
            foreach($browserDir in $browsers){
                $prefs=Join-Path $browserDir.FullName 'Preferences'
                if(Test-Path -LiteralPath $prefs){
                    $meta=[IO.File]::ReadAllText($prefs) | ConvertFrom-Json
                    $accounts+=@($meta.account_info | Where-Object {$_}).Count
                }
            }
            if($accounts){"REVIEW $role has Chrome account metadata"}else{"INFO $role Chrome profiles=$($browsers.Count) saved account entries=0"}
        }
        $steamPath=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Steam'
        if((Test-Path -LiteralPath "$steamPath\config\loginusers.vdf") -or @(Get-ChildItem -LiteralPath "$steamPath\userdata" -Directory -ErrorAction SilentlyContinue | Where-Object Name -Match '^[1-9]\d+$').Count){
            'REVIEW Steam player data markers present'
        }else{'PASS No Steam login file or numbered player folder detected'}
        foreach($base in 'C:\Windows\Temp','C:\Users\Administrator\AppData\Local\Temp','C:\Users\User\AppData\Local\Temp'){
            $temp=@(Get-ChildItem -LiteralPath $base -Force -ErrorAction SilentlyContinue)
            $known=@($temp | Where-Object Name -match '^(EpicGamesLauncherSetup-U09\.exe|Baseline04B1|StationProvision\.xml|Station-Enrollment-.+|User-Apps\.txt|RevoUninstaller.*|pilot_ed25519.*)$')
            "INFO $base top-level items=$($temp.Count)"
            if($known.Count){"REVIEW Prior deployment or staging material in $base"}
        }
    }
    Invoke-VerifiedSection 'Servicing readiness' {
        $pending=0
        foreach($item in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'){
            if(Test-Path -LiteralPath $item){$pending++}
        }
        $rename=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager').PendingFileRenameOperations
        if($rename){$pending++}
        $dism=@(Get-WindowsPackage -Online | Where-Object PackageState -like '*Pending*')
        if($pending -or $dism.Count){"REVIEW Pending restart markers=$pending pending packages=$($dism.Count)"}
        else{'PASS No CBS, WU, pending file rename or package restart markers'}
        $health=Repair-WindowsImage -Online -CheckHealth
        if($health.ImageHealthState -eq 'Healthy'){'PASS Component store CheckHealth reports healthy'}
        else{"REVIEW Component store $($health.ImageHealthState)"}
        $v=Get-Volume -DriveLetter C
        "INFO System volume health=$($v.HealthStatus) freeGiB=$([math]::Round($v.SizeRemaining/1GB,1))"
        if($v.HealthStatus -ne 'Healthy'){'REVIEW System volume status'}
    }
    Invoke-VerifiedSection 'Storage encryption' {
        $disk=Get-CimInstance -Namespace root\cimv2\Security\MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume -Filter "DriveLetter='C:'"
        $status=Invoke-CimMethod -InputObject $disk -MethodName GetConversionStatus
        if($status.ReturnValue -eq 0 -and $status.ConversionStatus -eq 0){'PASS System volume fully decrypted'}
        else{'REVIEW Confirm BitLocker state before generalization'}
    }
    Invoke-VerifiedSection 'App packages' {
        $provisioned=@(Get-AppxProvisionedPackage -Online)
        $all=@(Get-AppxPackage -AllUsers -PackageTypeFilter Main)
        $exception=@($all | Where-Object {!$_.NonRemovable -and $_.Name -notin $provisioned.DisplayName -and
            $_.PackageUserInformation.InstallState -contains 'Installed'})
        $pending=@($all | Where-Object {$_.PackageUserInformation.InstallState -contains 'NotInstalled' -or $_.PackageUserInformation.InstallState -contains 'PendingRemoval'})
        "INFO AppX main=$($all.Count) provisioned=$($provisioned.Count) pending or residual=$($pending.Count)"
        foreach($pkg in $exception){
            $flag=if($pkg.Name -in 'Microsoft.StartExperiencesApp','Microsoft.WidgetsPlatformRuntime'){'INFO'}else{'REVIEW'}
            "$flag AppX outside provisioning $($pkg.Name) $($pkg.Version)"
        }
        $bad=@($all | Where-Object Status -ne 'Ok')
        if($bad.Count){"REVIEW AppX package status other than Ok=$($bad.Count)"}
        else{'PASS Main package status Ok'}
        'INFO Only a disposable Sysprep test can confirm generalization'
    }
    Invoke-VerifiedSection 'Offline update history' {
        $session=New-Object -ComObject Microsoft.Update.Session
        $searcher=$session.CreateUpdateSearcher()
        $searcher.Online=$false
        $updates=$searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'")
        $required=@($updates.Updates | Where-Object {!$_.BrowseOnly})
        "INFO Offline update result=$($updates.ResultCode) cached non-optional software=$($required.Count)"
        if($updates.ResultCode -ne 2){'REVIEW Offline update search incomplete'}
        if($required.Count){
            $history=@($searcher.QueryHistory(0,[Math]::Min(100,$searcher.GetTotalHistoryCount())))
            $ver=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
            foreach($update in $required){
                $last=$history | Where-Object {$_.UpdateIdentity.UpdateID -eq $update.Identity.UpdateID -and
                      $_.UpdateIdentity.RevisionNumber -eq $update.Identity.RevisionNumber} | Select-Object -First 1
                $confirmed=($last.Operation -eq 1 -and $last.ResultCode -eq 2 -and !$update.RebootRequired -and
                    $update.KBArticleIDs -contains '5143579' -and "$($ver.CurrentBuild).$($ver.UBR)" -eq '26300.10251' -and
                    (Get-HotFix -Id KB5143579 -ErrorAction SilentlyContinue) -and
                    (Get-WindowsPackage -Online | Where-Object {$_.PackageName -like 'Package_for_RollupFix*~~26100.10251.*' -and $_.PackageState -eq 'Installed'}))
                if($confirmed){'INFO Cached offer KB5143579 already installed by history, hotfix, package and build'}
                else{"REVIEW Unresolved cached software update KB $($update.KBArticleIDs -join ',')"}
            }
        }
        'INFO Offline scan cannot confirm current availability of updates'
    }
}
