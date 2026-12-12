<#
.SYNOPSIS
Starts self-hosted runners for another repository, on the runner fleet's network and artifact cache.
.DESCRIPTION
A wrapper around Start-RepoRunner in the RunnerFleet module, kept so existing commands still work.
See Get-Help Start-RepoRunner after Import-Module (./ci/runner-fleet/Install-RunnerFleet.ps1).
.PARAMETER Repo
The repository, owner/name.
.PARAMETER Count
How many runners, 1 to 5.
.PARAMETER PerContainer
Runners in each container, 1 to 16 (RunnerFleet 0.4.0). Overrides Runner.PerContainer in fleet.psd1; this repository's
fleet runs one per container.
.PARAMETER RegistrationTimeoutSeconds
With more than one runner per container, how long to wait for every runner to register before failing (0 checks once).
.PARAMETER Project
The compose project.
.PARAMETER NamePrefix
Registration names are this plus 1, 2 ...
.PARAMETER RunnerImage
The runner image.
.PARAMETER Network
The fleet's network.
.PARAMETER CacheIp
The artifact cache's fixed address.
.PARAMETER ComposeExe
A docker compose binary.
.PARAMETER MinFreeGB
Least free GB on Docker's data-root drive.
.PARAMETER SkipDiskCheck
Start even when the drive is below -MinFreeGB.
.PARAMETER ConfigPath
The fleet's configuration file. Defaults to fleet.psd1 next to this script.
.PARAMETER RegistrationToken
A registration token to use instead of asking gh for one. Never written anywhere.
.EXAMPLE
./ci/runner-fleet/Start-RepoRunners.ps1 -Repo zippy1981/windows-nano-baseimages
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Forwarded to the module function, which calls ShouldProcess')]
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Repo,
    [ValidateRange(1, 5)][int]$Count,
    [ValidateRange(1, 16)][int]$PerContainer,
    [ValidateRange(0, 3600)][int]$RegistrationTimeoutSeconds,
    [string]$Project,
    [string]$NamePrefix,
    [string]$RunnerImage,
    [string]$Network,
    [string]$CacheIp,
    [string]$ComposeExe,
    [string]$MinFreeGB,
    [switch]$SkipDiskCheck,
    [securestring]$RegistrationToken,
    [string]$ConfigPath
)
$ErrorActionPreference = 'Stop'
Import-Module (& (Join-Path $PSScriptRoot 'Install-RunnerFleet.ps1')) -Force
if (-not $PSBoundParameters.ContainsKey('ConfigPath')) { $PSBoundParameters['ConfigPath'] = Join-Path $PSScriptRoot 'fleet.psd1' }
Start-RepoRunner @PSBoundParameters
