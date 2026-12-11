<#
.SYNOPSIS
Scales the compose runner projects up or down, for example to one runner each while the host is needed.
.DESCRIPTION
A wrapper around Set-RunnerCount in the RunnerFleet module, kept so existing commands still work. Starting runners
is refused below -MinFreeGB free on Docker's data-root drive unless -SkipDiskCheck (ADR 0021).
See Get-Help Set-RunnerCount after Import-Module (./ci/runner-fleet/Install-RunnerFleet.ps1).
.PARAMETER Count
How many runners each project keeps running.
.PARAMETER Project
Compose projects to scale.
.PARAMETER DrainMinutes
How long to wait for busy runners.
.PARAMETER Force
Stop runners still busy after -DrainMinutes.
.PARAMETER MinFreeGB
Least free GB on Docker's data-root drive before starting runners.
.PARAMETER SkipDiskCheck
Start runners even when the drive is below -MinFreeGB.
.PARAMETER ConfigPath
The fleet's configuration file. Defaults to fleet.psd1 next to this script.
.EXAMPLE
./ci/runner-fleet/Set-RunnerCount.ps1 -Count 1 -WhatIf
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Forwarded to the module function, which calls ShouldProcess')]
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][ValidateRange(0, 5)][int]$Count,
    [string[]]$Project,
    [ValidateRange(0, 720)][int]$DrainMinutes,
    [switch]$Force,
    [string]$MinFreeGB,
    [switch]$SkipDiskCheck,
    [string]$ConfigPath
)
$ErrorActionPreference = 'Stop'
Import-Module (& (Join-Path $PSScriptRoot 'Install-RunnerFleet.ps1')) -Force
if (-not $PSBoundParameters.ContainsKey('ConfigPath')) { $PSBoundParameters['ConfigPath'] = Join-Path $PSScriptRoot 'fleet.psd1' }
Set-RunnerCount @PSBoundParameters
