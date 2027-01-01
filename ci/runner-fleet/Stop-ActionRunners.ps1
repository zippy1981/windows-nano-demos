<#
.SYNOPSIS
Drains and stops the GitHub Actions runner containers running on this host.
.DESCRIPTION
A wrapper around Stop-ActionRunner in the RunnerFleet module, kept so existing commands still work. Run it on the
host, never from a workflow job: a job would stop its own runner.
See Get-Help Stop-ActionRunner after Import-Module (./ci/runner-fleet/Install-RunnerFleet.ps1).
.PARAMETER Repo
The repository of runners whose RUNNER_URL doesn't say.
.PARAMETER NamePattern
Container names to select.
.PARAMETER ImagePattern
Images to select.
.PARAMETER Container
Exactly these containers.
.PARAMETER DrainMinutes
How long to wait for busy runners.
.PARAMETER PollSeconds
How often to ask GitHub.
.PARAMETER StopTimeoutSeconds
docker stop's timeout.
.PARAMETER IncludeFleet
Also select compose containers.
.PARAMETER Force
Stop runners still busy after -DrainMinutes.
.PARAMETER Remove
Remove the containers after stopping them.
.PARAMETER ConfigPath
The fleet's configuration file. Defaults to fleet.psd1 next to this script.
.EXAMPLE
./ci/runner-fleet/Stop-ActionRunners.ps1 -WhatIf
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Forwarded to the module function, which calls ShouldProcess')]
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Repo,
    [string]$NamePattern,
    [string]$ImagePattern,
    [string[]]$Container,
    [ValidateRange(0, 720)][int]$DrainMinutes,
    [ValidateRange(1, 300)][int]$PollSeconds,
    [ValidateRange(1, 600)][int]$StopTimeoutSeconds,
    [switch]$IncludeFleet,
    [switch]$Force,
    [switch]$Remove,
    [string]$ConfigPath
)
$ErrorActionPreference = 'Stop'
Import-Module (& (Join-Path $PSScriptRoot 'Install-RunnerFleet.ps1')) -Force
if (-not $PSBoundParameters.ContainsKey('ConfigPath')) { $PSBoundParameters['ConfigPath'] = Join-Path $PSScriptRoot 'fleet.psd1' }
Stop-ActionRunner @PSBoundParameters
