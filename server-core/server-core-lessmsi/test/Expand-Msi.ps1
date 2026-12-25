# Runs inside the lessmsi container (Windows PowerShell 5.1): download an MSI, extract it, and check what came out.
param(
    [Parameter(Mandatory)][string]$Url,
    [Parameter(Mandatory)][string]$Expect
)
$ErrorActionPreference = 'Stop'
$msi = Join-Path $env:TEMP 'app.msi'
curl.exe -fsSL --retry 3 --retry-delay 5 -o $msi $Url
if ($LASTEXITCODE) { throw "download failed: curl exited with $LASTEXITCODE" }

# The trailing backslash makes lessmsi read this as the folder to extract to, not as a file to pick out
lessmsi.exe x $msi C:\x\
if ($LASTEXITCODE) { throw "lessmsi exited with $LASTEXITCODE" }

$found = @(Get-ChildItem -Path C:\x -Recurse -File -Filter $Expect)
if (-not $found) { throw "$Expect is not among the extracted files" }
$stream = [IO.File]::OpenRead($found[0].FullName)
try { $magic = '' + [char]$stream.ReadByte() + [char]$stream.ReadByte() }
finally { $stream.Dispose() }
if ($magic -ne 'MZ') { throw "$($found[0].FullName) is not a Windows executable" }
Write-Host "PASS $($found[0].FullName)"
