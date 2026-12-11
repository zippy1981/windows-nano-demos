<#
.SYNOPSIS
Smoke tests a built windows-nano-gh-runner image: pwsh, the powershell.exe stand-in, git (including submodule, which needs sh), the docker CLI and the runner.
.EXAMPLE
./nano-server/nano-server-gh-runner/smoke-test.ps1 -Image windows-nano-gh-runner:2025
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Image
)
$ErrorActionPreference = 'Stop'

$script = @'
$ErrorActionPreference = 'Stop'
"pwsh $($PSVersionTable.PSVersion)"
# PowerShell comes from the base image and isn't pinned here (issue #71). 7.4 is the oldest supported PowerShell 7.
if ($PSVersionTable.PSVersion -lt [version]'7.4.0') { throw "pwsh $($PSVersionTable.PSVersion) is older than 7.4.0" }
& powershell.exe -NoProfile -Command '"powershell.exe shim ok"'
git --version
git init -q C:\t
git -C C:\t submodule foreach --recursive 'sh -c "true"'
if ($LASTEXITCODE) { throw "git submodule failed: $LASTEXITCODE" }
docker --version
& C:\actions-runner\bin\Runner.Listener.exe --version
# The disk-space hook: set as the job-started hook, passes a tiny threshold and fails an impossible one. C:\ is the
# container's sandbox here, which is fine for checking that the hook runs; the fleet points it at the probe volume.
if ($env:ACTIONS_RUNNER_HOOK_JOB_STARTED -ne 'C:\actions-runner\job-started.ps1') { throw "hook not set: $env:ACTIONS_RUNNER_HOOK_JOB_STARTED" }
& $env:ACTIONS_RUNNER_HOOK_JOB_STARTED -ProbePath C:\ -MinFreeGB 0.001
if ($LASTEXITCODE) { throw "disk hook failed a tiny threshold: $LASTEXITCODE" }
$low = & $env:ACTIONS_RUNNER_HOOK_JOB_STARTED -ProbePath C:\ -MinFreeGB 1000000000
if ($LASTEXITCODE -ne 1 -or -not ($low -match '::error title=Not enough disk space')) { throw "disk hook passed an impossible threshold: $low" }
'disk hook ok'
'@
# Encoded so quotes survive the trip through docker's command line
$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
$out = docker run --rm --entrypoint 'C:\Program Files\PowerShell\7\pwsh.exe' $Image -NoProfile -OutputFormat Text -EncodedCommand $encoded
$code = $LASTEXITCODE
$out | Write-Host
if ($code) { throw "smoke test failed: $code" }
if (-not ($out -match 'powershell.exe shim ok')) { throw 'powershell.exe shim missing' }
if (-not ($out -match 'disk hook ok')) { throw 'disk hook check missing' }
