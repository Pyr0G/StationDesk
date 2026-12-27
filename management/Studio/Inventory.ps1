# The roll-out group is computed from the full hardware snapshot. Filtering
# here only changes what is displayed. It never changes recipients or approvals.
$serviceViews4=[ordered]@{Updates='Windows Update';Inventory='Hardware';Drivers='Driver packages';History='Job history';Capture='Frame capture'}
function Get-InventoryRows4($Rows,[string]$Filter,[string]$Query=''){
    foreach ($row in $Rows){
        $matchesGroup=switch ($Filter){
            Overview {$row.Status -notin 'Installed' -or $row.Name -in 'Display','SCSIAdapter','HDC','DiskDrive' -or ($row.Name -eq 'Net' -and $row.Detail -match 'PCI\\|USB\\')}
            Issues {$row.Status -like 'Error*' -or $row.Status -in 'Review','Failed','Conflict'}
            Graphics {$row.Name -in 'Graphics output','Display'}
            Network {$row.Name -in 'Ethernet','Net'}
            Storage {$row.Name -in 'HDC','DiskDrive','SCSIAdapter'}
            Audio {$row.Name -in 'Media','AudioEndpoint'}
            System {$row.Name -in 'System','Baseboard','Operating system','Firmware','Extension'}
            All {$true}
            default {throw 'Choose a hardware group.'}
        }
        if (!$matchesGroup){continue}
        if ($Query -and "$($row.Name) $($row.Status) $($row.Detail)".IndexOf($Query,[StringComparison]::OrdinalIgnoreCase) -lt 0){continue}
        $row
    }
}
function Get-DriverHint4($Item,$Record){
    $version=($Record.Hardware.Rows|Where-Object Name -eq 'Operating system'|Select-Object -First 1).Detail
    $build=[regex]::Match($version,'\b10\.0\.(\d{5})\b').Groups[1].Value
    $parts=$Item.Detail -split '   /   '
    $provider=[regex]::Match([string]$parts[1],'^(.+?) [0-9]+(?:\.[0-9]+){3}$').Groups[1].Value
    $id=if ($parts.Count -in 4,5 -and $parts[3] -cmatch '^(?:PCI|USB|HDAUDIO|INTELAUDIO|ACPI)\\[A-Z0-9_&.-]{4,190}\z'){$parts[3]}
    $recovery=if ($id -and $parts.Count -eq 5 -and $Item.Status -ceq 'Error 28' -and
        $parts[4] -cmatch '^Recovery ID (PCI\\VEN_[A-F0-9]{4}&DEV_[A-F0-9]{4}|ACPI\\[A-Z0-9]{7,8})\z'){$Matches[1]}
    return @{Hardware=[string]$id;RecoveryID=[string]$recovery;Provider=$provider;Build=$build}
}
function Draw-Inventory4($parent,$Record){
    $hw=$Record.Hardware
    $name=$ui.Focus
    if (!$hw){
        $p=Card $parent "$name   /   Hardware inventory" 'Choose Hardware inventory to compare boards, operating systems, devices, faults and compatible driver packages.'
        return
    }
    $p=Card $parent "$name   /   Hardware inventory" "$($hw.At.ToString('HH:mm:ss'))    $($hw.Text)"
    if (!$hw.Ok){Txt $p 'Check the connection and read the inventory again.' 13 $bad;return}
    if ($ui.Server){
        $group=Get-RolloutHardware4 $Record
        if ($group){
            $similar=@(foreach($s in $ui.Seats){
                if ((Get-RolloutHardware4 $ui.Servicing[(Get-MaintenanceKey4 $s)]) -ceq $group){$s.Host}
            })
            Pair $p "Hardware group   $($group.Substring(0,8))" ($similar -join ', ') $violet
        } else {Txt $p 'No rollout group. A complete inventory less than 30 minutes old is required.' 13 $accent}
    }
    $filter=if($ui.DeviceFilter){$ui.DeviceFilter}else{'Overview'}
    $r=Panel $p wrap '0,9,0,0'
    foreach ($item in 'Overview','Issues','Graphics','Network','Storage','Audio','System','All'){
        $title=if ($item -eq 'Issues'){"Issues ($(@(Get-InventoryRows4 $hw.Rows Issues).Count))"}else{$item}
        Btn $r $title inventoryFilter $item $(if ($filter -ceq $item){'selected'}else{'tiny'})
    }
    $line=Panel $p dock '0,4,0,8'
    $tools=Panel $line wrap '9,0,0,0';[Windows.Controls.DockPanel]::SetDock($tools,'Right')
    Btn $tools 'Search all' inventorySearch go
    Btn $tools 'Reset' inventorySearch reset ghost
    $fields=Panel $line
    Entry $fields hwQuery '' $ui.DeviceQuery 0 96
    $ui.Fields.hwQuery.ToolTip='Device, hardware ID, provider or version'
    [Windows.Automation.AutomationProperties]::SetName($ui.Fields.hwQuery,'Search inventory')
    $ui.Fields.hwQuery.Add_KeyDown({param($source,$evt) if ($evt.Key -eq 'Return'){$evt.Handled=$true;Dispatch inventorySearch go}})
    $rows=@(Get-InventoryRows4 $hw.Rows $filter $ui.DeviceQuery)
    Txt $p "$($rows.Count) of $($hw.Rows.Count) entries    /    Inventory export includes every collected row" 12 $dim
    $key=Get-MaintenanceKey4 (Get-Seat4 $name)
    foreach($row in $rows){
        Rule $p
        if ($row.Status -eq 'Vendor' -and (Get-MaintenanceLink4 $row.Name)){
            Pair $p $row.Name 'Vendor support' $muted
            Btn (Panel $p wrap) 'Copy official support link' service4 @{Key=$key;Action='Vendor';Vendor=$row.Name} tiny
            continue
        }
        $tone=if ($row.Status -like 'Error*'){$bad}elseif ($row.Status -in 'Installed','Up'){$good}else{Get-Tone $row.Status}
        Pair $p $row.Name $row.Status $tone
        Txt $p $row.Detail 13 $muted Normal '0,3,0,2'
        if ($ui.Server -and ($row.Name -in 'Display','Net','System','Media','HDC','SCSIAdapter','Unknown')){
            $hint=Get-DriverHint4 $row $Record
            if ($hint.Hardware){
                $r=Panel $p wrap '0,6,0,0'
                Btn $r 'Copy hardware ID' copyDevice $hint.Hardware tiny
                Btn $r 'Prepare driver ZIP' makeDriver $hint tiny
                if ($hint.RecoveryID){
                    $alternate=$hint.Clone();$alternate.Hardware=$hint.RecoveryID;$alternate.Recovery=$true
                    Btn $r 'Prepare recovery ZIP' makeDriver $alternate tiny
                }
            }
        }
    }
    if (!$rows.Count){Txt $p 'No matching entries.' 13 $muted Normal '0,12,0,0'}
}
function Request-DriverBuild4($Hint){
    if (!$ui.Server -or $ui.Demo -or (Busy4)){throw 'Use the live management server after pending checks finish.'}
    $inf=Select-PublicFile4 'Windows driver package|*.inf'
    if (!$inf){return}
    $dlg=[Windows.Window]::new()
    $dlg.Owner=$w;$dlg.Title='Prepare signed driver package';$dlg.Width=Get-DialogWidth4 635
    $dlg.WindowStartupLocation='CenterOwner';$dlg.SizeToContent='Height';$dlg.Background='#15121D';$dlg.Foreground=$white
    $dlg.MaxHeight=[Windows.SystemParameters]::WorkArea.Height-20
    foreach($key in $w.Resources.Keys){$dlg.Resources[$key]=$w.Resources[$key]}
    $scroll=[Windows.Controls.ScrollViewer]::new();$scroll.VerticalScrollBarVisibility='Auto'
    $p=Panel $null stack '23';$scroll.Content=$p;$dlg.Content=$scroll
    Txt $p 'Prepare driver ZIP' 21 $white SemiBold '0,0,0,9'
    Txt $p 'Use one extracted x64 INF with its original signed catalog and files. Confirm the exact model and Windows build. ZIP creation does not install a driver.' 13 $muted
    Txt $p ([IO.Path]::GetFileName($inf)) 13 $accent SemiBold '0,7,0,0'
    if ($Hint.Recovery){Txt $p 'Windows lists this alternate ID for a device missing its driver. Check the exact board and package before local recovery.' 13 $accent}
    $labels=[ordered]@{Hardware='Hardware ID listed by Windows and the INF';Provider='Provider in the signed INF';Build='Windows 11 build number';Source='Public vendor HTTPS address without query parameters'}
    $fields=@{}
    foreach($key in $labels.Keys){
        Txt $p $labels[$key] 13 $muted SemiBold '0,11,0,5'
        $inputBox=[Windows.Controls.TextBox]::new();$inputBox.MaxLength=240
        [Windows.Automation.AutomationProperties]::SetName($inputBox,$labels[$key])
        if ($Hint){$inputBox.Text=[string]$Hint[$key]}
        $fields[$key]=$inputBox;Put $p $inputBox
    }
    $feedback=Panel $p;Txt $feedback '' 13 $bad Normal '0,9,0,0'
    Add-DialogButtons4 $dlg $p 'Verify and save ZIP' $fields.Hardware {
        if ($fields.Build.Text.Trim() -cnotmatch '^[2-9][0-9]{4}\z' -or [int]$fields.Build.Text.Trim() -lt 22000 -or
            !$fields.Hardware.Text.Trim() -or !$fields.Provider.Text.Trim() -or !(Test-DriverOrigin4 $fields.Source.Text.Trim()) -or
            $fields.Source.Text.Trim() -ceq 'Windows Driver Store'){
            $feedback.Children[0].Text='Check all four fields. Use a public HTTPS source and a five-digit build.';return
        }
        $dlg.DialogResult=$true
    }
    if ($dlg.ShowDialog() -ne $true){return}
    $save=[Microsoft.Win32.SaveFileDialog]::new();$save.Filter='Driver package|*.zip';$save.FileName="Driver-$([IO.Path]::GetFileNameWithoutExtension($inf))-$(Get-Date -Format yyyyMMdd-HHmmss).zip"
    if ($save.ShowDialog($w) -ne $true){return}
    if (Test-Path -LiteralPath $save.FileName){throw 'Use a new ZIP filename outside the extracted driver folder.'}
    if (Busy4){throw 'Wait for the current refresh before creating a package.'}
    $options=@{Inf=$inf;Destination=$save.FileName}
    foreach($key in $labels.Keys){$options[$key]=$fields[$key].Text.Trim()}
    $options.Hardware=$options.Hardware.ToUpperInvariant()
    Run-Job4 DriverArchive $options
    Notice 'Validating the signed catalog, device ID and each package member.' $accent
}

function Initialize-InventoryPreview4 {
    if (!$ui.Demo){throw 'Use sample data in Preview only.'}
    $at=Get-Date
    foreach ($seat in $ui.Seats){
        $n=$seat.Host
        if (!$ui.Status[$n].Ok){continue}
        $key=Get-MaintenanceKey4 $seat
        $device='PCI\VEN_10DE&DEV_2782&SUBSYS_00000000'
        $net='PCI\VEN_10EC&DEV_8125&SUBSYS_00000000'
        $inventory=@(
            New-MaintenanceRow4 'Baseboard' Inventory 'Sample board   /   revision 1'
            New-MaintenanceRow4 'Operating system' Inventory 'Windows 11 Pro 10.0.26300   /   64-bit'
            New-MaintenanceRow4 'Hardware signature' Inventory ('A'*64)
            New-MaintenanceRow4 'Ethernet' Up '2.5 GbE   /   Up   /   2.5 Gbps'
            New-MaintenanceRow4 'Graphics output' Inventory 'GeForce RTX 4070 Ti SUPER   /   1920 x 1080 at 240 Hz'
            New-MaintenanceRow4 'Device faults' PASS 'Sample inventory with no device errors.'
            New-MaintenanceRow4 'NVIDIA App' Vendor 'Review in the official application.'
            New-MaintenanceRow4 'Display' Installed "GeForce RTX 4070 Ti SUPER   /   NVIDIA 32.0.15.0000   /   signed   /   $device"
            New-MaintenanceRow4 'Net' Installed "2.5 GbE Controller   /   Realtek 1125.21.903.2024   /   signed   /   $net"
            New-MaintenanceRow4 'SCSIAdapter' Installed 'Standard NVM Express Controller   /   Microsoft 10.0.26300.1   /   signed   /   PCI\VEN_0000&DEV_0000'
            New-MaintenanceRow4 'Cached driver' 'Recovery / review' (('B'*64)+"   /   $net   /   Realtek 1125.21.903.2024   /   Windows Driver Store")
        )
        $scan=@(
            New-MaintenanceRow4 Source Scanned 'Windows Update Agent   /   Sample inventory'
            New-MaintenanceRow4 Restart Clear 'No pending restart in this preview.'
            New-MaintenanceRow4 Definitions '00000000-0000-0000-0000-000000000001.2' 'Microsoft Defender security intelligence   /   Sample revision 2'
            New-MaintenanceRow4 Driver '00000000-0000-0000-0000-000000000002.3' "NVIDIA display driver 32.0.15.0100   /   rev 3   /   $device   /   Installed NVIDIA 32.0.15.0000"
            New-MaintenanceRow4 'Firmware / BIOS' 'Local review' 'Firmware is excluded from automatic installation.'
        )
        $ui.Servicing[$key]=@{
            Hardware=@{Ok=$true;At=$at;Rows=$inventory;Text='Sample hardware and driver inventory.'}
            ScanWindows=@{Ok=$true;At=$at;Rows=$scan;Text='2 available updates and 1 item for local review.'}
            Journal=@{Ok=$true;At=$at;Rows=@((New-MaintenanceRow4 'Station history' Clear 'No installation jobs in Preview.'));Text='Sample station journal.'}
        }
        $ui.Status[$n]|Add-Member -NotePropertyName FrameCapture -NotePropertyValue 'Ready' -Force
    }
}
