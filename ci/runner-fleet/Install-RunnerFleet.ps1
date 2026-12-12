<#
.SYNOPSIS
Installs the pinned release of the RunnerFleet module, checks its SHA-256, and returns the module's path.
.DESCRIPTION
The RunnerFleet module lives in kothar-hq/windows-runner-fleet (ADR 0023). It runs as administrator with the Docker
pipe, so this repository runs one release, named by -Version and checked against -Sha256 (the release's SHA256SUMS),
not whatever a feed serves today.

The release zip is downloaded to a file with curl.exe, never piped into another tool. A download whose SHA-256 differs
is deleted and the script throws. The zip is unpacked under <Destination>\<Version>\ and kept there. A later run
reuses that install when the kept zip still has the pinned SHA-256, and downloads again otherwise or with -Force.

To move the pin, change both defaults below to the new release's version and its SHA256SUMS entry.

To try another release without a commit, set the environment variables RUNNERFLEET_VERSION and RUNNERFLEET_SHA256
together: the Compose files workflow passes the repository variables of the same names. They replace the pinned
defaults, with a warning, unless -Version or -Sha256 is given. One without the other, or a malformed value, is an
error. The download is checked against RUNNERFLEET_SHA256 exactly as against the pin.
.PARAMETER Version
The release to install, as X.Y.Z. Defaults to the version this repository is pinned to.
.PARAMETER Sha256
The SHA-256 of RunnerFleet-<Version>.zip, in lower-case hex. Defaults to the pinned release's.
.PARAMETER Destination
The folder that keeps installed versions. Defaults to $env:LOCALAPPDATA\RunnerFleet.
.PARAMETER Force
Download and unpack again, even when a verified install exists.
.EXAMPLE
Import-Module (./ci/runner-fleet/Install-RunnerFleet.ps1)
.EXAMPLE
./ci/runner-fleet/Install-RunnerFleet.ps1 -Force
#>
[CmdletBinding()]
[OutputType([string])]
param(
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version = '0.4.0',
    [ValidatePattern('^[0-9a-f]{64}$')]
    [string]$Sha256 = 'a727a0e696659fe00a123bc329932ce4c51d9b1e907e41643cc0740c7808f35c',
    [string]$Destination = (Join-Path ($env:LOCALAPPDATA ?? [IO.Path]::GetTempPath()) 'RunnerFleet'),
    [switch]$Force
)
$ErrorActionPreference = 'Stop'

# An override of the pins, from the environment (GitHub repository variables in CI): both or neither
$overrideVersion = $env:RUNNERFLEET_VERSION
$overrideSha256 = $env:RUNNERFLEET_SHA256
if ($overrideVersion -or $overrideSha256) {
    if (-not ($overrideVersion -and $overrideSha256)) {
        throw 'RUNNERFLEET_VERSION and RUNNERFLEET_SHA256 replace the pinned release only together: set both, or neither'
    }
    if ($overrideVersion -notmatch '^\d+\.\d+\.\d+$') { throw "RUNNERFLEET_VERSION is '$overrideVersion', not X.Y.Z" }
    if ($overrideSha256 -cnotmatch '^[0-9a-f]{64}$') { throw 'RUNNERFLEET_SHA256 must be the 64 lower-case hex digits of the release SHA256SUMS' }
    if (-not $PSBoundParameters.ContainsKey('Version') -and -not $PSBoundParameters.ContainsKey('Sha256')) {
        Write-Warning "Installing RunnerFleet $overrideVersion from RUNNERFLEET_VERSION and RUNNERFLEET_SHA256, not the pinned $Version"
        $Version = $overrideVersion
        $Sha256 = $overrideSha256
    }
}

$assetName = "RunnerFleet-$Version.zip"
$url = "https://github.com/kothar-hq/windows-runner-fleet/releases/download/v$Version/$assetName"
$versionDir = Join-Path $Destination $Version
$zip = Join-Path $versionDir $assetName
$modulePath = Join-Path $versionDir 'RunnerFleet'
$manifest = Join-Path $modulePath 'RunnerFleet.psd1'

function Test-ZipHash([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() -eq $Sha256
}

if (-not $Force -and (Test-Path -LiteralPath $zip) -and (Test-Path -LiteralPath $manifest) -and (Test-ZipHash $zip)) {
    Write-Verbose "RunnerFleet $Version is already installed and verified at $modulePath"
    return $modulePath
}

# Start clean: anything left here came from an earlier, unverified or forced run
if (Test-Path -LiteralPath $versionDir) { Remove-Item -LiteralPath $versionDir -Recurse -Force }
New-Item -ItemType Directory -Path $versionDir -Force | Out-Null

$partial = "$zip.partial"
Write-Verbose "Downloading $url"
& curl.exe --fail --silent --show-error --location --retry 3 -o $partial $url
if ($LASTEXITCODE) {
    Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
    throw "downloading $url failed: curl.exe exit code $LASTEXITCODE"
}
if (-not (Test-Path -LiteralPath $partial) -or -not (Test-ZipHash $partial)) {
    $actual = if (Test-Path -LiteralPath $partial) { (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash.ToLowerInvariant() } else { 'no file' }
    Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
    throw "$assetName failed its SHA-256 check: expected $Sha256, got $actual. The download was deleted."
}
Move-Item -LiteralPath $partial -Destination $zip
Expand-Archive -LiteralPath $zip -DestinationPath $versionDir -Force
if (-not (Test-Path -LiteralPath $manifest)) {
    throw "$assetName has no RunnerFleet\RunnerFleet.psd1 in it"
}
Write-Verbose "Installed RunnerFleet $Version at $modulePath"
$modulePath
