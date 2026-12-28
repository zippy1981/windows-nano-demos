<#
.SYNOPSIS
Smoke tests a built windows-nano-lessmsi image by extracting the MSI of each application this repository puts in a
container, and of PowerShell.
.DESCRIPTION
Each version is the one that application's Dockerfile pins, so a bump there is tested here with no second edit.
PowerShell's version is the one in the PowerShell base image. Applications whose releases have no MSI (PHP, Git, Helix,
Microsoft Edit, the SQLite ODBC driver and others) are not tested.
.EXAMPLE
./nano-server/nano-server-lessmsi/smoke-test.ps1 -Image windows-nano-lessmsi:2025
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Image,
    [string]$PowerShellImage = 'zippy1981/nanoserver-base:ltsc2025-pwshlts'
)
$ErrorActionPreference = 'Stop'
$repo = Join-Path $PSScriptRoot '../..'

# The literal value of NAME= in a Dockerfile, skipping comments and references such as NAME=${NAME}
function Get-Pin([string]$Folder, [string]$Name) {
    foreach ($line in Get-Content (Join-Path $repo "$Folder/Dockerfile")) {
        if ($line -notmatch '^\s*#' -and $line -match "\b$Name=([^\s`"'\\`$]+)") { return $Matches[1] }
    }
    throw "$Name is not set in $Folder/Dockerfile"
}

$go = Get-Pin 'nano-server/nano-server-go' 'GO_VERSION'
$node = Get-Pin 'nano-server/nano-server-php' 'NODE_VERSION'
$pandoc = Get-Pin 'nano-server/nano-server-pandoc' 'PANDOC_VERSION'
$rust = Get-Pin 'nano-server/nano-server-rust' 'RUST_VERSION'
$openssh = Get-Pin 'nano-server/nano-server-ssh' 'OPENSSH_VERSION'
$mysql = Get-Pin 'nano-server/nano-server-mysql' 'MYSQL_VERSION'
$mysqlSeries = $mysql -replace '\.\d+$'
$farBuild = Get-Pin 'server-core/server-core-far' 'FAR_BUILD'
$farDate = Get-Pin 'server-core/server-core-far' 'FAR_DATE'

$pwsh = "$(docker run --rm $PowerShellImage pwsh -NoProfile -Command '$PSVersionTable.PSVersion.ToString()')".Trim()
if ($LASTEXITCODE -or $pwsh -notmatch '^\d+\.\d+\.\d+$') { throw "could not read the PowerShell version from ${PowerShellImage}: $pwsh" }

$github = 'https://github.com'
# Name, MSI URL, and a program the extracted files must include
$apps = @(
    , @('PowerShell', "$github/PowerShell/PowerShell/releases/download/v$pwsh/PowerShell-$pwsh-win-x64.msi", 'pwsh.exe')
    , @('Go', "https://go.dev/dl/go$go.windows-amd64.msi", 'go.exe')
    , @('Node.js', "https://nodejs.org/dist/v$node/node-v$node-x64.msi", 'node.exe')
    , @('Pandoc', "$github/jgm/pandoc/releases/download/$pandoc/pandoc-$pandoc-windows-x86_64.msi", 'pandoc.exe')
    , @('Rust', "https://static.rust-lang.org/dist/rust-$rust-x86_64-pc-windows-msvc.msi", 'rustc.exe')
    , @('OpenSSH', "$github/PowerShell/Win32-OpenSSH/releases/download/$openssh/OpenSSH-Win64-v$($openssh -replace 'p.*$').msi", 'sshd.exe')
    , @('MySQL', "https://cdn.mysql.com/Downloads/MySQL-$mysqlSeries/mysql-$mysql-winx64.msi", 'mysqld.exe')
    , @('Far Manager', "https://www.farmanager.com/files/Far30b$farBuild.x64.$farDate.msi", 'Far.exe')
)

# Every MSI is tried, so one run reports all that fail. The runner is itself a container, so the test script is
# docker cp'd into a created container instead of bind mounted.
$failed = @()
foreach ($app in $apps) {
    $name, $url, $expect = $app
    Write-Host "== $name $url"
    $container = "lessmsi-smoke-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
    $found = Join-Path ([IO.Path]::GetTempPath()) "$container.bin"
    try {
        docker create --memory 4g --name $container $Image "C:\Users\ContainerUser\msi-test\expand-msi.cmd $url $expect" | Out-Null
        if ($LASTEXITCODE) { throw "docker create failed: $LASTEXITCODE" }
        docker cp "$PSScriptRoot/test" "$($container):C:\Users\ContainerUser\msi-test"
        if ($LASTEXITCODE) { throw "docker cp failed: $LASTEXITCODE" }
        docker start -a $container | Select-Object -Last 15 | Out-Host
        if ($LASTEXITCODE) { $failed += $name; continue }

        # The image has no PowerShell, so the extracted program is checked out here
        docker cp "$($container):C:\Users\ContainerUser\found.bin" $found
        if ($LASTEXITCODE) { throw "docker cp failed: $LASTEXITCODE" }
        $magic = -join [char[]]((Get-Content -LiteralPath $found -AsByteStream -TotalCount 2))
        if ($magic -cne 'MZ') { Write-Host "$expect is not a Windows executable"; $failed += $name }
    }
    finally {
        Remove-Item -LiteralPath $found -ErrorAction SilentlyContinue
        docker rm -f $container 2>$null | Out-Null
    }
}
if ($failed) { throw "lessmsi could not extract: $($failed -join ', ')" }
Write-Host "lessmsi extracted all $($apps.Count) MSIs"
