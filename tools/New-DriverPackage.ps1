#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Inf,[Parameter(Mandatory)][string]$Hardware,
      [Parameter(Mandatory)][string]$Provider,[Parameter(Mandatory)][int]$Build,
      [Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\management\Studio\Games.ps1"
. "$PSScriptRoot\..\management\Studio\Drivers.ps1"
New-DriverArchive4 @PSBoundParameters
