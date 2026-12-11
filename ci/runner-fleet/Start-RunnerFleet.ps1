<#
.SYNOPSIS
Starts the runner fleet: the artifact cache and the self-hosted runners under docker compose.
.DESCRIPTION
A wrapper around Start-RunnerFleet in the RunnerFleet module, kept so existing commands still work. It refuses to
start below -MinFreeGB free on Docker's data-root drive unless -SkipDiskCheck (ADR 0021).
See Get-Help Start-RunnerFleet after Import-Module ./ci/runner-fleet/RunnerFleet.
.PARAMETER Repo
The repository the runners serve.
.PARAMETER Count
How many runners to start.
.PARAMETER NamePrefix
Registration names are <prefix>-nano, <prefix>-nano2 ...
.PARAMETER RunnerImage
The runner image.
.PARAMETER CacheImage
The artifact cache image.
.PARAMETER CacheRoot
The host folder that keeps the cache's files.
.PARAMETER ComposeExe
A docker compose binary.
.PARAMETER MinFreeGB
Least free GB on Docker's data-root drive.
.PARAMETER SkipDiskCheck
Start even when the drive is below -MinFreeGB.
.EXAMPLE
./ci/runner-fleet/Start-RunnerFleet.ps1
.EXAMPLE
./ci/runner-fleet/Start-RunnerFleet.ps1 -Count 2 -RunnerImage windows-nano-gh-runner:2025
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSShouldProcess', '', Justification = 'Forwarded to the module function, which calls ShouldProcess')]
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Repo,
    [ValidateRange(1, 5)][int]$Count,
    [string]$NamePrefix,
    [string]$RunnerImage,
    [string]$CacheImage,
    [string]$CacheRoot,
    [string]$ComposeExe,
    [string]$MinFreeGB,
    [switch]$SkipDiskCheck
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'RunnerFleet') -Force
Start-RunnerFleet @PSBoundParameters
