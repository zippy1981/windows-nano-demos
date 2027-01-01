<#
.SYNOPSIS
Measures the free space on the drive that holds Docker's data root, and says whether it meets the fleet's minimum.
.DESCRIPTION
A wrapper around Test-FleetDiskSpace in the RunnerFleet module (ADR 0021). It only reads: it never prunes or deletes
anything. See Get-Help Test-FleetDiskSpace after Import-Module (./ci/runner-fleet/Install-RunnerFleet.ps1).
.PARAMETER MinFreeGB
The least free space in GB. Defaults to $env:FLEET_MIN_FREE_GB, else 20.
.PARAMETER DockerRootDir
Measure this folder's drive instead of asking docker info.
.EXAMPLE
./ci/runner-fleet/Test-FleetDiskSpace.ps1
#>
[CmdletBinding()]
[OutputType([pscustomobject])]
param(
    [string]$MinFreeGB,
    [string]$DockerRootDir
)
$ErrorActionPreference = 'Stop'
Import-Module (& (Join-Path $PSScriptRoot 'Install-RunnerFleet.ps1')) -Force
Test-FleetDiskSpace @PSBoundParameters
