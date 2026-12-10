<#
.SYNOPSIS
Turns a failed docker build or smoke test log into one GitHub error annotation and a short step summary.
.DESCRIPTION
build-windows-image.yml tees the output of docker build and of smoke-test.ps1 to a file and calls this script when
the command fails. The script prints one `::error` workflow command (the annotation) to stdout and appends a
Markdown block to the step summary. The annotation names the Dockerfile step that failed (`Step 8/18 : RUN ...`),
the exit code in decimal and hex, and a hint for the codes in exit-code-hints.json, the same table scripts/ci_triage.py
uses. The summary adds the last meaningful lines of the log, without the pull-progress noise.
.PARAMETER Kind
build for docker build output, smoke for a smoke test's output.
.PARAMETER LogPath
The file the command's output was tee'd to.
.PARAMETER ExitCode
The command's exit code. For a build, the code in Docker's "returned a non-zero code: N" line wins over it, because
that is the failed command's code and the exit code of docker build itself is only ever 1.
.PARAMETER Label
What to put in the annotation title, for example ltsc2019.
.PARAMETER Message
For smoke tests, the message of the exception the smoke test threw.
.PARAMETER SummaryPath
The step summary file. Defaults to GITHUB_STEP_SUMMARY; nothing is written when neither is set.
.EXAMPLE
./scripts/Write-BuildFailure.ps1 -Kind build -LogPath build.log -ExitCode $LASTEXITCODE -Label ltsc2022
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('build', 'smoke')][string]$Kind,
    [Parameter(Mandatory)][string]$LogPath,
    [int64]$ExitCode = 0,
    [string]$Label = '',
    [string]$Message = '',
    [string]$SummaryPath = $env:GITHUB_STEP_SUMMARY,
    [int]$TailLines = 20
)
$ErrorActionPreference = 'Stop'

$ansi = "$([char]27)\[[0-9;]*[A-Za-z]"
# Pull progress, layer ids and blank lines carry no information about why a build failed
$noise = '^[0-9a-f]{12}: (Pulling fs layer|Already exists|Waiting|Verifying Checksum|Download complete|Pull complete|Extracting|Downloading)|^ ---> (Running in |Removed intermediate container |[0-9a-f]{12}$)|^Sending build context|^\s*$'

function Format-Short([string]$Text, [int]$Head = 200, [int]$Tail = 90) {
    if ($Text.Length -le $Head + $Tail + 5) { return $Text }
    if ($Tail -le 0) { return "$($Text.Substring(0, $Head))..." }
    "$($Text.Substring(0, $Head)) ... $($Text.Substring($Text.Length - $Tail))"
}

function ConvertTo-AnnotationText([string]$Text) {
    $Text.Replace('%', '%25').Replace("`r", '%0D').Replace("`n", '%0A')
}

function Get-ExitCodeHint([int64]$Code) {
    # -1073741515 and 3221225781 are the same NTSTATUS: normalise the negative form
    $unsigned = if ($Code -lt 0) { $Code + 4294967296 } else { $Code }
    $hex = if ($unsigned -lt 256) { '0x{0:X}' -f $unsigned } else { '0x{0:X8}' -f $unsigned }
    $entry = Get-Content -Raw (Join-Path $PSScriptRoot 'exit-code-hints.json') | ConvertFrom-Json |
        Where-Object { [Convert]::ToUInt32($_.code, 16) -eq $unsigned }
    [pscustomobject]@{ Hex = $hex; Name = $entry.name; Hint = $entry.hint }
}

$lines = @(Get-Content -Path $LogPath -ErrorAction SilentlyContinue | ForEach-Object { $_ -replace $ansi, '' })
$meaningful = @($lines | Where-Object { $_ -notmatch $noise })

# A failed command's own code, as the tools print it
$code = $ExitCode
$found = @($meaningful) + @($Message) | Where-Object { $_ } | ForEach-Object {
    if ($_ -match 'returned a non-zero code: (-?\d+)|exit code: (-?\d+)|exited with (-?\d+)') {
        [int64]($Matches[1], $Matches[2], $Matches[3] | Where-Object { $_ } | Select-Object -First 1)
    }
} | Select-Object -Last 1
if ($null -ne $found) { $code = $found }

$what = if ($Kind -eq 'build') { 'docker build' } else { 'smoke test' }
$title = "$what failed" + $(if ($Label) { " ($Label)" } else { '' })
$detail = @()
$step = $null
if ($Kind -eq 'build') {
    # Classic builder ("Step 8/18 : RUN ...") or BuildKit ("#8 [5/12] RUN ...")
    $step = $meaningful | Where-Object { $_ -match '^Step \d+/\d+ : |^#\d+ \[(\S+ )?\d+/\d+\] ' } | Select-Object -Last 1
    if ($step) { $detail += "$(Format-Short $step 160 0) failed" } else { $detail += 'the build failed before or outside any Dockerfile step' }
} elseif ($Message) {
    $detail += Format-Short $Message
} elseif ($meaningful) {
    $detail += Format-Short $meaningful[-1]
}
$hint = $null
if ($code) {
    $hint = Get-ExitCodeHint $code
    $detail += "with exit code $code ($($hint.Hex))" + $(if ($hint.Name -and $hint.Name -ne 'exit 255') { " $($hint.Name)" } else { '' })
}
$text = ($detail -join ' ') + '.'
if ($hint.Hint) { $text += " $($hint.Hint)" }

$escapedTitle = (ConvertTo-AnnotationText $title).Replace(':', '%3A').Replace(',', '%2C')
Write-Output "::error title=$escapedTitle::$(ConvertTo-AnnotationText $text)"

if ($SummaryPath) {
    $summary = @("### :x: $title", '', $text, '', "Last $TailLines lines of output:", '', '```text')
    $summary += $meaningful | Select-Object -Last $TailLines | ForEach-Object { Format-Short $_ }
    $summary += '```', ''
    Add-Content -Path $SummaryPath -Value $summary
}
