<#
.SYNOPSIS
Reports, read-only, where the shared container host's disk went and what holds Docker's layers: orphaned layer
folders, open handles, extra dockerd processes, Volume Shadow Copy storage and Defender exclusions.

.DESCRIPTION
Run it elevated: handle.exe, vssadmin and the layer folder sizes need administrator rights, and an unelevated
handle.exe reports "No matching handles found" even for files that are open. It changes nothing. The
host-storage-recovery skill explains how to have the user run it, and how to read the report.

- Orphaned layers: folders in windowsfilter that no image layer (layerdb\sha256\*\cache-id) or container
  (layerdb\mounts\*\mount-id, init-id) references. Docker doesn't know about them, so no prune removes them.
  Folders written in the last three hours are marked Recent, because a running build may not have registered them
  yet. Removing orphans needs Docker stopped, and is the user's decision.
- Extra dockerd processes: after Restart-Service docker, an old daemon that hasn't exited can keep layer folders
  open, so containers fail with "ActivateLayer ... being used by another process".
- Folder sizes are file-size sums, and Windows container layers share files through hard links, so they over-count:
  442 GB of windowsfilter against 141.6 GB in docker system df was not 300 GB of lost space. Judge reclaimable space by
  free space and docker system df, and lost layers by the orphan check.

.PARAMETER OutDirectory
Where to write docker-storage-report.txt and orphaned-layers.csv. Defaults to the current directory.

.PARAMETER DockerRoot
Docker's data root. Defaults to C:\ProgramData\docker.

.EXAMPLE
./scripts/Get-DockerStorageReport.ps1 -OutDirectory $env:TEMP
#>
[CmdletBinding()]
param(
    [string] $OutDirectory = (Get-Location).Path,
    [string] $DockerRoot = 'C:\ProgramData\docker'
)
$ErrorActionPreference = 'Stop'

$report = Join-Path $OutDirectory 'docker-storage-report.txt'
$csv = Join-Path $OutDirectory 'orphaned-layers.csv'
# Read here, outside the script block below, which PSScriptAnalyzer's unused-parameter rule doesn't look inside
$root = $DockerRoot

function Get-FolderGB([string] $Path) {
    $bytes = (Get-ChildItem $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    [math]::Round($bytes / 1GB, 2)
}

& {
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    "=== $(Get-Date -Format s)  elevated: $($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
    '=== Free space'
    $drive = Get-PSDrive ($root.Substring(0, 1))
    '{0}: {1:N1} GB free of {2:N1} GB' -f $drive.Name, ($drive.Free / 1GB), (($drive.Used + $drive.Free) / 1GB)

    '=== dockerd processes (more than one means an old daemon is still exiting)'
    Get-CimInstance Win32_Process -Filter "name='dockerd.exe'" |
        ForEach-Object { 'pid {0}, parent {1}, started {2}' -f $_.ProcessId, $_.ParentProcessId, $_.CreationDate }

    '=== Open handles under windowsfilter, by process'
    $handle = (Get-Command handle64.exe, handle.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if ($handle) {
        $lines = & $handle -accepteula -nobanner windowsfilter 2>&1 | Where-Object { $_ -match 'pid:' }
        $lines | Group-Object { ($_ -replace '\s+type:.*$', '').Trim() } | ForEach-Object { '{0}: {1} handles' -f $_.Name, $_.Count }
    }
    else { 'handle.exe not found (winget install Microsoft.Sysinternals.Handle)' }

    '=== Folders under the Docker root (file-size sums: hard-linked layer files are counted more than once)'
    Get-ChildItem $root -Directory | ForEach-Object { [pscustomobject]@{ Folder = $_.Name; GB = Get-FolderGB $_.FullName } } |
        Sort-Object GB -Descending | Format-Table -AutoSize | Out-String

    '=== Orphaned layer folders'
    $layerdb = Join-Path $root 'image\windowsfilter\layerdb'
    $referenced = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in @(Get-ChildItem (Join-Path $layerdb 'sha256') -Recurse -Filter cache-id -ErrorAction SilentlyContinue) +
        @(Get-ChildItem (Join-Path $layerdb 'mounts') -Recurse -Include mount-id, init-id -ErrorAction SilentlyContinue)) {
        [void]$referenced.Add((Get-Content -Raw $file.FullName).Trim())
    }
    "layer folders referenced by images and containers: $($referenced.Count)"
    $cutoff = (Get-Date).AddHours(-3)
    $folders = @(Get-ChildItem (Join-Path $root 'windowsfilter') -Directory)
    $orphans = @(foreach ($d in $folders) {
            if ($referenced.Contains(($d.Name -replace '-removing$', ''))) { continue }
            [pscustomobject]@{ Folder = $d.Name; GB = Get-FolderGB $d.FullName; LastWrite = $d.LastWriteTime.ToString('s'); Recent = $d.LastWriteTime -gt $cutoff }
        }) | Sort-Object GB -Descending
    $orphans | Export-Csv -Path $csv
    'layer folders: {0}, orphaned: {1} ({2:N1} GB), of which written in the last 3 hours: {3}' -f $folders.Count, @($orphans).Count,
        (@($orphans) | Measure-Object GB -Sum).Sum, @($orphans | Where-Object Recent).Count
    @($orphans) | Group-Object { ([datetime]$_.LastWrite).ToString('yyyy-MM') } | Sort-Object Name |
        ForEach-Object { '  {0}: {1} folders, {2:N1} GB' -f $_.Name, $_.Count, ($_.Group | Measure-Object GB -Sum).Sum }

    '=== Volume Shadow Copy'
    vssadmin list shadowstorage 2>&1 | Where-Object { $_ -match 'Used|Allocated|Maximum|No items' }
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'VSS'; StartTime = (Get-Date).AddDays(-1) } -MaxEvents 5 -ErrorAction SilentlyContinue |
        ForEach-Object { '{0:MM-dd HH:mm} {1}' -f $_.TimeCreated, (($_.Message -replace '\s+', ' ').Substring(0, [Math]::Min(200, $_.Message.Length))) }

    '=== Defender exclusions'
    try { $p = Get-MpPreference; 'paths: ' + ($p.ExclusionPath -join '; '); 'processes: ' + ($p.ExclusionProcess -join '; ') }
    catch { "Get-MpPreference: $($_.Exception.Message)" }
} *>&1 | Out-File -FilePath $report -Encoding utf8 -Width 220

"Wrote $report and $csv"
# A section that needs elevation (vssadmin) sets a native exit code; the report itself still succeeded
exit 0
