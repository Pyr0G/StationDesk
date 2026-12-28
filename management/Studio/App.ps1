#Requires -Version 5.1
param([ValidateSet('Server','Client')][string]$Role='Server',[switch]$Preview)
$ErrorActionPreference='Stop'
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA' -or ![Environment]::Is64BitProcess){throw 'Use 64-bit Windows PowerShell in STA mode.'}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Windows.Forms
foreach ($part in 'Widgets','Guide','ChromePolicy','Model','Operations','Maintenance','Games','GameDesk','Sensors','Desktop','Publishing','ServiceDesk','Drivers','Inventory','Pages','Deployment','Controller','Commands'){. "$PSScriptRoot\$part.ps1"}
if ($Role -eq 'Server') {
    . "$PSScriptRoot\NetworkRunner.ps1"
    . "$PSScriptRoot\NetworkKit.ps1"
    . "$PSScriptRoot\NetworkUsb.ps1"
    . "$PSScriptRoot\NetworkDeployment.ps1"
}
$w=[Windows.Markup.XamlReader]::Parse([io.file]::ReadAllText("$PSScriptRoot\Shell.xaml"))
$isElevated=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$ui=@{
    Server=($Role -eq 'Server');Demo=[bool]$Preview;Admin=($isElevated -or [bool]$Preview);Page='Overview'
    Pages=@('Overview','Management','Games','Monitoring','Diagnostics','Servicing','Deployment','Activity')
    DeploymentView='Event'
    Ledger=@();GameView='Play';PlayerSeats=@();ShowSteamPlan=$false;GameAt=@{};GameLedger=@();ServiceView='Updates';DeviceFilter='Overview';DeviceQuery=''
    FlexibleSeats=@(if ($Role -eq 'Server'){Get-DefaultFlexibleSeats4})
    Cols=5;Selected=@();Focus='';Inspect='';Status=@{};Times=@{};Reports=@{};History=@{};Files=@{};Warnings=@{};UpdateAt=@{}
    Outcomes=@{};Approvals=[hashtable]::Synchronized(@{});Batch=@()
    Infos=@{};Idle=@{};Servicing=@{};ExpiredService=@{};Fields=@{};SuccessAt=@{};Log=@();Jobs=[Collections.Generic.List[object]]::new()
    Seats=@();Candidates=@();RouteTime=Get-Date;Last=Get-Date;Auto=$true;Draft='';Lock=$false;Dirty=$false
}
foreach ($name in 'Viewport','Workspace','RailHeader','RailScroll','Role','Mark','PreviewMark','WindowButtons','RailWidth','RailTitle','Navigation','RailBottom','Outer','HeadButtons','Heading','Subheading','Tools','Scroll','Body','Clock','Notice') {
    $ui[$name]=$w.FindName($name)
    if(!$ui[$name]){throw "Missing interface element $name"}
}
$ui.Mark.Source=[Windows.Media.Imaging.BitmapImage]::new([uri]"$PSScriptRoot\Mark.png")
$w.Icon=[Windows.Media.Imaging.BitmapFrame]::Create([uri]"$PSScriptRoot\StationDesk.ico")
$ui.Role.Text=if($ui.Server){'Management server'}else{'Station client'}
$ui.Build=Get-StationDeskBuild4 $Role
if ($ui.Server -and !$ui.Build) {
    # A launcher can inherit a module path without Get-FileHash. Keep the same
    # file and path checks when deriving the Server identity via .NET.
    $appBase=[IO.Directory]::GetParent($PSScriptRoot).FullName
    $appList="$appBase\SHA256SUMS.txt"
    if ((Test-StudioSensorPath "$appBase\StationDesk.Server.exe" -BuildInput) -and
        (Test-StudioSensorPath $appList -BuildInput) -and [IO.FileInfo]::new($appList).Length -le 1048576) {
        $ui.Build=Get-NetworkDigest4 $appList
    }
}
$ui.Role.ToolTip=if ($ui.Build){"$Role package SHA-256`n$($ui.Build)"}else{"StationDesk 4.1    /    $Role"}
$w.Title="StationDesk   /   $($ui.Role.Text)   /   4.1"
if ($ui.Build){$w.Title+='   /   '+$ui.Build.Substring(0,12)}
$ui.RailTitle.Text=if($ui.Server){'Dashboard'}else{'Station client'}
$help=CommandButton 'Help   F1' quickGuide $null ghost
$help.ToolTip='Offline guides';$help.Padding='12,7';$help.Margin='0,0,10,2'
Put $ui.WindowButtons $help
$w.Add_PreviewKeyDown({
    param($source,$evt)
    if ($evt.Key -eq 'F1'){$evt.Handled=$true;Dispatch quickGuide}
})
foreach($entry in @(@('minimize',0xE921),@('maximize',0xE922),@('close',0xE8BB))){
    $b=CommandButton ([string][char]$entry[1]) $entry[0] $null ghost
    $b.ToolTip=$entry[0];$b.FontFamily='Segoe MDL2 Assets';$b.FontSize=12;$b.Padding='13,8';$b.Margin='1,0,1,2'
    [Windows.Automation.AutomationProperties]::SetName($b,$entry[0])
    if ($entry[0] -eq 'maximize'){$ui.MaxButton=$b}
    Put $ui.WindowButtons $b
}
# Windows remembers the original (normal) bounds even when the first frame is maximized.
# Size that rectangle before ShowDialog and recheck the active display on Restore.
function Set-DeskBounds4([Windows.Window]$Window,[Windows.Rect]$Area,[switch]$Launch){
    if ($Area.IsEmpty -or $Area.Width -lt 100 -or $Area.Height -lt 100){return}
    if ($Window.WindowState -ne 'Normal'){return}
    $left=[math]::Ceiling($Area.Left);$top=[math]::Ceiling($Area.Top)
    $width=[math]::Floor($Area.Right)-$left
    $height=[math]::Floor($Area.Bottom)-$top
    $Window.MinWidth=[math]::Min(720.0,$width)
    $Window.MinHeight=[math]::Min(440.0,$height)
    $large=($Window.Width -gt $width -or $Window.Height -gt $height)
    if ($Launch -and !$large){return}
    if ($large){
        $Window.Width=[math]::Max($Window.MinWidth,[math]::Min($Window.Width,$width-32.0))
        $Window.Height=[math]::Max($Window.MinHeight,[math]::Min($Window.Height,$height-32.0))
    }
    $x=$Window.Left;$y=$Window.Top
    if ($large -or [double]::IsNaN($x) -or [double]::IsNaN($y)){
        $x=$left+[math]::Floor(($width-$Window.Width)/2.0)
        $y=$top+[math]::Floor(($height-$Window.Height)/2.0)
    }
    $x=[math]::Min($left+$width-$Window.Width,[math]::Max($left,$x))
    $y=[math]::Min($top+$height-$Window.Height,[math]::Max($top,$y))
    if ($Launch){$Window.WindowStartupLocation='Manual'}
    if ($Window.Left -ne $x){$Window.Left=$x}
    if ($Window.Top -ne $y){$Window.Top=$y}
    if ($Launch){$Window.WindowState='Maximized'}
}
function Restore-DeskBounds4 {
    if (!$w.IsVisible -or $w.WindowState -ne 'Normal'){return}
    $src=[Windows.PresentationSource]::FromVisual($w)
    if (!$src -or !$src.CompositionTarget){return}
    $monitor=[Windows.Forms.Screen]::FromHandle($src.Handle)
    $area=$monitor.WorkingArea
    $device=[Windows.Rect]::new($area.Left,$area.Top,$area.Width,$area.Height)
    $logical=[Windows.Rect]::Transform($device,$src.CompositionTarget.TransformFromDevice)
    Set-DeskBounds4 $w $logical
}
function Update-Frame4 {
    $back=$w.WindowState -eq 'Maximized'
    $ui.MaxButton.Content=if ($back){[string][char]0xE923}else{[string][char]0xE922}
    $ui.MaxButton.ToolTip=if ($back){'Restore'}else{'Maximize'}
    [Windows.Automation.AutomationProperties]::SetName($ui.MaxButton,$ui.MaxButton.ToolTip)
}
function Update-Width([double]$width){
    $ui.Cols=if($width -ge 1230){5}elseif($width -ge 1070){4}else{3}
    $ui.RailWidth.Width=if ($width -lt 1130){'192'}else{'218'}
    $ui.Outer.Margin=if($width -lt 1130){'17,15,12,10'}else{'30,22,22,12'}
}
function Resize-Desk([double]$width=$ui.Viewport.ActualWidth,[double]$height=$ui.Viewport.ActualHeight,[bool]$maximized=($w.WindowState -eq 'Maximized')) {
    if($width -lt 100 -or $height -lt 100){return}
    # Work in WPF units. A 1024 x 768 display can have just 819 x 566 available
    # at 125% with the taskbar. The invisible frame also extends beyond the
    # desktop on a maximized WindowChrome window.
    $inset=if($maximized){[math]::Max(8.0,[Windows.SystemParameters]::ResizeFrameVerticalBorderWidth+4)}else{0.0}
    $wide=$width-2*$inset
    $high=$height-2*$inset
    $ratio=[math]::Min(1.0,[math]::Min($wide/980.0,$high/660.0))
    $ratio=[math]::Floor($ratio*1000)/1000.0
    $ui.Viewport.Padding=[Windows.Thickness]::new($inset)
    if ($ui.Workspace.LayoutTransform.ScaleX -ne $ratio){
        $ui.Workspace.LayoutTransform=[Windows.Media.ScaleTransform]::new($ratio,$ratio)
    }
    $chrome=[Windows.Shell.WindowChrome]::GetWindowChrome($w)
    $caption=$inset+44*$ratio
    if ($chrome.CaptionHeight -ne $caption){
        if($chrome.IsFrozen){
            $chrome=$chrome.Clone()
            [Windows.Shell.WindowChrome]::SetWindowChrome($w,$chrome)
        }
        $chrome.CaptionHeight=$caption
    }
    $before=$ui.Cols
    Update-Width ($wide/$ratio)
    $compact=($high/$ratio -lt 768)
    if ($ui.CompactRail -ne $compact){
        $ui.CompactRail=$compact
        $ui.RailHeader.Margin=if($compact){'10,0,0,14'}else{'10,0,0,26'}
        Set-RailSpacing4
    }
    if($ui.Cols -ne $before -and $ui.Page -in 'Overview','Monitoring'){Render-Page}
}
if($Preview) {
    $ui.PreviewMark.Text='PREVIEW'
    New-Demo
    Initialize-InventoryPreview4
    Notice 'Sample data only. No live connections or changes.' $accent
} elseif ($ui.Server) {
    if($isElevated){throw 'Start the dashboard as the standard event operator.'}
    Notice 'Reading the event roster...' -Reading Roster
} else {
    $n=[Environment]::MachineName
    if ($n -cnotmatch '^PC-(0[1-9]|1[0-5])$'){throw 'This client needs a deployed PC-01 through PC-15. Use Preview to explore the interface.'}
    if ($PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio'){throw 'Install the station client before live use.'}
    $ui.Seats=@([pscustomobject]@{Host=$n;Group='Local'});$ui.Focus=$n;$ui.Selected=@($n);$ui.PendingLocal=$true
    if ($ui.Admin){$ui.Ledger=@(Get-ServiceLedger4)}
    Notice 'Reading local station status...' -Reading Status
}
Render-Page $true
# Importing the UI initializes a desk for dispatcher tests. Only a direct launch starts polling.
if ($MyInvocation.InvocationName -eq '.'){return}
$timer=[Windows.Threading.DispatcherTimer]::new();$timer.Interval=[timespan]::FromMilliseconds(350)
$timer.Add_Tick({try{Tick-Studio}catch{Notice $_.Exception.Message $bad}})
$ui.Viewport.Add_SizeChanged({try{Resize-Desk}catch{Notice $_.Exception.Message $bad}})
$w.Add_StateChanged({
    try {
        Update-Frame4
        Resize-Desk
        if ($w.WindowState -eq 'Normal'){
            # Apply after Windows has finished writing the restored size and position.
            [void]$w.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Loaded,
                [Action]{try{Restore-DeskBounds4}catch{Notice $_.Exception.Message $bad}})
        }
    } catch {Notice $_.Exception.Message $bad}
})
$w.Add_ContentRendered({try{Restore-DeskBounds4}catch{Notice $_.Exception.Message $bad}})
$w.Add_Closing({
    param($sender,$eventArgs)
    if ($ui.Server -and $ui.NetworkDesk.Process) {
        $eventArgs.Cancel=$true
        Notice 'Sender active. Minimize Server to keep sending or use Deployment > StationNet > Stop sender.' $accent
        return
    }
    if(@($ui.Jobs|Where-Object {$_.Kind -notin 'Routes','Roster'}).Count){
        $ui.Auto=$false;$ui.ServiceUntil=$null;$ui.Queue=$null
        Stop-ChangedSelection4
        $eventArgs.Cancel=$true;Render-Header;Notice 'Refresh paused. Close any open terminals and let pending checks finish, then close again.' $accent
    }
})
Set-DeskBounds4 $w ([Windows.SystemParameters]::WorkArea) -Launch
Update-Frame4
try {
    if(!$Preview){
        $ui.Pool=[runspacefactory]::CreateRunspacePool(1,6)
        $ui.Pool.Open()
        if ($ui.Server){Read-Roster4}else{Read-Seats}
    }
    $timer.Start()
    [void]$w.ShowDialog()
} finally {
    $timer.Stop()
    foreach($job in $ui.Jobs.ToArray()){$null=$job.PS.BeginStop($null,$null)}
    if($ui.Pool){$null=$ui.Pool.BeginClose($null,$null)}
    if($ui.MonitorPool){$null=$ui.MonitorPool.BeginClose($null,$null)}
}
