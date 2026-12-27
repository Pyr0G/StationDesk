#Requires -Version 5.1
# Only hidden preview windows. Route the keys through each modal's own WPF scope.
param([ValidateSet('Server','Client')][string]$Role='Server',[string]$AppRoot=$PSScriptRoot)
$ErrorActionPreference='Stop'
. "$AppRoot\App.ps1" -Role $Role -Preview
[void][Windows.Interop.WindowInteropHelper]::new($w).EnsureHandle()
$originalButtons=(Get-Command Add-DialogButtons4).ScriptBlock
$probe=@{Saves=0}
function Require-Dialog4($ok,$reason){if (!$ok){throw $reason}}
function Get-DialogContent4($node){
    $node
    foreach($child in [Windows.LogicalTreeHelper]::GetChildren($node)){
        if ($child -is [Windows.DependencyObject]){Get-DialogContent4 $child}
    }
}
function Add-DialogButtons4($Dialog,$Parent,[string]$Label='Confirm',$InitialFocus=$null,[scriptblock]$Submit=$null){
    & $originalButtons @PSBoundParameters
    $Dialog.ShowInTaskbar=$false;$Dialog.Opacity=0
    $probe.Window=$Dialog
    [void]$Dialog.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle,[Action]{
        $modal=$probe.Window
        try {
            $scope=[Windows.PresentationSource]::FromVisual($modal)
            $controls=@(Get-DialogContent4 $modal)
            $editable=@($controls | Where-Object {$_ -is [Windows.Controls.TextBox] -and !$_.IsReadOnly})
            $buttons=@($controls | Where-Object {$_ -is [Windows.Controls.Button]})
            $focus=[Windows.Input.FocusManager]::GetFocusedElement($modal)
            Require-Dialog4 (@($buttons | Where-Object IsDefault).Count -eq 1 -and @($buttons | Where-Object IsCancel).Count -eq 1) 'Dialog keys'
            Require-Dialog4 ($editable.Count -eq $probe.Fields) 'Unexpected number of inputs'
            if (!$editable.Count){
                Require-Dialog4 ($focus.IsDefault -and ($controls.Text -join ' ') -like '*PC-01*') 'Missing default or action target'
            } else {
                Require-Dialog4 ($focus -eq $editable[0]) 'First field did not receive focus'
            }
            if ($probe.Mode -eq 'Game'){
                $editable[0].Text='120';$editable[1].Text='3'
                [void]$editable[1].Focus()
            }
            if ($probe.Mode -ne 'Cancel'){
                [void][Windows.Input.AccessKeyManager]::ProcessKey($scope,[string][char]13,$false)
                if ($probe.Mode -eq 'Invalid'){
                    Require-Dialog4 ($modal.IsVisible -and ($controls.Text -join ' ') -like '*Check all four fields*') 'Enter bypassed driver validation'
                }
            }
            if ($probe.Mode -in 'Cancel','Invalid'){
                [void][Windows.Input.AccessKeyManager]::ProcessKey($scope,[string][char]27,$false)
            }
            Require-Dialog4 (!$modal.IsVisible) 'The requested key did not close the dialog'
        }catch{$probe.Error=$_}finally{if ($modal.IsVisible){$modal.Close()}}
    })
}
function Check-Result4($approved) {
    if ($probe.Error){throw $probe.Error}
    Require-Dialog4 ($approved -eq ($probe.Mode -eq 'Accept')) 'Unexpected approval result'
}
try {
    $probe.Fields=0
    foreach($mode in 'Accept','Cancel'){
        $probe.Mode=$mode
        Check-Result4 (CheckPrompt 'SSH / PC-01' 'Review the fingerprint.')
        Check-Result4 (Confirm-Distribution4 @{Action='CacheDriver';Names=@('PC-01')} 'Review the ZIP.' 'Package details')
    }
    function Busy4 {return $false}
    function Select-PublicFile4 {return 'sample.inf'}
    function Get-GameContext4 {return @{Seat='PC-01';Title='CS2';Build='123';State='Ready'}}
    function Render-Page {}
    function Add-GameEvidence4($ctx,$step,$result,$method,$data,$minutes){
        Require-Dialog4 ($data -ceq '120' -and $minutes -ceq '3') 'Form data changed'
        $probe.Saves++
    }
    $probe.Mode='Game';$probe.Fields=2
    Show-GameReview4 @{Seat='PC-01';Title='CS2'}
    if ($probe.Error){throw $probe.Error}
    Require-Dialog4 ($probe.Saves -eq 1) 'Expected exactly one save'
    if ($ui.Server){
        $probe.Mode='Invalid';$probe.Fields=4;$ui.Demo=$false
        Request-DriverBuild4 @{}
        if ($probe.Error){throw $probe.Error}
    }
    "PASS $Role warning, distribution, Enter, Escape and form handling"
}finally{$w.Close()}
