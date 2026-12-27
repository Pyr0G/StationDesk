#Requires -Version 5.1
# Only GUID-named registry and log fixtures. Never touch either real Riot key.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\RiotSetup.ps1"
function Expect-Riot4($Check,[string]$Case) {if (!$Check) {throw "Riot test failed for $Case"}}
function Reject-Riot4([scriptblock]$Test,[string]$Reason) {
    try {$null=& $Test} catch {
        if ($_.Exception.Message -notlike "*$Reason*") {throw}
        return
    }
    throw "Riot test expected a refusal for $Reason"
}

$fixture='StationDesk.Riot.'+[Guid]::NewGuid().ToString('N')
$base=Join-Path ([IO.Path]::GetTempPath()) $fixture
$reg="Software\$fixture"
$hive=[Microsoft.Win32.Registry]::CurrentUser
if ($hive.OpenSubKey($reg) -or (Test-Path -LiteralPath $base)) {throw 'Fixture collision.'}
$box=$hive.CreateSubKey($reg)
$machine=$player=$key=$run=$systemRun=$com=$null
$path='SOFTWARE\Microsoft\Xbox\GamingApp\Extensions\Data\XPFFB9H1STN0JF'
$startup='SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
$command='"C:\Riot Games\Riot Client\RiotClientServices.exe" --launch-background-mode'
$record="$base\StationDesk-RiotSetup-v1.txt"
$folder="$base\Riot Games\Riot Client\Logs\Launcher"
$script:busy=$false
function Get-Process {param($Name,$ErrorAction) if ($script:busy){'RiotClientServices'}}
function Invoke-Example4([switch]$Undo) {Invoke-RiotRegistration4 $machine $player $base PC-02 -Undo:$Undo}
function Expect-RiotValues4([int]$State,[int]$Startup,[bool]$Saved){
    Expect-Riot4 ((Get-RiotState4 $key) -eq $State) 'expected DWORD'
    Expect-Riot4 ((Get-RiotStartup4 $run $command) -eq $Startup) 'expected User startup'
    Expect-Riot4 ([IO.File]::Exists($record) -eq $Saved) 'undo record'
    Expect-Riot4 ($run.GetValue('Steam') -ceq 'untouched' -and $systemRun.GetValue('Riot Vanguard') -ceq 'untouched') 'other launchers'
    Expect-Riot4 (!$player.OpenSubKey($path)) 'no player extension seeded'
}
try {
    $machine=$box.CreateSubKey('Machine')
    $player=$box.CreateSubKey('Player')
    $systemRun=$machine.CreateSubKey($startup)
    $systemRun.SetValue('Riot Vanguard','untouched')
    $run=$player.CreateSubKey($startup)
    $run.SetValue('Steam','untouched')
    $run.SetValue('RiotClient',$command)
    $com=$machine.CreateSubKey('SOFTWARE\Classes\CLSID\{05516190-a2c3-4596-9505-66d0e7913e44}\LocalServer32')
    $com.SetValue('',$command.Replace('\','/'))
    $null=[IO.Directory]::CreateDirectory($folder)
    Reject-Riot4 {Invoke-Example4} 'Missing or unfamiliar'
    Expect-Riot4 (!$machine.OpenSubKey($path)) 'no extension creation'
    $key=$machine.CreateSubKey($path)
    $key.SetValue('ExtensionType',0,'DWord')
    $key.SetValue('Name','XBGP RIOT')
    $key.SetValue('Version','1.1.2212036')
    $key.SetValue('State',3,'DWord')

    $evidence="000000.233| ALWAYS| No XBGP registry key found, writing key.`r`n000002.441| ERROR| InstallRemotingServer: Failed elevating installer agent: OS error 1223"
    [IO.File]::WriteAllText("$folder\one.log",$evidence)
    [IO.File]::SetCreationTimeUtc("$folder\one.log",[DateTime]::UtcNow.AddMinutes(-4))
    Reject-Riot4 {Invoke-Example4} 'No matching repeat'
    [IO.File]::WriteAllText("$folder\two.txt",$evidence.Replace('Failed elevating','Successfully elevated'))
    [IO.File]::SetCreationTimeUtc("$folder\two.txt",[DateTime]::UtcNow.AddMinutes(-2))
    [IO.File]::SetCreationTimeUtc("$folder\one.log",[DateTime]::UtcNow.AddDays(-8))
    Reject-Riot4 {Invoke-Example4} 'No matching repeat'
    [IO.File]::SetCreationTimeUtc("$folder\one.log",[DateTime]::UtcNow.AddMinutes(-4))
    [IO.File]::WriteAllText("$folder\three.log",'No elevation attempt')
    Reject-Riot4 {Invoke-Example4} 'No matching repeat'
    [IO.File]::Delete("$folder\three.log")
    $script:busy=$true
    Reject-Riot4 {Invoke-Example4} 'Exit Riot Client'
    $script:busy=$false
    $key.SetValue('State',2,'DWord')
    Reject-Riot4 {Invoke-Example4} 'Unrecognized'
    $key.SetValue('State','3','String')
    Reject-Riot4 {Invoke-Example4} 'unfamiliar'
    $key.SetValue('State',3,'DWord')
    $key.SetValue('Name','other app')
    Reject-Riot4 {Invoke-Example4} 'unfamiliar'
    $key.SetValue('Name','XBGP RIOT')
    $key.SetValue('ExtensionType',1,'DWord')
    Reject-Riot4 {Invoke-Example4} 'unfamiliar'
    $key.SetValue('ExtensionType',0,'DWord')
    $key.SetValue('Version','other')
    Reject-Riot4 {Invoke-Example4} 'unfamiliar'
    $key.SetValue('Version','1.1.2212036')
    $run.SetValue('RiotClient',$command+' --unknown')
    Reject-Riot4 {Invoke-Example4} 'Unexpected Riot startup'
    $run.SetValue('RiotClient',$command,'ExpandString')
    Reject-Riot4 {Invoke-Example4} 'Unexpected Riot startup'
    $run.SetValue('RiotClient',$command,'String')
    $com.SetValue('','unexpected')
    Reject-Riot4 {Invoke-Example4} 'does not point'
    $com.SetValue('',$command)
    $systemRun.SetValue('RiotClient',$command)
    Reject-Riot4 {Invoke-Example4} 'machine-wide'
    $systemRun.DeleteValue('RiotClient')
    $player.CreateSubKey($path).Dispose()
    Reject-Riot4 {Invoke-Example4} 'player Xbox'
    $player.DeleteSubKey($path)
    Expect-RiotValues4 3 1 $false

    $null=Invoke-Example4
    Expect-RiotValues4 1 0 $true
    Expect-Riot4 ((Invoke-Example4) -like '*already*') 'repeat no-op'
    Reject-Riot4 {Invoke-RiotRegistration4 $machine $player $base PC-03 -Undo} 'Invalid Riot undo'
    $run.SetValue('RiotClient',$command)
    Reject-Riot4 {Invoke-Example4 -Undo} 'changed after'
    $run.DeleteValue('RiotClient')
    $key.SetValue('State',3,'DWord')
    Reject-Riot4 {Invoke-Example4 -Undo} 'changed after'
    $key.SetValue('State',1,'DWord')
    $null=Invoke-Example4 -Undo
    Expect-RiotValues4 3 1 $false

    $run.DeleteValue('RiotClient')
    $null=Invoke-Example4
    Expect-RiotValues4 1 0 $true
    $null=Invoke-Example4 -Undo
    Expect-RiotValues4 3 0 $false
    $key.SetValue('State',1,'DWord')
    $null=Invoke-Example4
    Expect-RiotValues4 1 0 $false
    Reject-Riot4 {Invoke-Example4 -Undo} 'No Riot setup'
    $run.SetValue('RiotClient',$command)
    $null=Invoke-Example4
    Expect-RiotValues4 1 0 $true
    $null=Invoke-Example4 -Undo
    Expect-RiotValues4 1 1 $false

    # A non-writable startup key fails after the DWORD change. Roll it back.
    $key.SetValue('State',3,'DWord')
    $locked=[pscustomobject]@{Parent=$player}
    $locked|Add-Member ScriptMethod OpenSubKey {param($Path,$Write) $this.Parent.OpenSubKey($Path,$false)}
    $failed=$false
    try {Invoke-RiotRegistration4 $machine $locked $base PC-02} catch {$failed=$true}
    Expect-Riot4 $failed 'write refused'
    Expect-RiotValues4 3 1 $false
    [IO.File]::WriteAllText($record,'arbitrary startup command')
    Reject-Riot4 {Invoke-Example4 -Undo} 'Invalid Riot undo'
    Expect-RiotValues4 3 1 $true
    'PASS Riot setup, scoped startup, log evidence, registration guards, idempotency, write failure, undo and drift'
} finally {
    foreach ($item in $com,$run,$systemRun,$key,$player,$machine) {if ($item) {$item.Dispose()}}
    if ($fixture -cnotmatch '^StationDesk\.Riot\.[a-f0-9]{32}\z' -or
        $box.Name -ine "HKEY_CURRENT_USER\Software\$fixture" -or $reg -cne "Software\$fixture") {throw 'Unexpected test registry path.'}
    $box.Dispose()
    $hive.DeleteSubKeyTree($reg,$false)
    if (Test-Path -LiteralPath $base) {
        $resolved=(Resolve-Path -LiteralPath $base).Path
        if ($resolved -ine ([IO.Path]::Combine([IO.Path]::GetTempPath(),$fixture)) -or
            ([IO.File]::GetAttributes($resolved) -band [IO.FileAttributes]::ReparsePoint)) {throw 'Unexpected test folder.'}
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
