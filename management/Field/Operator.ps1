#requires -Version 5.1
# Dot-source on the operator laptop. Keep console internals out of the GUI's scope.
$null=New-Module -Name StationDeskFieldOperator -ArgumentList $PSScriptRoot -ScriptBlock {
    param($FieldDirectory)
    . (Join-Path $FieldDirectory '..\Laptop\Kit\Setup-Event.ps1')

    function Invoke-FieldOperation([scriptblock]$Operation) {
        if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {
            throw 'Run the operator tools in 64-bit Windows PowerShell 5.1.'
        }
        # Share the console's lock, but release between previews and human confirmations.
        $mutex=[Threading.Mutex]::new($false,(Get-SetupMutexName))
        $held=$false
        try {
            try {$held=$mutex.WaitOne(0)} catch [Threading.AbandonedMutexException] {$held=$true}
            if (!$held) {throw 'Close the Setup-Event console with Q and refresh.'}
            & $Operation
        } finally {
            if ($held) {$mutex.ReleaseMutex()}
            $mutex.Dispose()
        }
    }

    function New-FieldRow($Entry,[string]$EventFingerprint) {
        $stationKey=Get-KeyFingerprint $Entry.HostKey
        if ($stationKey -ceq $EventFingerprint) {throw 'A station cannot use the operator key as its host key.'}
        [pscustomobject]@{
            Host=$Entry.Host; Address=$Entry.Address; Mac=$Entry.Mac; Admin=$Entry.Admin; Group=$Entry.Group
            Fingerprint=$stationKey; EventFingerprint=$EventFingerprint
            Path=''; AlreadyTrusted=$true; Problem=''
        }
    }
    function Assert-FieldMatch($Expected,$Actual) {
        foreach ($key in 'Host','Address','Mac','Admin','Group','Fingerprint','EventFingerprint') {
            if ((Get-PropertyText $Expected $key) -cne (Get-PropertyText $Actual $key)) {
                throw 'Identity differs from the previous record. Recheck the label, event and key before proceeding.'
            }
        }
    }
    function Get-FieldEvent {
        Invoke-FieldOperation {
            $snapshot=[pscustomobject]@{
                Exists=$false; OperatorIP=''; OperatorWifiIP=''; ActiveAddress=''; ConnectionType=''
                ServerEndpoint=''; Fingerprint=''; Wired=$false; KeyLoaded=$false; Seats=@()
            }
            Assert-PlainPath $EventDir
            if (![IO.Directory]::Exists($EventDir)) {return $snapshot}
            $roster=Read-Roster
            Assert-ProtectedKey (Join-Path $EventDir 'operator_ed25519')
            $snapshot.Exists=$true
            $snapshot.OperatorIP=$roster.OperatorIP
            $snapshot.OperatorWifiIP=Get-OperatorWifi $roster
            $snapshot.ServerEndpoint=$roster.ServerEndpoint
            $snapshot.Fingerprint=Get-EventFingerprint
            $source=Get-ActiveOperator $roster
            if ($source) {
                $snapshot.ActiveAddress=$source.Address
                $snapshot.ConnectionType=$source.ConnectionType
                $snapshot.Wired=$source.ConnectionType -eq 'Ethernet'
            }
            $snapshot.KeyLoaded=(Test-Client) -and (Test-Agent) -and (Test-AgentIdentity $snapshot.Fingerprint)
            $snapshot.Seats=@(foreach ($s in $roster.Seats) {New-FieldRow $s $snapshot.Fingerprint})
            return $snapshot
        }
    }
    function Set-FieldOperatorWifi {
        param(
            [Parameter(Mandatory)][AllowEmptyString()][string]$Address,
            [Parameter(Mandatory)][string]$ExpectedFingerprint,
            [Parameter(Mandatory)][string]$OperatorIP
        )
        Invoke-FieldOperation {
            Set-OperatorWifi -Address $Address -ExpectedFingerprint $ExpectedFingerprint -OperatorIP $OperatorIP
        }
    }
    function Export-FieldSetup([string]$Folder,[string]$EventFingerprint,[switch]$StationDeskClient) {
        Invoke-FieldOperation {
            if ((Get-EventFingerprint) -cne $EventFingerprint) {throw 'Event changed. Refresh first.'}
            Assert-PlainPath $Folder
            $target=[IO.Path]::GetFullPath($Folder).TrimEnd('\')+'\'
            if ($target.StartsWith($RootDir+'\',[StringComparison]::OrdinalIgnoreCase)) {
                throw 'Export to a separate public setup folder outside the private operator workspace.'
            }
            Export-Enrollment -Destination $target -StationDeskClient:$StationDeskClient
        }
    }

    function Get-FieldCandidates([string]$Path) {
        Invoke-FieldOperation {
            $roster=Read-Roster
            $fp=Get-EventFingerprint
            Assert-PlainPath $Path
            $path=[IO.Path]::GetFullPath($Path)
            if ([IO.Directory]::Exists($path)) {
                $files=@([IO.Directory]::EnumerateFiles($path,'*.json') | Select-Object -First 16 | Sort-Object)
            } else {$files=@($path)}
            if (!$files.Count -or $files.Count -gt 15) {throw 'Select one identity or a folder of 1 to 15 seat JSON files.'}
            $rows=foreach ($file in $files) {
                try {
                    $id=Read-LocalJson $file
                    $name=Get-PropertyText $id 'Host'
                    $null=Get-Team $name
                    $existing=@($roster.Seats | Where-Object Host -ceq $name)
                    # Permit an exact repeat from a reused drive. Never replace a different pin.
                    $others=[pscustomobject]@{OperatorIP=$roster.OperatorIP;OperatorWifiIP=(Get-OperatorWifi $roster);ServerEndpoint=$roster.ServerEndpoint
                        Seats=@($roster.Seats | Where-Object Host -cne $name)}
                    $entry=Convert-StationIdentity $id $others
                    $row=New-FieldRow $entry $fp
                    $row.Path=$file
                    $row.AlreadyTrusted=($existing.Count -eq 1)
                    if ($row.AlreadyTrusted) {Assert-FieldMatch $row (New-FieldRow $existing[0] $fp)}
                    $row
                } catch {
                    $label=[IO.Path]::GetFileNameWithoutExtension($file)
                    if ($label -cnotmatch '^PC-(0[1-9]|1[0-5])\z') {$label='Invalid'}
                    [pscustomobject]@{Host=$label; Address=''; Mac=''; Group=''; Admin=''; Fingerprint=''
                        EventFingerprint=$fp; Path=$file; AlreadyTrusted=$false; Problem=$_.Exception.Message}
                }
            }
            # Flag both copies of a collision before offering either for trust.
            $valid=@($rows | Where-Object {!$_.Problem})
            foreach ($key in 'Host','Address','Mac','Fingerprint') {
                foreach ($conflict in ($valid | Group-Object -Property $key -CaseSensitive | Where-Object Count -gt 1)) {
                    foreach ($entry in $conflict.Group) {
                        $entry.Problem="Duplicate $key in the selected folder. Verify both stations before importing."
                    }
                }
            }
            $rows
        }
    }
    function Confirm-FieldSeat($Candidate,[string]$Confirmation) {
        Invoke-FieldOperation {
            if ($Candidate.Problem -or $Candidate.AlreadyTrusted -or $Confirmation -cne $Candidate.Host) {
                throw 'Review a new identity and type its exact physical seat label.'
            }
            $roster=Read-Roster
            $entry=Convert-StationIdentity (Read-LocalJson $Candidate.Path) $roster
            Assert-FieldMatch $Candidate (New-FieldRow $entry (Get-EventFingerprint))
            $roster.Seats=@((@($roster.Seats)+@($entry)) | Sort-Object Host)
            Save-Roster $roster $EventDir
        }
    }
    function Get-CurrentSeat($Roster,$Displayed) {
        $selected=@($Roster.Seats | Where-Object Host -ceq $Displayed.Host)
        if ($selected.Count -ne 1) {throw 'Refresh and select one current station.'}
        Assert-FieldMatch $Displayed (New-FieldRow $selected[0] (Get-EventFingerprint))
        return $selected[0]
    }
    function Remove-FieldSeat($Seat,[string]$Confirmation) {
        Invoke-FieldOperation {
            $roster=Read-Roster
            $entry=Get-CurrentSeat $roster $Seat
            if ($Confirmation -cne "RETIRE $($entry.Host)") {throw 'Retirement confirmation did not match.'}
            $roster.Seats=@($roster.Seats | Where-Object Host -cne $entry.Host)
            Save-Roster $roster $EventDir
        }
    }

    function Invoke-FieldStatusClient([string]$Arguments) {
        $psi=[Diagnostics.ProcessStartInfo]::new()
        $psi.FileName=Join-Path $Bin 'ssh.exe'
        $psi.Arguments=$Arguments
        $psi.WorkingDirectory=$EventDir
        $psi.UseShellExecute=$false
        $psi.CreateNoWindow=$true
        $psi.EnvironmentVariables.Remove('SSH_AUTH_SOCK')
        $psi.EnvironmentVariables['SSH_ASKPASS_REQUIRE']='never'
        $psi.RedirectStandardOutput=$true
        $psi.RedirectStandardError=$true
        $client=[Diagnostics.Process]::Start($psi)
        try {
            $out=[char[]]::new(32768)
            $err=[char[]]::new(8192)
            $read=$client.StandardOutput.ReadBlockAsync($out,0,$out.Length)
            $errors=$client.StandardError.ReadBlockAsync($err,0,$err.Length)
            if (!$client.WaitForExit(35000)) {$client.Kill(); throw 'Status timed out. Check delayed startup and the event network.'}
            if (!$read.Wait(1000) -or !$errors.Wait(1000) -or $read.Result -eq $out.Length -or $errors.Result -eq $err.Length) {
                throw 'Incomplete or oversized SSH response.'
            }
            if ($client.ExitCode -ne 0) {
                if ([string]::new($err,0,$errors.Result) -match 'host key verification failed|identification has changed') {
                    throw 'Host key mismatch. Verify the station identity in person.'
                }
                throw 'SSH failed. Check the event network, delayed startup, the loaded event key and the station fingerprint.'
            }
            return [string]::new($out,0,$read.Result)
        } finally {$client.Dispose()}
    }

    function Get-FieldReading($Reply,[string]$Name,[double]$Limit,[switch]$Whole) {
        # No pipeline output can become {} in a PowerShell 5.1 hashtable. Preserve missing readings as JSON null.
        $property=$Reply.PSObject.Properties[$Name]
        if (!$property) {return $null}
        $value=$property.Value
        if ($value -isnot [int] -and $value -isnot [long] -and $value -isnot [double] -and $value -isnot [decimal]) {return $null}
        if (![double]::IsNaN($value) -and $value -ge 0 -and $value -le $Limit) {
            if ($Whole) {
                if ($value -eq [math]::Floor([double]$value)) {return [long]$value}
            } else {return [math]::Round([double]$value,1)}
        }
        return $null
    }

    function Get-FieldApps($Reply,[string]$Name,[string[]]$Allowed) {
        $property=$Reply.PSObject.Properties[$Name]
        if (!$property -or $property.Value -isnot [string] -or $property.Value.Length -gt 48) {return}
        if (!$property.Value.Length) {return ''}
        $items=$property.Value -split ', '
        $known=@($Allowed | Where-Object {$_ -cin $items})
        if ($known.Count -eq $items.Count) {return ($known -join ', ')}
    }

    function Test-FieldSeat($Seat,[switch]$RemoteDesktop) {
        Invoke-FieldOperation {
            $roster=Read-Roster
            $entry=Get-CurrentSeat $roster $Seat
            Assert-ProtectedKey (Join-Path $EventDir 'operator_ed25519')
            if (!(Test-Client) -or !(Test-Agent) -or !(Test-AgentIdentity $Seat.EventFingerprint)) {
                throw 'Load the event key in the operator console before checking a station.'
            }
            $pin=New-VerifiedPin $entry
            $outcome='failed'
            try {
                Write-TerminalEvent $entry.Host 'Status' 'start'
                # All SSH arguments are whitespace-free options from the validated roster.
                # Only the canonical PC-NN label can vary in the fixed read-only command.
                $opts=@(Get-TerminalOptions $roster $entry $pin $false) -creplace '^-t$','-T'
                if ($opts -match '[\s"]') {throw 'Unexpected SSH option.'}
                $remote='$svc=Get-CimInstance Win32_Service | Where-Object Name -eq sshd; '+
                    '($svc.StartMode -eq ''Auto'' -and $svc.DelayedAutoStart); '+
                    'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File ''C:\Program Files\Station Maintenance\12-Actions.ps1'' -Action Status -ExpectedHost '+$entry.Host+'; exit $LASTEXITCODE'
                if ($RemoteDesktop) {
                    # Obtain the certificate identifier independently of the RDP connection.
                    $probe='$rdp=Get-CimInstance -Namespace root\cimv2\TerminalServices -ClassName Win32_TSGeneralSetting | Where-Object TerminalName -eq RDP-tcp; '+
                        'if ($rdp.UserAuthenticationRequired -ne 1 -or $rdp.SecurityLayer -notin 1,2 -or !(Test-Path -LiteralPath ''C:\Program Files\Station Maintenance\StationDeskRdp.txt'') -or !(Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction SilentlyContinue)) {throw ''Check local RDP enrollment''}; '+
                        '([string]$rdp.SSLCertificateSHA1Hash).Replace('' '','''').ToUpperInvariant(); '
                    $remote=$probe+$remote
                }
                $raw=Invoke-FieldStatusClient ('-n '+($opts -join ' ')+' "'+$remote+'"')
                $parts=$raw.Trim() -split '\r?\n'
                if ($RemoteDesktop) {
                    if ($parts.Count -ne 3 -or $parts[0] -cnotmatch '^[A-F0-9]{40}\z') {
                        throw 'No verified RDP certificate. Use Check RDP at the station.'
                    }
                    $thumb=$parts[0]
                    $parts=$parts[1..2]
                }
                if ($parts.Count -ne 2 -or $parts[0] -cnotin 'True','False') {throw 'Unexpected station status format.'}
                try {$reply=ConvertFrom-Json -InputObject $parts[1] -ErrorAction Stop}
                catch {throw 'Invalid station status response.'}
                if ($reply.Ok -isnot [bool] -or !$reply.Ok -or (Get-PropertyText $reply 'Host') -cne $entry.Host) {
                    throw 'Station status did not confirm the requested seat.'
                }
                $player=(Get-PropertyText $reply 'Session') -ceq 'User'
                $delayed=$parts[0] -ceq 'True'
                $session=if ($player) {'User'} else {'Check locally'}
                $outcome=if ($player -and $delayed) {'ok'} else {'review'}
                if ($RemoteDesktop) {
                    return [pscustomobject]@{Host=$entry.Host; Address=$entry.Address; Fingerprint=$Seat.Fingerprint; Thumbprint=$thumb}
                }
                [pscustomobject]@{Host=$entry.Host;Ok=($player -and $delayed);Session=$session;Delayed=$delayed
                    Cpu=Get-FieldReading $reply Cpu 100
                    FreeRamGB=Get-FieldReading $reply FreeRamGB 65536
                    FreeDiskGB=Get-FieldReading $reply FreeDiskGB 1048576
                    UptimeSec=Get-FieldReading $reply UptimeSec 315576000 -Whole
                    Gpu=Get-FieldReading $reply Gpu 100
                    TempC=Get-FieldReading $reply TempC 150
                    Games=Get-FieldApps $reply Games @('CS2','VALORANT','Fortnite')
                    Launchers=Get-FieldApps $reply Launchers @('Steam','Epic','Riot')
                    Detail="Authenticated SSH status from $($entry.Host). Player session = $session. Delayed startup = $delayed."}
            } finally {
                [IO.File]::Delete((Join-Path $EventDir $pin))
                Write-TerminalEvent $entry.Host 'Status' $outcome
            }
        }
    }

    Export-ModuleMember -Function Get-FieldEvent,Set-FieldOperatorWifi,Export-FieldSetup,Get-FieldCandidates,Confirm-FieldSeat,Remove-FieldSeat,Test-FieldSeat
}
