<#
.SYNOPSIS
Runner job-started hook: fails the job early when the host's Docker data-root drive is short of free space.
.DESCRIPTION
The runner runs this before every job, because the image sets ACTIONS_RUNNER_HOOK_JOB_STARTED to it. A non-zero
exit fails the job before its first step, with an ::error annotation that says how much space is free.

What it measures: a container's own C: is its sandbox, a 127 GB virtual disk, so its free space says nothing about
the host (a container reported 126.8 GB free while the host had 10.6 GB). A named docker volume, though, is a
folder under the host's DockerRootDir\volumes, and GetDiskFreeSpaceEx on its mount point reports the free space of
the host drive that holds Docker's data root. The fleet's compose files mount one, read-only, at
C:\fleet-disk-probe. docker info and docker system df can't help: neither reports free space.

- FLEET_MIN_FREE_GB sets the threshold in GB (default 20). 0 turns the check off. A value that isn't a number fails
  the job, so a typo can't silently turn the check off.
- FLEET_WARN_FREE_GB sets the warning level in GB (default 40). Between the minimum and the warning level the hook
  emits a ::warning annotation and lets the job run, so someone sees the disk filling before jobs start failing. 0
  turns the warning off. A level at or below the minimum leaves no warning band: only the error remains. A value that
  isn't a number fails the job, like a bad FLEET_MIN_FREE_GB.
- FLEET_DISK_PROBE sets the probe path (default C:\fleet-disk-probe). If it doesn't exist, for example a runner
  started without the compose files, the hook warns and lets the job run.
- It only reads. It never prunes or deletes anything.
.PARAMETER ProbePath
A folder on the host's Docker data-root drive, normally a named volume's mount point.
.PARAMETER MinFreeGB
The least free space, in GB, a job may start with. Free space equal to it passes.
.PARAMETER WarnFreeGB
The free space, in GB, below which the hook warns but lets the job run. Free space equal to it doesn't warn. 0 turns
the warning off.
.EXAMPLE
$env:FLEET_MIN_FREE_GB = 30; ./job-started.ps1
.EXAMPLE
./job-started.ps1 -MinFreeGB 20 -WarnFreeGB 50
#>
[CmdletBinding()]
param(
    [string]$ProbePath = ($env:FLEET_DISK_PROBE ? $env:FLEET_DISK_PROBE : 'C:\fleet-disk-probe'),
    [string]$MinFreeGB = $env:FLEET_MIN_FREE_GB,
    [string]$WarnFreeGB = $env:FLEET_WARN_FREE_GB
)
$ErrorActionPreference = 'Stop'

function Get-FreeSpaceByte {
    <#
    .SYNOPSIS
    The bytes free to the caller on the volume that holds -Path, including a volume mounted on a folder.
    #>
    [CmdletBinding()]
    [OutputType([long])]
    param([Parameter(Mandatory)][string]$Path)
    if (-not ('FleetDiskProbe.NativeMethods' -as [type])) {
        Add-Type -Namespace FleetDiskProbe -Name NativeMethods -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
[return: MarshalAs(UnmanagedType.Bool)]
public static extern bool GetDiskFreeSpaceEx(string directory, out ulong freeToCaller, out ulong total, out ulong totalFree);
'@
    }
    $free = [ulong]0
    $total = [ulong]0
    $totalFree = [ulong]0
    if (-not [FleetDiskProbe.NativeMethods]::GetDiskFreeSpaceEx($Path, [ref]$free, [ref]$total, [ref]$totalFree)) {
        throw "GetDiskFreeSpaceEx($Path) failed: Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
    }
    [long]$free
}

function ConvertTo-GigabyteSetting {
    <#
    .SYNOPSIS
    Parses a GB setting as an invariant-culture number, 0 or more. Returns $null for anything else.
    #>
    [CmdletBinding()]
    [OutputType([double])]
    param([string]$Value)
    $parsed = 0.0
    $ok = [double]::TryParse($Value, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)
    if (-not $ok -or $parsed -lt 0 -or [double]::IsNaN($parsed) -or [double]::IsInfinity($parsed)) {
        return $null
    }
    $parsed
}

$min = 20.0
if (-not [string]::IsNullOrWhiteSpace($MinFreeGB)) {
    $parsed = ConvertTo-GigabyteSetting -Value $MinFreeGB
    if ($null -eq $parsed) {
        Write-Output "::error title=Bad FLEET_MIN_FREE_GB::FLEET_MIN_FREE_GB is '$MinFreeGB'. It must be a number of GB, 0 or more (0 turns the disk check off). Fix it in the runner's environment."
        exit 1
    }
    $min = $parsed
}
$warn = 40.0
if (-not [string]::IsNullOrWhiteSpace($WarnFreeGB)) {
    $parsed = ConvertTo-GigabyteSetting -Value $WarnFreeGB
    if ($null -eq $parsed) {
        Write-Output "::error title=Bad FLEET_WARN_FREE_GB::FLEET_WARN_FREE_GB is '$WarnFreeGB'. It must be a number of GB, 0 or more (0 turns the low-disk warning off). Fix it in the runner's environment."
        exit 1
    }
    $warn = $parsed
}
if ($min -eq 0) {
    Write-Output 'Disk check: off (FLEET_MIN_FREE_GB=0)'
    exit 0
}
if (-not (Test-Path -LiteralPath $ProbePath)) {
    Write-Output "::warning title=Disk check skipped::$ProbePath doesn't exist, so this runner can't see the host's free space. Start the runner with the fleet's compose files, which mount the disk probe volume there."
    exit 0
}
try {
    $freeGB = [math]::Round((Get-FreeSpaceByte -Path $ProbePath) / 1GB, 2)
}
catch {
    Write-Output "::warning title=Disk check skipped::Could not read the free space at ${ProbePath}: $($_.Exception.Message)"
    exit 0
}
if ($freeGB -lt $min) {
    Write-Output "::error title=Not enough disk space::Only $freeGB GB is free on the runner host's Docker data-root drive, below the minimum of $min GB (FLEET_MIN_FREE_GB). The job stopped before its first step so it can't fill the disk. Free space on the host, then re-run the job."
    exit 1
}
if ($warn -gt $min -and $freeGB -lt $warn) {
    Write-Output "::warning title=Low disk space::$freeGB GB free on the runner host's Docker data-root drive, below the warning level of $warn GB (FLEET_WARN_FREE_GB). Jobs start failing below $min GB."
    exit 0
}
Write-Output "Disk check: $freeGB GB free on the host's Docker data-root drive (minimum $min GB)"
exit 0
