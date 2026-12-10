<#
.SYNOPSIS
Measures the free space on the drive that holds Docker's data root, and says whether it meets the fleet's minimum.
.DESCRIPTION
Runs on the host. It asks docker info for DockerRootDir (C:\ProgramData\docker by default), and reads the free
space of that drive. Images, build cache, containers and volumes all live there, and when it filled up builds and
runners failed with "not enough space" and HNS errors.

Returns one object: DockerRootDir, Drive, FreeGB, MinFreeGB, Enough and Message. Free space equal to the minimum is
enough. A minimum of 0 turns the check off (Enough is always true). Start-RunnerFleet.ps1, Start-RepoRunners.ps1
and Set-RunnerCount.ps1 call it and refuse to start runners when Enough is false, unless -SkipDiskCheck.

It throws when docker isn't reachable or the minimum isn't a number, so a broken setup is never read as "enough".
It only reads: it never prunes or deletes anything.
.PARAMETER MinFreeGB
The least free space in GB. Defaults to $env:FLEET_MIN_FREE_GB, else 20. The runners' job-started hook reads the
same variable.
.PARAMETER DockerRootDir
Measure this folder's drive instead of asking docker info.
.EXAMPLE
./ci/runner-fleet/Test-FleetDiskSpace.ps1
.EXAMPLE
./ci/runner-fleet/Test-FleetDiskSpace.ps1 -MinFreeGB 40
#>
[CmdletBinding()]
[OutputType([pscustomobject])]
param(
    [string]$MinFreeGB = $env:FLEET_MIN_FREE_GB,
    [string]$DockerRootDir
)
$ErrorActionPreference = 'Stop'

$min = 20.0
if (-not [string]::IsNullOrWhiteSpace($MinFreeGB)) {
    $parsed = 0.0
    $ok = [double]::TryParse($MinFreeGB, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)
    if (-not $ok -or $parsed -lt 0 -or [double]::IsNaN($parsed) -or [double]::IsInfinity($parsed)) {
        throw "the minimum free space '$MinFreeGB' (-MinFreeGB or FLEET_MIN_FREE_GB) must be a number of GB, 0 or more"
    }
    $min = $parsed
}

if (-not $DockerRootDir) {
    $DockerRootDir = (docker info --format '{{.DockerRootDir}}' 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -or -not $DockerRootDir) {
        throw "docker info failed ($LASTEXITCODE), so the free space on Docker's data-root drive is unknown. Is the docker engine running?"
    }
}
$drive = (Split-Path -Qualifier $DockerRootDir).TrimEnd(':')
$freeGB = [math]::Round((Get-PSDrive -Name $drive -PSProvider FileSystem).Free / 1GB, 2)
$enough = $min -eq 0 -or $freeGB -ge $min
$message = if ($min -eq 0) {
    "$freeGB GB free on ${drive}: (Docker data root $DockerRootDir); disk check off"
}
elseif ($enough) {
    "$freeGB GB free on ${drive}: (Docker data root $DockerRootDir), minimum $min GB"
}
else {
    "only $freeGB GB free on ${drive}: (Docker data root $DockerRootDir), below the minimum of $min GB"
}
[pscustomobject]@{
    DockerRootDir = $DockerRootDir
    Drive         = $drive
    FreeGB        = $freeGB
    MinFreeGB     = $min
    Enough        = $enough
    Message       = $message
}
