#Requires -Version 5.1
# Launch only the verified interactive preview and address only the window owned by its child.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Release,
      [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}\z')][string]$ReceiptSHA256,
      [Parameter(Mandatory)][ValidateSet('Server','Client')][string]$Role)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$verified=@(& "$root\tools\Test-StudioRelease.ps1" -Release $Release -ReceiptSHA256 $ReceiptSHA256)
if ($verified.Count -ne 2){throw 'Release verification did not finish.'}
$folder=(Resolve-Path -LiteralPath "$Release\$Role").Path
$launcher="$folder\StationDesk.$Role.exe"
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$element=[Windows.Automation.AutomationElement]
function Find-Descendant4($Parent,[string]$Id,[string]$Name,[switch]$Button){
    $criteria=@()
    if ($Id){$criteria+=[Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty,$Id)}
    if ($Name){$criteria+=[Windows.Automation.PropertyCondition]::new($element::NameProperty,$Name)}
    if ($Button){$criteria+=[Windows.Automation.PropertyCondition]::new($element::ControlTypeProperty,[Windows.Automation.ControlType]::Button)}
    if (!$criteria.Count){throw 'Missing UI Automation selector.'}
    $match=if($criteria.Count -eq 1){$criteria[0]}else{[Windows.Automation.AndCondition]::new([Windows.Automation.Condition[]]$criteria)}
    $Parent.FindFirst([Windows.Automation.TreeScope]::Descendants,$match)
}
function Wait-Element4([scriptblock]$Query,[string]$Description,[int]$Seconds=8){
    $until=[datetime]::UtcNow.AddSeconds($Seconds)
    do{
        if ($app.HasExited){throw "Preview exited before $Description. Check Windows application approval."}
        $found=& $Query
        if ($found){return $found}
        Start-Sleep -Milliseconds 150
    }while([datetime]::UtcNow -lt $until)
    throw "Preview did not expose $Description in this desktop session."
}
function Press-Preview4($Window,[string]$Label){
    $btn=Wait-Element4 {Find-Descendant4 $Window '' $Label -Button} $Label
    $btn.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
$app=Start-Process -FilePath $launcher -ArgumentList '--preview' -WorkingDirectory $folder -PassThru -WindowStyle Hidden
$child=$null;$dialog=$null
try{
    $ps=Wait-Element4 {
        $items=@(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($app.Id) AND Name='powershell.exe'" |
            Where-Object {$_.CommandLine.Contains("$folder\Studio\App.ps1") -and $_.CommandLine.EndsWith("-Role $Role -Preview")})
        if ($items.Count -eq 1){$items[0]}
    } 'the isolated preview worker' 15
    $child=Get-Process -Id $ps.ProcessId
    $value=Wait-Element4 {$child.Refresh();if ($child.MainWindowHandle -ne [IntPtr]::Zero){$child.MainWindowHandle}} 'a WPF window' 22
    $window=$element::FromHandle($value)
    if ($window.Current.ProcessId -ne $child.Id -or $window.Current.Name -notlike 'StationDesk*'){throw 'Unexpected window owner.'}
    $code=(Get-FileHash -LiteralPath "$folder\SHA256SUMS.txt").Hash.Substring(0,12)
    if (!$window.Current.Name.EndsWith($code)){throw 'The preview must identify its package.'}
    $null=Wait-Element4 {Find-Descendant4 $window PreviewMark PREVIEW} 'the preview marker'
    "PASS $Role launcher, WPF window and preview marker"
    foreach ($page in 'Overview','Games','Monitoring','Diagnostics','Deployment','Activity','Management','Servicing'){
        Press-Preview4 $window $page
        $null=Wait-Element4 {Find-Descendant4 $window Heading $page} "$page heading"
    }
    "PASS $Role navigation using actual buttons"
    Press-Preview4 $window 'Help   F1'
    $dialog=Wait-Element4 {
        $dlg=Find-Descendant4 $window '' 'StationDesk   /   Offline help'
        if ($dlg -and $dlg.Current.ProcessId -eq $child.Id){$dlg}
    } 'offline help'
    foreach ($title in 'Quick start','Games','Sensors','Servicing','Connections','Install and repair'){Press-Preview4 $dialog $title}
    $dialog.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
    $dialog=$null
    "PASS $Role opened native offline help and all six topics"
} finally {
    if ($dialog){try{$dialog.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()}catch{}}
    if ($child -and !$child.HasExited){
        $child.Refresh()
        if ($child.MainWindowTitle -like 'StationDesk*'){$null=$child.CloseMainWindow()}
    }
    if (!$app.WaitForExit(8000)){Write-Warning 'Close the isolated preview manually if its window is still visible.'}
}
if (!$app.HasExited -or $app.ExitCode -ne 0){throw 'Preview did not exit cleanly.'}
"PASS $Role preview closed with exit code zero"
