<#
.SYNOPSIS
Tests the runner fleet's Compose files end to end, without registering any runner.
.DESCRIPTION
A wrapper around Test-FleetCompose in the RunnerFleet module, which the Compose files workflow runs.
See Get-Help Test-FleetCompose after Import-Module (./ci/runner-fleet/Install-RunnerFleet.ps1).
.PARAMETER ComposeExe
The docker compose binary.
.PARAMETER Project
The throwaway compose project. It must start with ci-compose-.
.PARAMETER CacheImage
Use this cache image instead of building one.
.PARAMETER RunnerImage
The runner image for the connectivity check.
.PARAMETER ClientImage
The image the download client runs in.
.PARAMETER Subnet
The test network's subnet.
.PARAMETER Gateway
The test network's gateway.
.PARAMETER CacheIp
The cache's address on the test network.
.PARAMETER CleanupOnly
Only remove this run's project and any stale test project on the subnet, then exit. The Compose files workflow runs
it in a step that runs even when the job is cancelled.
.PARAMETER ConfigPath
The fleet's configuration file. Defaults to fleet.psd1 next to this script.
.EXAMPLE
./ci/runner-fleet/test-compose.ps1 -ComposeExe (./ci/runner-fleet/Install-Compose.ps1)
.EXAMPLE
./ci/runner-fleet/test-compose.ps1 -ComposeExe $compose -Project ci-compose-123-1 -CleanupOnly
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ComposeExe,
    [ValidatePattern('^ci-compose-')]
    [string]$Project,
    [string]$CacheImage,
    [string]$RunnerImage,
    [string]$ClientImage,
    [string]$Subnet,
    [string]$Gateway,
    [string]$CacheIp,
    [switch]$CleanupOnly,
    [string]$ConfigPath
)
$ErrorActionPreference = 'Stop'
Import-Module (& (Join-Path $PSScriptRoot 'Install-RunnerFleet.ps1')) -Force
if (-not $PSBoundParameters.ContainsKey('ConfigPath')) { $PSBoundParameters['ConfigPath'] = Join-Path $PSScriptRoot 'fleet.psd1' }
Test-FleetCompose @PSBoundParameters
