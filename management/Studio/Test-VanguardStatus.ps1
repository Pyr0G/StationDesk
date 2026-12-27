#Requires -Version 5.1
# Synthetic local and remote sensor snapshots. No real service or process queries.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Sensors.ps1"

function Get-StationDeskBuild4 {'Test'}
function Get-FrameState4 {'Not cached'}
function Test-Path {return $false}
function Get-StudioSteamSeat {return $null}
function Test-StudioGameFiles {return $true}
function Get-StudioVideo {}
function Read-StudioThermals {}
function Get-StudioImageMarker {'Test image'}
function Get-StudioTpmState {'2.0 ready'}
function Confirm-SecureBootUEFI {return $true}
function Get-StudioHardwareChecks {}
function Get-StudioPolicyChecks {}
function Get-StudioOperationsChecks {}
function Read-StudioSensorCsv {}
function Get-StudioFrames {}
function Get-Process($Name,$ErrorAction) {
    foreach ($p in 'RiotClientServices','vgtray',$fixture.App) {
        if ($p -and $p -in $Name) {[pscustomobject]@{ProcessName=$p;Id=6789}}
    }
}
function Get-CimInstance($ClassName,$Filter,$Property,$OperationTimeoutSec,$ErrorAction) {
    if ($ClassName -eq 'Win32_OperatingSystem') {return [pscustomobject]@{LastBootUpTime=(Get-Date).AddHours(-1)}}
    if ($OperationTimeoutSec -ne 3 -or $ErrorAction -ne 'Stop') {throw 'Expected bounded, fail-closed query'}
    switch ($ClassName) {
        Win32_SystemDriver {
            if ($Filter -ne "Name='vgk'" -or 'State' -notin $Property) {throw 'Check driver query'}
            return $fixture.Driver
        }
        Win32_Service {
            if ($Filter -ne "Name='vgc'" -or 'State' -notin $Property -or 'StartMode' -notin $Property -or 'ExitCode' -notin $Property) {throw 'Check service query'}
            return $fixture.Service
        }
        Win32_Process {
            $fixture.Queries++
            if ($Filter -ne "Name='VALORANT.exe' OR Name='VALORANT-Win64-Shipping.exe'" -or $Property -ne 'Name') {throw 'Check process query'}
            if ($fixture.Denied) {throw 'private provider error'}
            if ($fixture.Starting) {return [pscustomobject]@{Name=$fixture.Starting}}
        }
        default {throw 'Unexpected sensor query'}
    }
}
function Test-VanguardCase([string]$Label,[string]$Expected,[string]$Status,[scriptblock]$Arrange,[int]$Queries=0) {
    $fixture=@{
        Driver=[pscustomobject]@{State='Running';StartMode='System';ExitCode=0}
        Service=[pscustomobject]@{State='Stopped';StartMode='Manual';ExitCode=0}
        App='';Starting='';Denied=$false;Queries=0
    }
    & $Arrange
    $live=Get-StudioSensors
    $full=Get-StudioSensors -Diagnostics
    $checks=@($full.Diagnostics|Where-Object Name -eq 'Vanguard')
    if ($live.VanguardState -cne $Expected -or $full.VanguardState -cne $Expected -or
        $checks.Count -ne 1 -or $checks[0].Status -cne $Status -or
        $checks[0].Detail -cnotlike "$Expected.*" -or $fixture.Queries -ne 2*$Queries -or
        ($full|ConvertTo-Json -Depth 5) -match 'private provider error|6789|Win64-Shipping') {
        throw "FAIL $Label. Expected $Expected $Status, got $($live.VanguardState), $($full.VanguardState)."
    }
    "PASS $Label"
}
Test-VanguardCase 'Healthy idle station with tray icon' Standby PASS {} 1
Test-VanguardCase 'Healthy active game' Running PASS {$fixture.App='VALORANT-Win64-Shipping';$fixture.Service.State='Running'}
Test-VanguardCase 'Active game with stopped service' Stopped REVIEW {$fixture.App='VALORANT-Win64-Shipping'}
Test-VanguardCase 'Game started during the sample' Stopped REVIEW {$fixture.Starting='VALORANT-Win64-Shipping.exe'} 1
Test-VanguardCase 'Launcher bootstrap started' Stopped REVIEW {$fixture.Starting='VALORANT.exe'} 1
Test-VanguardCase 'Process lookup failed' Unknown REVIEW {$fixture.Denied=$true} 1
Test-VanguardCase 'Missing driver' Incomplete REVIEW {$fixture.Driver=$null}
Test-VanguardCase 'Missing service' Incomplete REVIEW {$fixture.Service=$null}
Test-VanguardCase 'Stopped driver' Stopped REVIEW {$fixture.Driver.State='Stopped'}
Test-VanguardCase 'Disabled service' Disabled REVIEW {$fixture.Service.StartMode='Disabled'}
Test-VanguardCase 'Disabled driver' Disabled REVIEW {$fixture.Driver.StartMode='Disabled'}
Test-VanguardCase 'Failed service' 'Service error' REVIEW {$fixture.Service.ExitCode=1}
Test-VanguardCase 'Failed driver' 'Service error' REVIEW {$fixture.Driver.ExitCode=1}
Test-VanguardCase 'Unknown service exit' Unknown REVIEW {$fixture.Service.ExitCode=$null}
Test-VanguardCase 'Unknown service mode' Unknown REVIEW {$fixture.Service.StartMode=$null}
Test-VanguardCase 'Service in transition' Unknown REVIEW {$fixture.Service.State='Start Pending'}
