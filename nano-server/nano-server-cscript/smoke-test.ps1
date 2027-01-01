<#
.SYNOPSIS
Smoke tests a built windows-nano-cscript image with the scripts in tests/. Throws on failure.
.DESCRIPTION
The first line of each script holds its expected exit code and output: expect <code or error>|<lines joined by ~>.
Each script gets the arguments: one "two words" /k:v, and the line "typed" on standard input.
.EXAMPLE
./nano-server/nano-server-cscript/smoke-test.ps1 -Image windows-nano-cscript:2025
.EXAMPLE
./nano-server/nano-server-cscript/smoke-test.ps1 -Image mcr.microsoft.com/windows/servercore:ltsc2022-amd64

Checks the expectations against Microsoft's own cscript.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Image
)
$ErrorActionPreference = 'Stop'

$name = 'cscript-smoke-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$folder = Join-Path ([IO.Path]::GetTempPath()) $name
$scripts = Get-ChildItem (Join-Path $PSScriptRoot 'tests/*') -Include *.vbs, *.js
try {
    New-Item -ItemType Directory $folder | Out-Null
    $scripts | Copy-Item -Destination $folder
    Set-Content (Join-Path $folder 'typed.txt') 'typed'
    $commands = foreach ($script in $scripts) {
        "echo ==begin $($script.Name)"
        "cscript.exe //nologo C:\smoke\$($script.Name) one ""two words"" /k:v <C:\smoke\typed.txt 2>""%TEMP%\stderr.txt"""
        'echo ==exit %errorlevel%'
        'type "%TEMP%\stderr.txt"'
    }
    Set-Content (Join-Path $folder 'run.cmd') (@('@echo off') + $commands)

    # Copy the scripts in before starting the container. The workspace is never bind-mounted into containers.
    docker create --name $name --entrypoint cmd.exe $Image /c C:\smoke\run.cmd | Out-Host
    if ($LASTEXITCODE) { throw "docker create failed: $LASTEXITCODE" }
    docker cp $folder "${name}:C:\smoke" | Out-Host
    if ($LASTEXITCODE) { throw "docker cp failed: $LASTEXITCODE" }
    $log = (docker start -a $name) -join "`n"
    if ($LASTEXITCODE) { throw "the test container exited with ${LASTEXITCODE}: $log" }

    $failed = foreach ($script in $scripts) {
        if ((Get-Content $script -TotalCount 1) -notmatch 'expect (error|\d+)\|(.*)$') { throw "$script has no expect line" }
        $wantCode, $wantOutput = $Matches[1], $Matches[2]
        $pattern = '(?s)==begin ' + [regex]::Escape($script.Name) + '\n(.*?)==exit (-?\d+)(.*?)(?===begin|$)'
        $result = [regex]::Match($log, $pattern)
        $output = $result.Groups[1].Value.Trim() -replace '\n', '~'
        $code = $result.Groups[2].Value
        $codeOk = if ($wantCode -eq 'error') { $code -ne '0' } else { $code -eq $wantCode }
        $ok = $result.Success -and $codeOk -and $output -ceq $wantOutput
        Write-Host "$($ok ? 'ok  ' : 'FAIL') $($script.Name): exit $code, output [$output] $($result.Groups[3].Value.Trim())"
        if (-not $ok) { $script.Name }
    }
    if ($failed) { throw "failed: $($failed -join ', ')" }
}
finally {
    docker rm -f $name 2>&1 | Out-Null
    Remove-Item -Recurse -Force $folder -ErrorAction SilentlyContinue
}
