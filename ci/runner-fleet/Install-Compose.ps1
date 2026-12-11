<#
.SYNOPSIS
Downloads the pinned standalone docker compose binary, checks its SHA-256, and returns its path.
.DESCRIPTION
A wrapper around Install-Compose in the RunnerFleet module, kept so existing commands and workflows still work.
See Get-Help Install-Compose after Import-Module ./ci/runner-fleet/RunnerFleet.
.PARAMETER Destination
The folder to keep downloaded versions in.
.PARAMETER ConfigPath
The fleet's configuration file. Defaults to fleet.psd1 next to this script.
.EXAMPLE
$compose = ./ci/runner-fleet/Install-Compose.ps1
& $compose version
#>
[CmdletBinding()]
[OutputType([string])]
param(
    [string]$Destination,
    [string]$ConfigPath
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'RunnerFleet') -Force
if (-not $PSBoundParameters.ContainsKey('ConfigPath')) { $PSBoundParameters['ConfigPath'] = Join-Path $PSScriptRoot 'fleet.psd1' }
Install-Compose @PSBoundParameters
