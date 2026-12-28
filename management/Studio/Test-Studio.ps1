param([string]$Role='Server',[string]$RenderFolder,[string]$AppRoot=$PSScriptRoot)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationCore
[Windows.Media.RenderOptions]::ProcessRenderMode='SoftwareOnly'
. "$AppRoot\App.ps1" -Role $Role -Preview
function Check4($condition,$text){if(!$condition){throw $text}}
function Check-DeskPlacement4 {
    $cases=@(
        [Windows.Rect]::new(0,0,819.2,566.4),
        [Windows.Rect]::new(0,44,1366,724),
        [Windows.Rect]::new(-1092.25,8.5,1092.25,566.4),
        [Windows.Rect]::new(1919,-344,720,440),
        [Windows.Rect]::new(0,0,640,384))
    foreach ($area in $cases){
        $test=[Windows.Window]::new()
        $test.WindowStartupLocation='CenterScreen'
        $test.Width=1400;$test.Height=900
        Set-DeskBounds4 $test $area -Launch
        Check4 ($test.WindowState -eq 'Maximized' -and $test.WindowStartupLocation -eq 'Manual') "Bad compact startup $area"
        $test.WindowState='Normal'
        foreach ($action in 'Restore','Moved','Oversize'){
            if ($action -ne 'Restore'){
                $test.Left=$area.Left+96;$test.Top=$area.Top+96
                if ($action -eq 'Oversize'){$test.Width=1400;$test.Height=900}
                Set-DeskBounds4 $test $area
            }
            $box=[Windows.Rect]::new($test.Left,$test.Top,$test.Width,$test.Height)
            Check4 ($area.Contains($box) -and $box.Width -ge [math]::Min(720.0,[math]::Floor($area.Width)) -and
                    $box.Height -ge [math]::Min(440.0,[math]::Floor($area.Height))) "Off-screen $action $box on $area"
        }
    }
    $test=[Windows.Window]::new()
    $test.Width=1400;$test.Height=900;$test.WindowStartupLocation='CenterScreen'
    $area=[Windows.Rect]::new(0,0,1920,1040)
    Set-DeskBounds4 $test $area -Launch
    Check4 ($test.WindowState -eq 'Normal' -and $test.Width -eq 1400 -and $test.Height -eq 900 -and
            $test.WindowStartupLocation -eq 'CenterScreen') 'Changed ordinary window dimensions'
    $test.Left=245.5;$test.Top=80
    Set-DeskBounds4 $test $area
    Check4 ($test.Left -eq 245.5 -and $test.Top -eq 80) 'Unnecessary move on restore'
    $mapped=[Windows.Rect]::Transform([Windows.Rect]::new(0,0,1024,708),[Windows.Media.Matrix]::new(0.8,0,0,0.8,0,0))
    Check4 ([math]::Floor($mapped.Width) -eq 819 -and [math]::Floor($mapped.Height) -eq 566) 'Wrong work area conversion'
    foreach ($state in 'Maximized','Normal'){
        $w.WindowState=$state
        Update-Frame4
        $expected=if($state -eq 'Maximized'){'Restore'}else{'Maximize'}
        Check4 ($ui.MaxButton.ToolTip -ceq $expected -and
            [Windows.Automation.AutomationProperties]::GetName($ui.MaxButton) -ceq $expected) 'Missing window action label'
    }
    "PASS $Role normal restore bounds on five compact or offset displays and the original size on a large display."
}
Check-DeskPlacement4
function Check-DeskViewport4($page,$label) {
    $hostGrid=$ui.Viewport
    foreach ($case in @(@(819,566,$true),@(787,534,$false),@(720,440,$false),@(1092,566,$true),@(980,693,$false))) {
        $cw,$ch,$maximized=$case
        $name="$label $page in $cw x $ch"
        Check4 ($w.MinWidth -le $cw -and $w.MinHeight -le $ch) "Minimum dimensions obscure $name"
        Resize-Desk $cw $ch $maximized
        $hostGrid.Width=$cw;$hostGrid.Height=$ch
        $hostGrid.Measure([Windows.Size]::new($cw,$ch))
        $hostGrid.Arrange([Windows.Rect]::new(0,0,$cw,$ch))
        $hostGrid.UpdateLayout()
        $factor=$ui.Workspace.LayoutTransform.ScaleX
        $edge=if($maximized){6}else{-1}
        Check4 ($factor -gt 0 -and $factor -le 1 -and $factor -eq $ui.Workspace.LayoutTransform.ScaleY) "Invalid display scale for $name"
        Check4 ($ui.Scroll.ViewportHeight -gt 100 -and $ui.Scroll.ExtentWidth -le $ui.Scroll.ViewportWidth+2) "Scroll area clipped on $name"
        Check4 ($ui.RailScroll.ScrollableHeight -lt 2 -and $ui.Navigation.Children.Count -ge 7) "Navigation hidden on $name"
        $targets=@($ui.WindowButtons,$ui.Role,$ui.Heading,$ui.HeadButtons,$ui.Tools,$ui.Scroll,$ui.RailBottom,$ui.Notice)
        $targets+=@($ui.WindowButtons.Children)+@($ui.HeadButtons.Children)+@($ui.Navigation.Children)
        foreach($control in $targets){
            $r=$control.TransformToAncestor($hostGrid).TransformBounds([Windows.Rect]::new(0,0,$control.ActualWidth,$control.ActualHeight))
            Check4 ($r.Left -ge $edge -and $r.Top -ge $edge -and $r.Right -le $cw-$edge -and $r.Bottom -le $ch-$edge) "Off-screen $($control.Name) $r on $name"
        }
    }
    Resize-Desk 1400 900 $false
    Check4 ($ui.Workspace.LayoutTransform.ScaleX -eq 1 -and $ui.Cols -eq 5 -and !$ui.CompactRail) "Scale or navigation leaked out of $name"
}
function Snapshot($page,$width,$height,$label=$Role){
    Resize-Desk $width $height $false
    Dispatch page $page
    $content=$w.Content
    $content.Width=$width
    $content.Height=$height
    $content.Measure([Windows.Size]::new($width,$height))
    $content.Arrange([Windows.Rect]::new(0,0,$width,$height))
    $content.UpdateLayout()
    Check4 ($ui.Body.Children.Count -gt 0 -and $ui.Heading.Text -eq $page) "Empty $page"
    if ($width -eq 980) {
        Check-DeskViewport4 $page $label
        Resize-Desk $width $height $false
        $content.Measure([Windows.Size]::new($width,$height))
        $content.Arrange([Windows.Rect]::new(0,0,$width,$height))
        $content.UpdateLayout()
    }
    if($RenderFolder) {
        if ($width -eq 1400 -and $ui.Scroll.ScrollableHeight -gt 0){
            $height+=[int][Math]::Ceiling($ui.Scroll.ScrollableHeight)+4
            $content.Height=$height
            $content.Measure([Windows.Size]::new($width,$height))
            $content.Arrange([Windows.Rect]::new(0,0,$width,$height))
            $content.UpdateLayout()
        }
        $null=[IO.Directory]::CreateDirectory($RenderFolder)
        $bmp=[Windows.Media.Imaging.RenderTargetBitmap]::new($width,$height,96,96,[Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($content)
        $sample=[byte[]]::new(4)
        foreach ($x in 8,($width-8)){
            $bmp.CopyPixels([Windows.Int32Rect]::new($x,8,1,1),$sample,4,0)
            if ($sample[3] -eq 0){throw "WPF render surface unavailable for $page at $x."}
        }
        $enc=[Windows.Media.Imaging.PngBitmapEncoder]::new()
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $out=[IO.File]::Create("$RenderFolder\$label-$page-$width.png")
        try {$enc.Save($out)}finally{$out.Dispose()}
    }
}
foreach ($page in $ui.Pages){Snapshot $page 1400 900;Snapshot $page 980 693}
$guide=New-GuideWindow4 'README.md'
foreach ($name in $guideTitles4.Keys){
    $guide.Tag.Buttons[$name].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
    Check4 ($guide.Tag.File -ceq $name -and $guide.Tag.View.Document.Blocks.Count -gt 3) "Missing help for $name"
    $guide.Tag.Search.Text='no results for this impossible phrase'
    Check4 ($guide.Tag.View.Document.Blocks.Count -eq 2) 'Guide search returned unexpected paragraphs'
    $guide.Tag.Search.Text=''
}
$guide.Close()
'PASS all six offline guides, search and clear'
Dispatch page Games
foreach ($section in $gameViews4.Keys){
    if (!$ui.Server -and $section -eq 'Rehearsal'){continue}
    Dispatch gameView $section
    Check4 ($ui.GameView -eq $section) "Missing game section $section"
    if ($section -ne 'Play'){Snapshot Games 1400 900 "$Role-$section";Snapshot Games 980 693 "$Role-$section"}
}
Dispatch gameView Play
& {
    $row=@{Host='PC-01';SteamState='Account active';Flexible=$true;MapVersion='1798128000';MapHash=('A'*64)}
    foreach ($case in @(@('Matched','Event account'),@('Player account','Personal account'))) {
        $raw,$label=$case
        $row.Assignment=$raw
        Check4 ((Show-SteamSeat4 $row) -ceq $label) "$Role Steam account label for $raw"
        Check4 ($row.Assignment -ceq $raw -and (Test-ActiveSteamSeat4 $row)) "$Role label changed the Steam assignment or eligibility"
    }
    if ($ui.Server) {
        $pin=$ui.MapPin
        try {
            $ui.MapPin=@{Version=$row.MapVersion;Hash=('B'*64)}
            Check4 ((Show-SteamSeat4 $row) -ceq 'Stale list') 'A stale Steam list must take precedence over the account label'
        } finally {$ui.MapPin=$pin}
    }
    $row.Flexible=$false
    $row.Assignment='Unassigned'
    Check4 ((Show-SteamSeat4 $row) -ceq 'Player sign-in') "$Role unassigned Steam seat"
    "PASS $Role Steam account labels and eligibility"
}
$originalSeats=$ui.Selected -join ','
Dispatch steamChoice Open
if($ui.Server){
    Check4 ($ui.ShowSteamPlan -and !$ui.PlayerSeats -and $ui.FlexibleSeats.Count -eq 10) 'Flexible by default'
    Check-DeskViewport4 Games 'Default Flexible assignments'
    Dispatch steamChoice Flexible-PC-07
    Check4 ($ui.FlexibleSeats.Count -eq 9 -and 'PC-07' -notin $ui.FlexibleSeats) 'One strict seat'
    Dispatch distribute FlexibleSignIn
    Check4 ($ui.Notice.Text -like '*Live actions and exports are disabled*' -and !$ui.MapPin) 'Flexible preview must stay isolated'
    Dispatch steamChoice Strict
    Check4 (!$ui.PlayerSeats -and !$ui.FlexibleSeats) 'All strict'
    Dispatch steamChoice PC-07
    Dispatch steamChoice PC-02
    Dispatch steamChoice PC-11
    Dispatch steamChoice pc-03
    Check4 (($ui.PlayerSeats -join ',') -ceq 'PC-02,PC-07') 'Per-PC plan'
    Check-DeskViewport4 Games 'Mixed steam assignments'
    Dispatch distribute MixedSignIn
    Check4 ($ui.Notice.Text -like '*Live actions and exports are disabled*' -and !$ui.MapPin) 'Preview must not load a list'
    Dispatch steamChoice PC-02
    Dispatch steamChoice Close
    Dispatch steamChoice PC-03
    Check4 (!$ui.ShowSteamPlan -and ($ui.PlayerSeats -join ',') -ceq 'PC-07') 'Hidden draft'
    Dispatch steamChoice Open
    Dispatch steamChoice Reset
    Dispatch steamChoice Close
    Check4 (!$ui.PlayerSeats -and $ui.FlexibleSeats.Count -eq 10 -and !$ui.ShowSteamPlan -and $originalSeats -ceq ($ui.Selected -join ',')) 'Reset to Flexible without recipient edits'
} else {Check4 (!$ui.ShowSteamPlan -and !$ui.PlayerSeats) 'Only the Server has the by-PC draft'}
'PASS mixed seat draft, recipient separation and preview boundaries'
Dispatch page Servicing
foreach ($section in $serviceViews4.Keys){
    Dispatch serviceView $section
    Check4 ($ui.ServiceView -ceq $section) "Missing view $section"
    if ($section -ne 'Updates'){Snapshot Servicing 1400 900 "$Role-$section";Snapshot Servicing 980 693 "$Role-$section"}
}
Dispatch serviceView Inventory
Dispatch inventoryFilter Network
Check4 ($ui.DeviceFilter -eq 'Network') 'Network filter'
$ui.Fields.hwQuery.Text='10EC'
$ui.Fields.hwQuery.Select(1,2)
Render-Page -Refresh
Check4 ($ui.Fields.hwQuery.Text -ceq '10EC' -and $ui.Fields.hwQuery.SelectionStart -eq 1 -and $ui.Fields.hwQuery.SelectionLength -eq 2) 'Refresh lost a draft or caret'
Dispatch inventorySearch go
Check4 ($ui.DeviceQuery -eq '10EC' -and $ui.DeviceFilter -eq 'All') 'Hardware ID query'
Dispatch inventorySearch reset
Dispatch serviceView Updates
$ui.Navigation.Children[0].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
Check4 ($ui.Page -eq 'Overview') 'Navigation did not fire'
if ($ui.Server) {
    Dispatch group All
    Check4 ($ui.Selected.Count -eq 10) 'All'
    Dispatch details PC-05
    Check4 ($ui.Focus -ceq 'PC-05' -and $ui.Selected.Count -eq 10) 'Focus inside a group'
    Dispatch inspect PC-07
    Check4 ($ui.Focus -ceq 'PC-07' -and $ui.Selected.Count -eq 10 -and $ui.Page -eq 'Diagnostics') 'Alert inspection'
    Dispatch page Overview
    Dispatch group B;Dispatch seat PC-06
    Check4 ($ui.Selected.Count -eq 4) 'Selection'
    foreach ($case in @(@('PC-08','Offline'),@('PC-07','Review'),@('PC-01','Online'))) {Check4 ((Get-State $case[0]) -eq $case[1]) "Bad state $case"}
    Check4 ((Readiness PC-01) -eq 'PASS') 'Readiness of sample'
    $refused=$false
    try {Assert-Eligible @('PC-01') Restart}catch{$refused=$true}
    Check4 $refused 'Unprotected restart'
    $ui.Idle['PC-03']=$true;Assert-Eligible @('PC-03') Launch
    Dispatch group All;Dispatch protect
    Check4 (!$ui.Idle.Count) 'Guard'
    $ui.Seats+=@(foreach ($i in 11..15){[pscustomobject]@{Host="PC-$i";Group='Extra';Address="192.0.2.1$i"}})
    Dispatch page Overview;Dispatch group Extra
    Check4 ($ui.Selected.Count -eq 5) 'Reserve group'
    foreach($page in $ui.Pages){Dispatch page $page}
    Dispatch group All; Check4 ($ui.Selected.Count -eq 15) 'Fleet'
    $ui.Seats=@();$ui.Event=$null;Dispatch page Deployment
    Snapshot Deployment 1400 900 Create
    Snapshot Deployment 980 693 Create
    Check4 ($ui.Fields.ContainsKey('ip')) 'New event'
    Dispatch deploymentView StationNet
    Snapshot Deployment 1400 900 StationNet
    Snapshot Deployment 980 693 StationNet
    Check4 ($ui.NetworkDesk.Root.Parent -eq $ui.Body) 'Missing embedded StationNet'
    Dispatch deploymentView Event
} else {
    Dispatch rolePreview
    Check4 (!$ui.Admin) 'Client player preview'
    Dispatch page Servicing
    Check4 ($ui.Page -ne 'Servicing') 'No update page as player'
    foreach($page in $ui.Pages){if ($page -ne 'Servicing'){Snapshot $page 1400 900 User;Snapshot $page 980 693 User}}
    Dispatch page Games
    Dispatch gameView Rehearsal;Check4 ($ui.GameView -ne 'Rehearsal') 'No operator records on station'
    foreach ($section in 'Updates','Preset'){Dispatch gameView $section;Snapshot Games 1400 900 "User-$section";Snapshot Games 980 693 "User-$section"}
    Dispatch gameView Play
    $controls=@($ui.Body.Children | Where-Object {$_ -is [Windows.Controls.Border]} | ForEach-Object {$_.Child.Children})
    $riotTitle=@($controls | Where-Object {$_ -is [Windows.Controls.TextBlock] -and $_.Text -ceq 'Riot startup and approval'})
    Check4 ($riotTitle.Count -eq 1 -and $riotTitle[0].Foreground -and $riotTitle[0].Foreground.Opacity -gt 0) 'Riot setup heading is visible'
    $buttons=@($controls | Where-Object {$_ -is [Windows.Controls.WrapPanel]} | ForEach-Object {$_.Children})
    foreach ($action in 'PrepareRiot','UndoRiot'){
        Check4 (@($buttons | Where-Object {$_.Tag.Key -ceq 'local' -and $_.Tag.Data -ceq $action}).Count -eq 1) "Local $action button"
        Dispatch local $action
        Check4 ($ui.Notice.Text -like '*Live actions and exports are disabled*' -and !$ui.Jobs.Count) "Isolate $action in preview"
    }
    Dispatch rolePreview;Dispatch page Deployment;Dispatch previewSetup
    Check4 (!$ui.Local.Enrolled -and $ui.Adapters.Count) 'Client enrollment preview'
    Snapshot Deployment 1400 900 Enroll
    Snapshot Deployment 980 693 Enroll
    $ui.Local=$null;Dispatch page Deployment
}
Dispatch send Launch
Dispatch local Initialize
Dispatch setup Create
Dispatch readiness
Check4 ($ui.Jobs.Count -eq 0) 'Preview must be isolated'
"PASS $Role window buttons, navigation and actions at 819 x 566, 720 x 440, 1092 x 566 and 980 x 693"
"PASS $Role pages, states, selection and isolated preview"
