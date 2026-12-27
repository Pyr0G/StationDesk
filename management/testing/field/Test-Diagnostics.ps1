#Requires -Version 5.1
# Synthetic station only. Intercept every OS query before evaluating the report.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\..\Field\Diagnostics.ps1"
function Expect([bool]$Pass,[string]$Label) {if (!$Pass) {throw "FAIL $Label"}; "PASS $Label"}
function Reject([scriptblock]$Probe,[string]$Text) {
    try {$null=& $Probe} catch {
        if (!$_.Exception.Message.Contains($Text)) {throw}
        "PASS rejected $Text"
        return
    }
    throw "Accepted unexpected $Text"
}
$mock=Join-Path $PSScriptRoot ('diagnostic-'+[guid]::NewGuid().ToString('N'))
$exe=Join-Path $mock 'game.exe'
$pack=Join-Path $mock 'Paks\test.pak'
try {
    $null=[IO.Directory]::CreateDirectory((Split-Path -Parent $pack))
    [IO.File]::WriteAllText($exe,'fixture')
    Expect (Test-FieldDiagnosticFiles $mock 'game.exe') 'launcher marker'
    Expect (!(Test-FieldDiagnosticFiles $mock 'game.exe' 'Paks')) 'empty game directory'
    [IO.File]::WriteAllText($pack,'')
    Expect (!(Test-FieldDiagnosticFiles $mock 'game.exe' 'Paks')) 'empty data file'
    [IO.File]::WriteAllText($pack,'fixture')
    Expect (Test-FieldDiagnosticFiles $mock 'game.exe' 'Paks') 'nonempty local content'
} finally {
    [IO.File]::Delete($pack)
    [IO.File]::Delete($exe)
    [IO.Directory]::Delete((Split-Path -Parent $pack))
    [IO.Directory]::Delete($mock)
}
$f=@{Issues=$false; Broken=$false; CpuQueries=0}
function Assert-FieldConsole($Seat) {if ($Seat -cne 'PC-01') {throw 'Expected PC-01'}}
function Get-CimInstance($ClassName,$Filter,$Namespace,$Property) {
    switch ($ClassName) {
        Win32_Processor {$f.CpuQueries++; [pscustomobject]@{Name='Example CPU'}}
        Win32_ComputerSystem {[pscustomobject]@{TotalPhysicalMemory=32GB}}
        Win32_VideoController {
            if ($f.Broken) {throw 'private provider error'}
            [pscustomobject]@{Name='Example GPU';DriverVersion='1.0';CurrentHorizontalResolution=1920;CurrentVerticalResolution=1080
                CurrentRefreshRate=if ($f.Issues) {60} else {240}}
        }
        Win32_PnPEntity {
            if ($Filter -ne 'Present = TRUE AND ConfigManagerErrorCode <> 0') {throw 'Expected present problem devices'}
            if ($f.Issues) {
                foreach ($device in 1..5) {[pscustomobject]@{Name="PCI $device";ConfigManagerErrorCode=28}}
            }
        }
        Win32_Tpm {[pscustomobject]@{SpecVersion=if ($f.Issues) {'1.2, 1, 0'} else {'2.0, 0, 1.59'}}}
        Win32_SystemDriver {if ($Filter -eq "Name='vgk'") {[pscustomobject]@{State='Running'}}}
        Win32_Service {if ($Filter -eq "Name='vgc'" -and !$f.Issues) {[pscustomobject]@{State='Running'}}}
        default {throw 'Unexpected query'}
    }
}
function Get-FieldAdapters {
    if (!$f.Issues) {[pscustomobject]@{Alias='Ethernet';Label='Ethernet 10.77.1.15';Mac='02-00-00-00-00-01'}}
}
function Get-NetAdapter([switch]$Physical) {
    if ($Physical) {[pscustomobject]@{Name='Ethernet';Status='Up';MacAddress='02-00-00-00-00-01';LinkSpeed='2.5 Gbps'}}
}
function Get-Volume($DriveLetter) {
    if ($DriveLetter -eq 'C') {[pscustomobject]@{HealthStatus='Healthy';Size=1000GB;SizeRemaining=if ($f.Issues) {50GB} else {800GB}}}
}
function Confirm-SecureBootUEFI {return !$f.Issues}
function Get-Tpm {[pscustomobject]@{TpmPresent=$true;TpmReady=$true}}
function Test-FieldDiagnosticFiles($Root,$Exe,$Paks) {
    if ($Root -notlike 'C:\*' -or $Exe -notlike '*.exe') {throw 'Unexpected application path'}
    if ($Root -like '*Portal*' -and !$Root.EndsWith('Win32')) {return $false}
    return !($Paks -and $f.Issues)
}
$previous=$env:SESSIONNAME
try {
    $env:SESSIONNAME='Console'
    Reject {Get-FieldDiagnostics PC-02} 'Expected PC-01'
    $env:SESSIONNAME='RDP-Tcp#1'
    Reject {Get-FieldDiagnostics PC-01} 'physical station'
    Expect (!$f.CpuQueries) 'station checks precede diagnostics'
    $env:SESSIONNAME='Console'
    $good=@(Get-FieldDiagnostics -Seat PC-01)
    Expect ($good.Count -eq 14 -and @($good | Where-Object Status -ne 'PASS').Count -eq 0) 'complete clean fixture'
    Expect (($good | Where-Object Check -eq Ethernet).Detail -like '*2.5 Gbps*') 'wired link detail'
    Expect (($good | Where-Object Check -eq 'Graphics and refresh').Detail -like '*240 Hz*') 'display detail'
    $f.Issues=$true
    $report=@(Get-FieldDiagnostics -Seat PC-01)
    foreach ($row in $report) {
        $expected=if ($row.Check -in 'Ethernet','Secure Boot','TPM') {'FAIL'}
            elseif ($row.Check -in 'Processor and RAM','Steam','Riot Client','Epic Games Launcher') {'PASS'}
            else {'REVIEW'}
        Expect ($row.Status -ceq $expected) "degraded $($row.Check)"
    }
    $fault=($report | Where-Object Check -eq 'Device faults').Detail
    Expect ($fault -like '5 *PCI 1*code 28*' -and $fault -notlike '*PCI 5*') 'bounded driver list'
    $f.Broken=$true
    $report=@(Get-FieldDiagnostics PC-01)
    Expect ($report.Count -eq 14 -and ($report | Where-Object Check -eq 'Graphics and refresh').Detail -like 'Could not read*' -and
        !(($report.Detail -join ' ') -match 'private provider error')) 'provider errors isolated'
} finally {$env:SESSIONNAME=$previous}
