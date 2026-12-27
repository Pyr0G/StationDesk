function Select-PublicFile4([string]$Filter){
    $dialog=[Microsoft.Win32.OpenFileDialog]::new()
    $dialog.Filter=$Filter;$dialog.CheckFileExists=$true
    if ($dialog.ShowDialog($w)){return $dialog.FileName}
    return ''
}
function Get-DefaultFlexibleSeats4 {
    foreach ($i in 1..10){'PC-{0:00}' -f $i}
}
function Get-EventDataPath4([string]$File){
    if (!$ui.Event.Fingerprint -or $File -notin 'map','jobs','pilots'){throw 'Open the event first.'}
    $id=Get-StudioGameHash ([Text.Encoding]::UTF8.GetBytes($ui.Event.Fingerprint))
    return "$(DataDir)\$File-$id.json"
}
function Get-EventMapPin4 {
    if ($ui.Demo -or !$ui.Event.Fingerprint){return}
    $path=Get-EventDataPath4 map
    if (![IO.File]::Exists($path)){return}
    try {
        $pin=[Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $path 512))|ConvertFrom-Json
        if ($pin.Version -cnotmatch '^[1-9][0-9]{9}\z' -or $pin.Hash -cnotmatch '^[0-9A-F]{64}\z'){throw 'Invalid pin'}
        return $pin
    } catch {return @{Version='Invalid';Hash='Review event assignments'}}
}
function Save-ApprovedMapPin4($Request) {
    if (!$ui.Server -or $ui.Demo -or $Request.Action -cne 'PublishMap' -or
        $Request.Payload.Tag -cnotmatch '^[1-9][0-9]{9}\z' -or $Request.Payload.Hash -cnotmatch '^[A-F0-9]{64}\z' -or
        (Get-StudioGameHash $Request.Payload.Bytes) -cne $Request.Payload.Hash){throw 'Review the seat list and event first.'}
    $pinPath=Get-EventDataPath4 map
    $gate=[Threading.Mutex]::new($false,'Local\StationDesk-Assignments-'+[IO.Path]::GetFileNameWithoutExtension($pinPath))
    $held=$false
    try {
        try {$held=$gate.WaitOne(1200)}catch [Threading.AbandonedMutexException]{$held=$true}
        if (!$held){throw 'Another operator is saving an assignment list.'}
        $stored=Get-EventMapPin4
        if ($Request.PreviousPin -cne "$($stored.Version).$($stored.Hash)" -or
            ($stored -and ($Request.Payload.Tag -clt $stored.Version -or
            ($Request.Payload.Tag -ceq $stored.Version -and $Request.Payload.Hash -cne $stored.Hash)))){
            throw 'The event list changed. Refresh and review it again.'
        }
        foreach($n in $Request.Names) {
            $s=$ui.Status[$n]
            if ($s.MapVersion -and ($s.MapVersion -cgt $Request.Payload.Tag -or
                ($s.MapVersion -ceq $Request.Payload.Tag -and $s.MapHash -cne $Request.Payload.Hash))){
                throw "$n already has a newer or conflicting list. Review station assignments before publishing."
            }
        }
        $meta=@{Hash=$Request.Payload.Hash;Version=$Request.Payload.Tag}
        Write-StudioGameBytes $pinPath ([Text.Encoding]::ASCII.GetBytes(($meta|ConvertTo-Json -Compress))) -Replace:([IO.File]::Exists($pinPath))
        $check=Get-EventMapPin4
        if ($check.Hash -cne $meta.Hash -or $check.Version -cne $meta.Version){throw 'Could not verify the saved event list.'}
        $ui.MapPin=$check
    } finally {if ($held){$gate.ReleaseMutex()};$gate.Dispose()}
}
function Confirm-Distribution4($request,[string]$summary,[string]$preview='',$image=$null) {
    $popup=[Windows.Window]::new()
    $popup.Owner=$w;$popup.Title='Review distribution';$popup.WindowStartupLocation='CenterOwner'
    $popup.Width=Get-DialogWidth4 690;$popup.Height=[Math]::Min(660,[Windows.SystemParameters]::WorkArea.Height-20)
    $popup.Background='#15121D';$popup.Foreground=$white
    foreach($key in $w.Resources.Keys){$popup.Resources[$key]=$w.Resources[$key]}
    $p=Panel $null dock '22';$popup.Content=$p
    $top=Panel $p;[Windows.Controls.DockPanel]::SetDock($top,'Top')
    Txt $top $request.Action 21 $white SemiBold '0,0,0,8'
    Txt $top "Recipients    $($request.Names -join ', ')" 14 $accent SemiBold '0,0,0,8'
    Txt $top $summary 14 $muted Normal '0,0,0,10'
    $bottom=Panel $p;[Windows.Controls.DockPanel]::SetDock($bottom,'Bottom')
    Add-DialogButtons4 $popup $bottom 'Confirm and recheck seats'
    if ($image) {
        $pic=[Windows.Controls.Image]::new();$pic.Source=$image;$pic.Stretch='Uniform';Put $p $pic
    } else {
        $view=[Windows.Controls.TextBox]::new();$view.IsReadOnly=$true;$view.FontFamily='Consolas'
        $view.TextWrapping='Wrap';$view.VerticalScrollBarVisibility='Auto';$view.Text=$preview;Put $p $view
    }
    return $popup.ShowDialog() -eq $true
}
function New-PresetTransfer4([string]$Path,[string]$Expected) {
    $pack=Get-StudioPreset $Path
    if ($Expected -notmatch '^[0-9a-f]{64}\z' -or $pack.ManifestHash -ine $Expected){throw 'Confirm the independently approved preset digest first.'}
    $doc=[ordered]@{Config=[Convert]::ToBase64String($pack.Cfg);Graphics='';Manifest=[Convert]::ToBase64String($pack.ManifestBytes)}
    if($pack.Video){$doc.Graphics=[Convert]::ToBase64String($pack.VideoBytes)}
    $bytes=[Text.Encoding]::ASCII.GetBytes(($doc|ConvertTo-Json -Compress))
    $preview=[Text.Encoding]::UTF8.GetString($pack.Cfg)
    if($pack.Video){$preview+="`r`n`r`nGraphics applied to the active profile separately`r`n"+[Text.Encoding]::ASCII.GetString($pack.VideoBytes)}
    return @{Bytes=$bytes;Hash=Get-StudioGameHash $bytes;Tag=$pack.ManifestHash;Preview=$preview}
}
function Request-Distribution4($Action) {
    if (!$ui.Server -or $ui.Demo -or (Busy4)){throw 'Use the live dashboard after active checks finish.'}
    $individual=$Action -ceq 'PlayerSignIn'
    $mixed=$Action -ceq 'MixedSignIn'
    $strict=$Action -ceq 'StrictSignIn'
    $flexible=$Action -ceq 'FlexibleSignIn'
    $sourceHash=''
    if ($mixed -and (!$ui.ShowSteamPlan -or $ui.FlexibleSeats -or !$ui.PlayerSeats -or $ui.PlayerSeats.Count -ge 10)){
        throw 'Choose one to nine Player only seats and set the rest to Event only.'
    }
    if ($flexible -and ($ui.PlayerSeats -or !$ui.FlexibleSeats -or (!$ui.ShowSteamPlan -and $ui.FlexibleSeats.Count -ne 10))){
        throw 'Review the Flexible seats in Choose by PC. All other playing seats must be Event only.'
    }
    # PublishMap alone is an explicit import. Preserve the reviewed file byte for byte.
    if ($individual -or $mixed -or $strict -or $flexible){$Action='PublishMap'}
    $req=New-RecipientRequest4 $Action
    $preview='';$pic=$null
    switch ($Action) {
        CacheSensor {
            $folder="$PSScriptRoot\PresentMon"
            if (![IO.Directory]::Exists($folder)){$folder=ChoosePath}
            if (!$folder){return}
            $spec=Get-FrameProvider4
            $req.Payload=New-SensorTransfer4 $folder
            $summary="Cache the signed Intel PresentMon $($spec.Version) console and its license. Capture starts separately. Replace no drivers or overlays."
            $preview="Intel Corporation   /   $($spec.Name)`r`nSHA-256   $($spec.Hash)`r`n`r`n"+[IO.File]::ReadAllText("$folder\LICENSE.txt")
        }
        CacheDriver {
            $path=Select-PublicFile4 'StationDesk driver package|*.zip'
            if (!$path){return}
            $digest=(FieldText driverHash).ToUpperInvariant()
            $meta=Read-DriverArchive4 $path (DataDir) $digest
            $req.Payload=@{Path=$path;Hash=$digest;Tag='driver'}
            $preview=$meta|ConvertTo-Json
            $summary="Cache the verified driver without installing. Review the hardware ID, publisher, build and source. SHA-256 $digest"
        }
        SetWallpaper {
            $path=Select-PublicFile4 'Desktop picture|*.jpg;*.jpeg;*.png'
            if (!$path){return}
            $bytes=Read-StudioGameBytes $path 16777216
            $pic=Read-Wallpaper4 $bytes
            $req.Payload=@{Bytes=$bytes;Hash=Get-StudioGameHash $bytes;Tag='image'}
            $summary="Desktop only. Keep the existing lock screen and restrictions. $($pic.PixelWidth) x $($pic.PixelHeight) pixels. SHA-256 $($req.Payload.Hash)"
        }
        PublishPreset {
            $path=ChoosePath;if (!$path){return}
            $req.Payload=New-PresetTransfer4 $path (FieldText publishHash)
            $preview=$req.Payload.Preview
            $current=@(foreach($n in $req.Names){"$n   $(ShowValue $ui.Status[$n].PresetHash)"})
            $summary="Install and apply event.cfg. Preserve the current startup choice and previous preset. Manifest $($req.Payload.Tag)"
            $preview="Current manifests`r`n$($current -join [Environment]::NewLine)`r`n`r`nNew event.cfg`r`n$preview"
        }
        PublishMap {
            if ($individual){$doc=New-PlayerSignIn4}
            else {
                $path=Select-PublicFile4 'Public Steam seats|*.csv'
                if (!$path){return}
                $source=Get-SeatDocument4 $path
                if ($flexible){
                    $sourceHash=$source.Hash
                    $doc=New-FlexibleSignIn4 $source $ui.FlexibleSeats
                } elseif ($mixed){
                    $sourceHash=$source.Hash
                    $doc=New-MixedSignIn4 $source $ui.PlayerSeats
                } else {
                    if ($strict){$null=Get-StrictEventAccounts4 $source}
                    $doc=$source
                }
            }
            $v=[string][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            if ($ui.MapPin.Hash -ceq $doc.Hash){$v=[string]$ui.MapPin.Version}
            if ($ui.MapPin -and $ui.MapPin.Hash -cne $doc.Hash -and $v -cle $ui.MapPin.Version){throw 'Review the event list version and system clock.'}
            $req.Payload=@{Bytes=$doc.Bytes;Hash=$doc.Hash;Tag=$v}
            $req.RequiresFlexible=[bool]$doc.HasMode
            $req.PreviousPin="$($ui.MapPin.Version).$($ui.MapPin.Hash)"
            $mode="$($doc.Count) Event   /   $(10-$doc.Count) player   /   PC-01 to PC-10"
            if ($doc.Flexible){
                $mode="$($doc.Flexible.Count) Flexible   /   $(10-$doc.Flexible.Count) Event only   /   PC-01 to PC-10"
            }
            $summary="List $v    /    $mode. Use this same version on every playing PC before remote CS2 actions."
            $preview="List SHA-256   $($doc.Hash)`r`n"
            if ($sourceHash){$preview+="Original ten-account CSV SHA-256   $sourceHash`r`n"}
            if ($doc.Flexible){
                $preview+="`r`nFlexible seats accept their assigned event account or any profile outside the ten-account list. Another seat's event account is blocked. StationDesk cannot verify who owns a personal account.`r`n"
            }
            $preview+="`r`n"+(@(foreach ($i in 1..15){
                $n='PC-{0:00}' -f $i;$team=if($i -le 5){'Team A'}elseif($i -le 10){'Team B'}else{'Extra '}
                $label=if ($doc.Map[$n]){'Event profile ending '+([string](76561197960265728L+$doc.Map[$n])).Substring(13)}else{'Player sign-in'}
                if ($n -cin $doc.Flexible){$label="Flexible   /   $label or personal account"}
                "$n    $team    $label"
            }) -join "`r`n")
            if ($doc.HasMode){$summary+=' Requires matching Server and Client builds.'}
            if ($doc.Flexible){
                $summary+=' Confirm permission for all ten event accounts. Sign out at handover.'
            } elseif ($doc.Count -gt 0 -and $doc.Count -lt 10){
                $summary+=' Confirm permission for the event accounts and review every player seat. Sign out at handover.'
            } elseif ($doc.Count){$summary+=' Confirm permission for all ten event accounts.'}
            else {$summary+=' Player sign-in for all. Sign out in Steam at each handover.'}
        }
        default {throw 'Unsupported distribution.'}
    }
    if (!(Confirm-Distribution4 $req $summary $preview $pic)){Log-Action "$Action cancelled" ($req.Names -join ', ');return}
    Assert-CurrentRecipients4 $req
    Log-Action "Approved $Action" "$($req.Names -join ', ') / $($req.Payload.Hash)"
    Start-RecipientCheck4 $req
}
