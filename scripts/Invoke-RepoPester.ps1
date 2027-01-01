<#
.SYNOPSIS
Runs every Pester test file tracked by git (*.Tests.ps1), and fails if any test fails.
.DESCRIPTION
The PowerShell lint workflow's Pester job runs this on a GitHub-hosted Windows runner. The tests mock docker, gh,
curl and the disk, so they never touch a docker daemon. The one exception to "no network" is ci/runner-fleet/Wrappers.Tests.ps1, which installs the pinned RunnerFleet release with Install-RunnerFleet.ps1 (a download checked against a pinned SHA-256, or a verified install already on disk). Needs Pester 5 or later.
.PARAMETER Path
The repository root. Defaults to the parent of this script's folder.
.EXAMPLE
./scripts/Invoke-RepoPester.ps1
#>
[CmdletBinding()]
param(
    [string]$Path = (Split-Path -Parent $PSScriptRoot)
)
$ErrorActionPreference = 'Stop'
Import-Module Pester -MinimumVersion 5.0

Push-Location $Path
try {
    $files = @(git ls-files -- '*.Tests.ps1' | ForEach-Object { Join-Path $Path $_ })
    if ($LASTEXITCODE -or -not $files) { throw 'no *.Tests.ps1 files tracked by git' }
}
finally {
    Pop-Location
}
$config = New-PesterConfiguration
$config.Run.Path = $files
$config.Run.PassThru = $true
$config.Output.Verbosity = 'Normal'
$config.Output.CIFormat = $env:GITHUB_ACTIONS ? 'GithubActions' : 'None'
$result = Invoke-Pester -Configuration $config
if ($result.FailedCount -or $result.Result -ne 'Passed') {
    throw "Pester: $($result.FailedCount) failed of $($result.TotalCount) in $($files.Count) files"
}
Write-Output "Pester: $($result.PassedCount) passed in $($files.Count) files"
