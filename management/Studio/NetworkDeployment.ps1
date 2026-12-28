# Embedded Server page. WinPE owns disk selection, local consent, DISM and boot.
function Add-NetworkLine4($desk,[string]$line) {
    $log=$desk.Log
    if ($log.Text.Length -gt 48000) {
        $log.Text=$log.Text.Substring($log.Text.IndexOf([char]10,12000)+1)
    }
    $log.AppendText(('{0:HH:mm:ss}  {1}' -f (Get-Date),$line)+[Environment]::NewLine)
    $log.ScrollToEnd()
}
function Set-NetworkState4($desk,$title,$detail,$color=$accent) {
    $desk.State.Text=$title
    $desk.State.Foreground=$color
    $desk.Detail.Text=$detail
}
function Clear-NetworkMetrics4($desk) {
    $desk.LastAck=$null
    $desk.Speed.Text=''
    $desk.Eta.Text=''
    $desk.Metrics.Visibility='Collapsed'
    $desk.Recipients.Children.Clear()
    $desk.Recipients.Tag=$null
}
function Show-NetworkTransfer4($desk,[int]$percent,[string]$report) {
    $desk.LastAck=[Diagnostics.Stopwatch]::GetTimestamp()
    $desk.Bar.Value=$percent
    $desk.Metrics.Visibility='Visible'
    $desk.Speed.Text='Measuring'
    $desk.Eta.Text='Estimating'
    if ($report -cmatch '^(.+) \| ([0-9]+\.[0-9] Mbps) \| ETA ([0-9]{2,}:[0-5][0-9]:[0-5][0-9])$') {
        $report=$Matches[1]
        $desk.Speed.Text=$Matches[2]
        $desk.Eta.Text=$Matches[3]
    }
    # Rebuild the seat list only when a transport or repair count changes.
    $changed=($desk.Recipients.Tag -cne $report)
    if ($changed) {
        $desk.Recipients.Children.Clear()
        Add-NetworkLine4 $desk $report
        foreach ($row in ($report -split '  +')) {
            if ($row -cmatch '^(PC-\d\d) (UDP|TCP) repairs=(\d+)(?: retries=(\d+))?$') {
                $route=if ($Matches[2] -eq 'UDP') {'Multicast'} else {'TCP unicast'}
                $retries=if ($Matches.ContainsKey(4)) {$Matches[4]} else {'0'}
                $color=if ($Matches[3] -ne '0' -or $retries -ne '0') {$accent} else {$white}
                Txt $desk.Recipients "$($Matches[1])   $route   Packet repairs $($Matches[3])   Block retries $retries" 13 $color Normal '0,5,8,2' $true
            }
        }
        $desk.Recipients.Tag=$report
    }
    if ($changed -or $desk.LoggedPercent -ne $percent) {
        $desk.LoggedPercent=$percent
        $message="$percent% acknowledged"
        if ($desk.Speed.Text -like '* Mbps') {$message+="  |  $($desk.Speed.Text)  |  ETA $($desk.Eta.Text)"}
        Add-NetworkLine4 $desk $message
    }
    Set-NetworkState4 $desk "Sending   $percent%" $desk.Summary
}
function Read-NetworkProgress4($desk,[string]$line,[bool]$isError) {
    if (!$isError -and $line -match '^\d{2}:\d{2}:\d{2} (\d+)% acknowledged \| (.+)$') {
        Show-NetworkTransfer4 $desk ([int]$Matches[1]) $Matches[2]
        return
    }
    Add-NetworkLine4 $desk $line
    if ($isError) {
        $desk.LastError=$line
        if ($line -match '^(STOP|FAIL)') {Set-NetworkState4 $desk 'Check sender' $line $bad}
        return
    }
    if ($line -match '^Source image SHA-256 (\d+)%') {
        $desk.Bar.Value=[int]$Matches[1]
        Set-NetworkState4 $desk "Checking source   $($Matches[1])%" 'Keep the Event drive connected. Wait for READY before using the WinPE network menu.'
    } elseif ($line -match '^READY ') {
        $desk.Bar.Value=0
        $next=if ($desk.Mode -eq 'Sample') {'6 Test multicast 2 GiB'} else {'3 Deploy Windows'}
        Set-NetworkState4 $desk "READY   /   $($desk.Target)" "On the approved PC use $next. Check the sender address $($desk.Address)." $good
    } elseif ($desk.Mode -eq 'Sample' -and $line -match '^RAM (\d+)/2048 MiB \| (.+)$') {
        $desk.Bar.Value=100.0 * [int]$Matches[1] / 2048
        Set-NetworkState4 $desk "Testing uncapped   /   $($Matches[1]) of 2048 MiB" $Matches[2]
    } elseif ($desk.Mode -eq 'Sample' -and $line -ceq 'PASS RAM multicast uncapped. No image sent.') {
        $desk.SamplePassed=[bool]$desk.SampleRate
    } elseif ($desk.Mode -eq 'Sample' -and $line -cmatch '^Uncapped \| ') {
        if ($line -cmatch '^Uncapped \| 2048 MiB \| ([\d.,]+ Mbps) effective \| repairs \d+/\d+ \| rejected \d+ \| OK$') {
            $desk.SampleRate=$Matches[1]
        }
        Set-NetworkState4 $desk 'Testing multicast in RAM' $line
    } elseif ($line -match '^All bytes sent\.') {
        Clear-NetworkMetrics4 $desk
        Set-NetworkState4 $desk 'Checking received image' 'Wait for readback on every PC. Windows installation follows on each station.'
    } elseif ($line -match '^PC-\d\d .+ (RESERVED|JOINED|RAM TEST|link check only) via ') {
        Set-NetworkState4 $desk 'Connected' $line
    } elseif ($line -match '^Multicast recovery') {
        Set-NetworkState4 $desk 'Sending' $line
    } elseif ($line -match 'falling back|UDP unavailable|left the queue|reservation expired') {
        Set-NetworkState4 $desk 'Transport changed' $line
    }
}
function Complete-NetworkRun4($desk,[int]$code) {
    $desk.Stop.IsEnabled=$false
    $desk.Stop.Visibility='Collapsed'
    $desk.Form.IsEnabled=$true
    $desk.Form.Visibility='Visible'
    if ($desk.Mode -ne 'Sample') {$desk.Uncapped.IsChecked=$false}
    Clear-NetworkMetrics4 $desk
    if ($code -ne 0 -or $desk.Cancelled -or $desk.ReadFailed -or ($desk.Mode -eq 'Sample' -and !$desk.SamplePassed)) {
        $detail=if ($desk.Cancelled) {'Stopped by the operator.'} elseif ($desk.LastError) {$desk.LastError} else {'Check the sender messages below.'}
        if ($desk.Mode -ne 'Sample') {$detail+=' Keep any incomplete PC in WinPE. Do not boot a partial installation.'}
        Set-NetworkState4 $desk 'Run incomplete' $detail $bad
    } elseif ($desk.Mode -eq 'Sample') {
        $desk.Bar.Value=100
        $desk.Qualified="$($desk.Pin)|$($desk.Address)"
        Set-NetworkState4 $desk "2 GiB multicast passed   /   $($desk.SampleRate) effective" 'Check WinPE rule cleanup. Review recipients and choose the Windows image and sending rate.' $good
    } else {
        $desk.Bar.Value=100
        Set-NetworkState4 $desk 'Image received and verified' 'On each PC, wait for PASS Deployment verified, stage accounts and power off in WinPE.' $good
    }
}
function Get-NetworkStallSeconds4([int]$count,[int]$cap) {
    # Allow two complete 2 MiB blocks per seat at the aggregate cap in case
    # every seat uses TCP. One round at 20 Mbps and 15 seats takes 12.6 s.
    if (!$cap) {return 8}
    [math]::Max(8.0,[math]::Ceiling(2 * $count * 2MB * 8 / ($cap * 1000000.0)))
}
# Read both pipes asynchronously. Never block the dispatcher on verification or a waiting seat.
function Update-NetworkDesk4($desk) {
    $proc=$desk.Process
    if (!$proc) {return}
    foreach ($pipe in $desk.Pipes) {
        for ($i=0; $i -lt 48 -and $pipe.Pending -and $pipe.Pending.IsCompleted; $i++) {
            $read=$pipe.Pending
            $pipe.Pending=$null
            if ($read.IsFaulted -or $read.IsCanceled) {
                $desk.ReadFailed=$true
                $desk.LastError='Sender output interrupted. Check the station before continuing.'
                break
            }
            if ($null -eq $read.Result) {break}
            $pipe.Pending=$pipe.Stream.ReadLineAsync()
            Read-NetworkProgress4 $desk $read.Result $pipe.IsError
        }
    }
    if ($desk.LastAck -and ([Diagnostics.Stopwatch]::GetTimestamp()-$desk.LastAck) -gt $desk.StaleSeconds*[Diagnostics.Stopwatch]::Frequency) {
        $desk.Speed.Text='Waiting'
        $desk.Eta.Text='Pending'
    }
    if ($proc.HasExited -and !$desk.Pipes[0].Pending -and !$desk.Pipes[1].Pending) {
        $code=$proc.ExitCode
        $proc.Dispose()
        $desk.Process=$null
        $desk.Pipes=$null
        Complete-NetworkRun4 $desk $code
    }
}
function Confirm-UncappedTest4($plan) {
    $detail=@("Test multicast without a rate cap on $($plan.Seats)?","Ethernet   $($plan.LocalIP)",'',
        'Use only on an isolated LAN. This test can saturate the network.',
        'In WinPE, choose 6 to check 12 MiB then 2 GiB in RAM. No Windows image or disk access.')
    return [Windows.MessageBox]::Show($w,($detail -join [Environment]::NewLine),'Uncapped RAM test','YesNo','Warning','No') -eq 'Yes'
}
function Start-NetworkRun4($desk,[string]$mode) {
    if (!$ui.Server -or $ui.Demo -or $desk.Process -or !$desk.Form.IsEnabled) {return}
    if (!$desk.Pin) {throw 'Choose the Kit.pin file from the batch used to prepare the WinPE key.'}
    if (!$desk.IP) {throw 'Connect Ethernet and select the laptop wired IPv4.'}
    $names=@($desk.SeatButtons | Where-Object IsChecked | ForEach-Object {$_.Content})
    if (!$names.Count) {throw 'Select the physical seats for this run.'}
    $uncapped=$mode -eq 'Sample' -or $desk.Uncapped.IsChecked
    $cap=0
    if ($mode -eq 'Sample') {
        if ($names.Count -ne 1) {throw 'Select one PC for the RAM test.'}
    } else {
        if (!$uncapped) {
            if ($desk.Cap.Text -cnotmatch '^[1-9][0-9]{1,2}\z') {throw 'Use a whole number between 20 and 900 Mbps.'}
            $cap=[int]$desk.Cap.Text
            if ($cap -lt 20 -or $cap -gt 900) {throw 'Use a whole number between 20 and 900 Mbps.'}
        }
        if ($mode -eq 'Auto' -and $desk.Qualified -cne "$($desk.Pin)|$($desk.IP)") {
            throw 'Test one seat in RAM with this kit and Ethernet address before automatic multicast.'
        }
    }
    $plan=New-StationSenderPlan4 -Batch $desk.Batch -Pin $desk.Pin -LocalIP $desk.IP -Seats ($names -join ',') -Mode $mode -Mbps $cap -Uncapped:$uncapped -Event $desk.Image
    $rate=if ($mode -eq 'Sample') {'Uncapped 2 GiB'} elseif ($uncapped) {'Uncapped'} else {"$cap Mbps cap"}
    $transport=switch ($mode) {Auto {'Multicast with TCP fallback'} TCP {'TCP unicast only'} Sample {'RAM test'}}
    if ($mode -eq 'Sample' -and !(Confirm-UncappedTest4 $plan)) {return}
    if ($mode -ne 'Sample') {
        $detail=@("Start the Windows sender for $($plan.Seats)?","$transport   /   $rate","Ethernet   $($plan.LocalIP)","Image   $($desk.Image)\Windows18.wim",
            "Expected SHA-256   $($plan.ImageHash)",'')
        if ($uncapped) {
            $detail+='UNCAPPED may saturate the LAN and increase packet loss. Use only on an isolated network.'
            $detail+=''
        }
        $detail+='After source verification the sender waits for all selected PCs. Each station requires local disk confirmation in WinPE.'
        if ([Windows.MessageBox]::Show($w,($detail -join [Environment]::NewLine),'Review recipients','YesNo','Warning','No') -ne 'Yes') {return}
    }
    $desk.Process=Start-StationSender4 -Plan $plan
    $desk.Form.IsEnabled=$false
    $desk.Form.Visibility='Collapsed'
    $desk.Stop.IsEnabled=$true
    $desk.Stop.Visibility='Visible'
    $desk.Log.Visibility='Visible'
    $desk.Bar.Value=0
    $desk.Mode=$mode
    $desk.StaleSeconds=Get-NetworkStallSeconds4 $names.Count $cap
    $desk.Summary="$transport   /   $rate   /   $($plan.LocalIP)"
    Clear-NetworkMetrics4 $desk
    $ui.Scroll.ScrollToHome()
    $desk.Cancelled=$false
    $desk.ReadFailed=$false
    $desk.LastError=''
    $desk.Target=$plan.Seats
    $desk.Address=$plan.LocalIP
    $desk.Pipes=@(foreach ($stream in 'StandardOutput','StandardError') {
        $reader=$desk.Process.$stream
        @{Stream=$reader;IsError=($stream -eq 'StandardError');Pending=$reader.ReadLineAsync()}
    })
    if ($mode -eq 'Sample') {
        $desk.SamplePassed=$false
        $desk.SampleRate=''
        $desk.Qualified=''
        Set-NetworkState4 $desk 'Starting RAM test' 'No image or station disk access.'
    } else {
        Set-NetworkState4 $desk 'Checking source' 'Keep the drive and Ethernet connected.'
    }
    Add-NetworkLine4 $desk "$($desk.Summary)   /   $($plan.Seats)"
}

function Set-NetworkLink4($desk,[string]$ip) {
    if ($desk.Qualified -and $desk.IP -ne $ip) {
        $desk.Qualified=''
        $desk.Bar.Value=0
        Set-NetworkState4 $desk 'Adapter changed' 'Run the RAM test again before sending multicast on this adapter.'
    }
    $desk.IP=$ip
    foreach ($b in $desk.Links.Children) {
        if ($b -is [Windows.Controls.Button]) {
            $selected=$b.Tag.Value -eq $ip
            $b.Background=if ($selected) {'#402921'} else {'#25212C'}
            $b.Foreground=if ($selected) {$accent} else {$white}
            $b.BorderBrush=if ($selected) {'#A96337'} else {'#403946'}
        }
    }
}
function Update-NetworkLinks4($desk) {
    $desk.Links.Children.Clear()
    $links=if ($ui.Demo) {[pscustomobject]@{Name='Ethernet';Address='192.0.2.10'}} else {Get-NetworkWired4}
    foreach ($link in $links) {
        $null=New-NetworkButton4 $desk.Links "$($link.Name)   $($link.Address)" IP $link.Address
    }
    if (!$links) {Txt $desk.Links 'Connect Ethernet, then refresh.' 13 $accent}
    $ip=if (@($links).Count -eq 1) {$links.Address} elseif ($desk.IP -in $links.Address) {$desk.IP}
    Set-NetworkLink4 $desk $ip
}
function Set-NetworkKit4($desk,$kit) {
    if ($desk.Pin -cne $kit.Pin) {
        $desk.Qualified=''
        $desk.SamplePassed=$false
        $desk.SampleRate=''
        $desk.Bar.Value=0
    }
    $desk.Batch=$kit.Batch
    $desk.Pin=$kit.Pin
    $desk.KitLabel.Text=[IO.Path]::GetFileName($kit.Batch)
    $desk.KitLabel.ToolTip=$kit.Batch
    $desk.Digest.Text=$kit.Pin
    $desk.ExportKit.IsEnabled=$true
    Set-NetworkState4 $desk 'Kit verified' 'Compare the SHA-256 with WinPE. Select one seat for the RAM test.'
}
function Confirm-NetworkKit4([string]$title,[string[]]$details) {
    return [Windows.MessageBox]::Show($w,($details -join [Environment]::NewLine),$title,'YesNo','Warning','No') -eq 'Yes'
}
function New-NetworkUsbDialog4($targets,[string]$pin) {
    $dlg=[Windows.Window]::new()
    $dlg.Owner=$w;$dlg.Title='Export to USB';$dlg.WindowStartupLocation='CenterOwner'
    $dlg.Width=Get-DialogWidth4 590;$dlg.SizeToContent='Height';$dlg.ResizeMode='NoResize'
    $dlg.MaxHeight=[Windows.SystemParameters]::WorkArea.Height-20
    $dlg.Background='#15121D';$dlg.Foreground=$white
    foreach ($key in $w.Resources.Keys) {$dlg.Resources[$key]=$w.Resources[$key]}
    $scroll=[Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility='Auto';$scroll.HorizontalScrollBarVisibility='Disabled'
    $p=Panel $null stack '23';$scroll.Content=$p;$dlg.Content=$scroll
    Txt $p 'Select the WinPE USB drive' 20 $white SemiBold '0,0,0,9'
    Txt $p 'Check the drive letter, model and capacity. Export writes the private StationNet folder without formatting the drive. Ventoy is excluded.' 14 $muted
    Txt $p $pin 13 $accent Normal '0,9,0,12' $true
    $export=[Windows.Controls.Button]::new()
    $export.Content='Export to USB';$export.IsEnabled=$false
    $export.Background=$w.Resources['Sun'];$export.Foreground='#15121D'
    $export.Add_Click({param($sender,$eventArgs) [Windows.Window]::GetWindow($sender).DialogResult=$true})
    foreach ($target in $targets) {
        $choice=[Windows.Controls.RadioButton]::new()
        $choice.Margin='0,5,0,7'
        $label=[Windows.Controls.TextBlock]::new()
        $label.Text=$target.Name;$label.TextWrapping='Wrap';$label.Foreground=$white
        $choice.Content=$label
        $choice.Tag=@{Target=$target;Export=$export}
        $choice.Add_Checked({
            param($sender,$eventArgs)
            [Windows.Window]::GetWindow($sender).Tag=$sender.Tag.Target
            $sender.Tag.Export.IsEnabled=$true
        })
        Put $p $choice
    }
    $row=Panel $p wrap '0,12,0,0'
    $cancel=[Windows.Controls.Button]::new();$cancel.Content='Cancel';$cancel.IsCancel=$true
    Put $row $cancel
    Put $row $export
    [Windows.Input.FocusManager]::SetFocusedElement($dlg,$cancel)
    return $dlg
}
function Select-NetworkUsb4($targets,[string]$pin) {
    $dlg=New-NetworkUsbDialog4 $targets $pin
    if ($dlg.ShowDialog() -eq $true) {return $dlg.Tag}
}
function Show-NetworkUsbProgress4($desk,[string]$title) {
    Set-NetworkState4 $desk $title 'Keep the USB drive connected until verification finishes.'
    $ui.Scroll.ScrollToHome()
    # Render before synchronous device queries and boot-image verification.
    $desk.Root.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::Loaded)
}
function Invoke-NetworkKitAction4($desk,[string]$action) {
    if (!$ui.Server -or $ui.Demo -or $desk.Process -or !$desk.Form.IsEnabled) {return}
    $desk.Form.IsEnabled=$false
    try {
        if ($action -eq 'CreateKit') {
            $detail=@('Create a kit with a fresh private key and make it active?',
                'Existing kits stay on the laptop. Reuse the current kit for more PCs or repeat runs.',
                '', 'After creating a new kit, export it to your WinPE USB drive and boot each PC with that matching kit.')
            if (!(Confirm-NetworkKit4 'Create kit' $detail)) {return}
            Set-NetworkKit4 $desk (New-NetworkKit4)
            Set-NetworkState4 $desk 'New kit active' 'Export to USB before booting WinPE. Compare the kit SHA-256 on each station.' $good
        } elseif ($action -eq 'ExportKit') {
            if (!$desk.Pin -or !$desk.Batch) {throw 'Choose or create a kit before exporting.'}
            Show-NetworkUsbProgress4 $desk 'Finding WinPE drives'
            $targets=@(Get-NetworkUsbTargets4)
            if (!$targets.Count) {throw 'Connect the prepared WinPE USB drive and try again. Ventoy is excluded.'}
            $t=Select-NetworkUsb4 $targets $desk.Pin
            if (!$t) {
                Set-NetworkState4 $desk 'Export cancelled' 'No USB drive selected.'
                return
            }
            $params=@{Batch=$desk.Batch;Pin=$desk.Pin;Letter=$t.Letter;Identity=$t.Identity}
            Show-NetworkUsbProgress4 $desk "Verifying and exporting to $($t.Letter):"
            try {$result=Export-NetworkKit4 @params}
            catch {
                $old=$_.Exception.Data['StationNetExistingPin']
                if ($_.Exception -isnot [InvalidOperationException] -or $old -isnot [string] -or
                    $old -cnotmatch '^[A-F0-9]{64}\z' -or $old -ceq $desk.Pin) {throw}
                $detail=@("Replace the existing StationNet folder on $($t.Name)?",'',
                    "Current USB kit   $old","New kit   $($desk.Pin)",'',
                    'Server will back up the old kit on this laptop before replacing it. The drive will not be formatted.')
                if (!(Confirm-NetworkKit4 'Replace USB kit' $detail)) {
                    Set-NetworkState4 $desk 'Replacement cancelled' 'The USB drive still contains its previous kit.'
                    return
                }
                Show-NetworkUsbProgress4 $desk "Backing up and replacing the kit on $($t.Letter):"
                $result=Export-NetworkKit4 @params -Replace -ExistingPin $old
            }
            Set-NetworkState4 $desk 'USB kit verified' "$result You can now safely eject $($t.Letter):" $good
        }
        $ui.Scroll.ScrollToHome()
    } finally {$desk.Form.IsEnabled=$true}
}
function Select-NetworkFile4($desk,[string]$file) {
    $picker=[Microsoft.Win32.OpenFileDialog]::new()
    $picker.Title="Select $file"
    $picker.Filter="$file|$file"
    $picker.CheckFileExists=$true
    if (!$picker.ShowDialog($w)) {return}
    if ([IO.Path]::GetFileName($picker.FileName) -ine $file) {throw "Select $file."}
    $folder=[IO.Path]::GetDirectoryName($picker.FileName)
    if ($file -eq 'Kit.pin') {
        Set-NetworkKit4 $desk (Get-NetworkKit4 $folder)
    } else {
        $desk.Image=$folder
        $desk.ImageLabel.Text=$picker.FileName
    }
}
function Invoke-NetworkClick4($desk,$tag) {
    if (!$ui.Server -or $ui.Demo) {return}
    if (($desk.Process -or !$desk.Form.IsEnabled) -and $tag.Action -ne 'Stop') {return}
    switch ($tag.Action) {
        Pick {Select-NetworkFile4 $desk $tag.Value}
        CreateKit {Invoke-NetworkKitAction4 $desk 'CreateKit'}
        ExportKit {Invoke-NetworkKitAction4 $desk 'ExportKit'}
        Refresh {Update-NetworkLinks4 $desk}
        IP {Set-NetworkLink4 $desk $tag.Value}
        Sample {Start-NetworkRun4 $desk 'Sample'}
        Send {Start-NetworkRun4 $desk $(if ($desk.Tcp.IsChecked) {'TCP'} else {'Auto'})}
        Stop {
            $active=$desk.Process
            if (!$active -or $active.HasExited) {return}
            $warning=if ($desk.Mode -eq 'Sample') {'End this RAM test?'} else {
                "Interrupt the sender for $($desk.Target)? A station may have already formatted its disk. Keep incomplete stations in WinPE and do not boot them."
            }
            if ([Windows.MessageBox]::Show($w,$warning,'Stop sender','YesNo','Warning','No') -eq 'Yes' -and
                $desk.Process -eq $active -and !$active.HasExited) {
                $active.Kill()
                $desk.Cancelled=$true
                $desk.Stop.IsEnabled=$false
            }
        }
    }
}
function New-NetworkButton4($parent,$text,$action,$value=$null,$style='') {
    $button=[Windows.Controls.Button]::new()
    $button.Content=$text
    $button.Tag=@{Action=$action;Value=$value}
    if ($style -eq 'primary') {
        $button.Background=$w.Resources['Sun'];$button.Foreground='#23141B';$button.BorderBrush='#FFBA84'
    } elseif ($style -eq 'danger') {
        $button.Background='#3B1A29';$button.Foreground='#FF91A2';$button.BorderBrush='#773345'
    }
    $button.Add_Click({
        param($sender,$eventArgs)
        $desk=$ui.NetworkDesk
        try {Invoke-NetworkClick4 $desk $sender.Tag}
        catch {
            Set-NetworkState4 $desk 'Check network deployment' $_.Exception.Message $bad
            $ui.Scroll.ScrollToHome()
        }
    })
    Put $parent $button
    return $button
}
function New-NetworkLabel4($parent,$text,$size=13,$color=$muted,$mono=$false) {
    Txt $parent $text $size $color Normal '0,0,0,6' $mono
    return $parent.Children[$parent.Children.Count-1]
}
function New-NetworkDesk4 {
    $desk=@{Root=(Panel $null)}
    $body=$desk.Root
    $status=Box $body '19,13' '#211A25' '0,0,0,14' '#4A3640'
    $actions=Panel $status dock
    $desk.Stop=New-NetworkButton4 $actions 'Stop sender' Stop $null danger
    $desk.Stop.IsEnabled=$false
    $desk.Stop.Visibility='Collapsed'
    [Windows.Controls.DockPanel]::SetDock($desk.Stop,'Right')
    $desk.Metrics=Panel $actions line '12,0,12,0'
    [Windows.Controls.DockPanel]::SetDock($desk.Metrics,'Right')
    $speed=Panel $desk.Metrics stack '0,0,24,0'
    Txt $speed 'Speed' 12 $muted SemiBold
    $desk.Speed=New-NetworkLabel4 $speed '' 20 $good $true
    $eta=Panel $desk.Metrics
    Txt $eta 'Transfer ETA' 12 $muted SemiBold
    $desk.Eta=New-NetworkLabel4 $eta '' 20 $white $true
    $desk.Eta.ToolTip='Estimated time left to send the image. Readback and installation follow.'
    $desk.Metrics.Visibility='Collapsed'
    $summary=Panel $actions stack '0,0,10,0'
    $desk.State=New-NetworkLabel4 $summary 'Waiting for a kit' 17 $accent
    $desk.Detail=New-NetworkLabel4 $summary 'Choose an existing Kit.pin or create a new kit and export it to your WinPE USB drive.'
    $desk.Bar=[Windows.Controls.ProgressBar]::new()
    $desk.Bar.Height=5;$desk.Bar.Background='#392F43';$desk.Bar.Foreground=$good;$desk.Bar.BorderThickness='0'
    Put $status $desk.Bar
    $desk.Recipients=Tiles $status 3 '0,1,0,0'
    $desk.Form=Panel $body
    $p=Card $desk.Form '1   /   WinPE kit and Ethernet'
    $row=Panel $p wrap
    $null=New-NetworkButton4 $row 'Choose Kit.pin' Pick 'Kit.pin'
    $create=New-NetworkButton4 $row 'Create kit' CreateKit
    if (![IO.File]::Exists("$PSScriptRoot\StationNetTemplate.zip")) {
        $create.IsEnabled=$false
        $desk.Detail.Text='Choose Kit.pin from a trusted local build. Create kit needs a Server built with a WinPE template.'
    }
    $desk.ExportKit=New-NetworkButton4 $row 'Export to USB' ExportKit
    $desk.ExportKit.IsEnabled=$false
    $desk.KitLabel=New-NetworkLabel4 $row 'Choose the private WinPE batch.'
    $desk.Digest=New-NetworkLabel4 $p 'The kit SHA-256 will appear here.' 13 $accent $true
    $row=Panel $p dock '0,5,0,0'
    $refresh=New-NetworkButton4 $row 'Refresh adapters' Refresh
    [Windows.Controls.DockPanel]::SetDock($refresh,'Right')
    $desk.Links=Panel $row wrap
    Update-NetworkLinks4 $desk
    $p=Card $desk.Form '2   /   Recipients' 'Choose one test seat first. Add the remaining stations before starting the sender.'
    $grid=Tiles $p 5 '0,0,0,5'
    $desk.SeatButtons=@(foreach ($n in 1..15) {
        $choice=[Windows.Controls.CheckBox]::new()
        $choice.Content='PC-{0:00}' -f $n
        $choice.FontSize=14;$choice.Foreground=$white;$choice.Margin='0,3,0,9';$choice.Cursor='Hand'
        $choice.VerticalContentAlignment='Center'
        Put $grid $choice
        $choice
    })
    $row=Panel $p wrap
    $null=New-NetworkButton4 $row 'Multicast 2 GiB' Sample $null primary
    Txt $p 'Uncapped RAM test on an isolated LAN. When READY, choose 6 in WinPE. No image or disk access.' 13 $muted
    $p=Card $desk.Form '3   /   Send Windows' 'Multicast switches to TCP if needed. TCP only skips the RAM test. Confirm each disk locally in WinPE.'
    $row=Panel $p dock
    $null=New-NetworkButton4 $row 'Choose Windows18.wim' Pick 'Windows18.wim'
    $desk.ImageLabel=New-NetworkLabel4 $row 'Select the approved image for this kit.'
    $row=Panel $p wrap '0,4,0,0'
    Txt $row 'Cap in Mbps' 13 $muted SemiBold '0,0,10,7'
    $desk.Cap=[Windows.Controls.TextBox]::new();$desk.Cap.Width=72;$desk.Cap.MaxLength=3;$desk.Cap.Text='250'
    [Windows.Automation.AutomationProperties]::SetName($desk.Cap,'Rate cap in Mbps')
    Put $row $desk.Cap
    foreach ($option in 'Uncapped','Tcp') {
        $box=[Windows.Controls.CheckBox]::new()
        $box.Content=if ($option -eq 'Tcp') {'TCP only'} else {'Uncapped'}
        $box.Foreground=$white
        $box.VerticalAlignment='Center';$box.VerticalContentAlignment='Center';$box.Margin='10,0,16,7'
        Put $row $box
        $desk[$option]=$box
    }
    $null=New-NetworkButton4 $row 'Review and start sender' Send $null primary
    $desk.Warning=New-NetworkLabel4 $p 'Uncapped sending can saturate the LAN. Use only on an isolated network.' 13 $accent
    $desk.Warning.Visibility='Collapsed'
    $desk.Uncapped.Add_Checked({
        $ui.NetworkDesk.Cap.IsEnabled=$false
        $ui.NetworkDesk.Cap.Opacity=0.45
        $ui.NetworkDesk.Warning.Visibility='Visible'
    })
    $desk.Uncapped.Add_Unchecked({
        $ui.NetworkDesk.Cap.IsEnabled=$true
        $ui.NetworkDesk.Cap.Opacity=1
        $ui.NetworkDesk.Warning.Visibility='Collapsed'
    })
    $desk.Log=[Windows.Controls.TextBox]::new();$desk.Log.IsReadOnly=$true
    $desk.Log.FontFamily='Consolas';$desk.Log.TextWrapping='Wrap';$desk.Log.FontSize=13
    $desk.Log.VerticalScrollBarVisibility='Auto';$desk.Log.Height=205;$desk.Log.IsReadOnlyCaretVisible=$true
    [Windows.Automation.AutomationProperties]::SetName($desk.Log,'Sender activity')
    Put $body $desk.Log
    $desk.Log.Visibility='Collapsed'
    if ($ui.Demo) {
        $desk.Form.IsEnabled=$false
        Set-NetworkState4 $desk 'Preview' 'Sample data only. Open the live Server to choose a kit and run the sender.'
    } else {
        try {
            $activeKit=Get-ActiveNetworkKit4
            if ($activeKit) {Set-NetworkKit4 $desk $activeKit}
        } catch {
            Set-NetworkState4 $desk 'Check the active kit' $_.Exception.Message $bad
        }
    }
    return $desk
}
