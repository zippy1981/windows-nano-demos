<#
.SYNOPSIS
Smoke tests a built windows-nano-antiword image by converting the hello.doc fixture to text. Throws on failure.
.EXAMPLE
./nano-server/nano-server-antiword/smoke-test.ps1 -Image windows-nano-antiword:2025
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Image
)
$ErrorActionPreference = 'Stop'

$fixture = Join-Path $PSScriptRoot 'hello.doc'
$name = 'antiword-smoke-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
try {
    # Copy the fixture in before starting the container. The workspace is never bind-mounted into containers.
    docker create --name $name $Image 'antiword C:\hello.doc' | Out-Host
    if ($LASTEXITCODE) { throw "docker create failed: $LASTEXITCODE" }
    docker cp $fixture "${name}:C:\hello.doc" | Out-Host
    if ($LASTEXITCODE) { throw "docker cp failed: $LASTEXITCODE" }
    $out = docker start -a $name
    $code = $LASTEXITCODE
    $out | Write-Host
    if ($code) { throw "antiword exited with $code" }
    $text = $out -join "`n"
    foreach ($expected in 'Hello from antiword on Windows Nano Server.', 'tiny test document') {
        if ($text -notmatch [regex]::Escape($expected)) { throw "antiword output is missing: $expected" }
    }
}
finally {
    docker rm -f $name 2>&1 | Out-Null
}
