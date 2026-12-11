<#
.SYNOPSIS
Downloads the pinned standalone docker compose binary, checks its SHA-256, and returns its path.
.DESCRIPTION
A wrapper around Install-Compose in the RunnerFleet module, kept so existing commands and workflows still work.
See Get-Help Install-Compose after Import-Module ./ci/runner-fleet/RunnerFleet.
.PARAMETER Destination
The folder to keep downloaded versions in.
.EXAMPLE
$compose = ./ci/runner-fleet/Install-Compose.ps1
& $compose version
#>
[CmdletBinding()]
[OutputType([string])]
param(
    [string]$Destination
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'RunnerFleet') -Force
Install-Compose @PSBoundParameters
