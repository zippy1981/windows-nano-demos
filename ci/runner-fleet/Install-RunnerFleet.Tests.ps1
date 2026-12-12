<#
.SYNOPSIS
Pester tests for Install-RunnerFleet.ps1.
.DESCRIPTION
Mocks curl.exe, so nothing is downloaded. A small zip built in the test drive stands in for the release, and the
test passes its SHA-256 as -Sha256.
.EXAMPLE
Invoke-Pester -Path ./ci/runner-fleet/Install-RunnerFleet.Tests.ps1
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'The curl.exe mock records its calls where the script can see them')]
[CmdletBinding()]
param()

BeforeAll {
    $script:installer = Join-Path $PSScriptRoot 'Install-RunnerFleet.ps1'

    # A release zip with the layout of the real one: RunnerFleet/RunnerFleet.psd1 and friends
    $script:staging = Join-Path ([IO.Path]::GetTempPath()) "install-runnerfleet-tests-$([guid]::NewGuid().ToString('n'))"
    $module = Join-Path $script:staging 'src\RunnerFleet'
    New-Item -ItemType Directory -Path $module -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $module 'RunnerFleet.psd1') -Value "@{ ModuleVersion = '9.9.9' }"
    $script:releaseZip = Join-Path $script:staging 'RunnerFleet-9.9.9.zip'
    Compress-Archive -Path $module -DestinationPath $script:releaseZip
    $script:releaseHash = (Get-FileHash -LiteralPath $script:releaseZip -Algorithm SHA256).Hash.ToLowerInvariant()
    $script:otherHash = ('0' * 63) + '1'

    $global:InstallerDownloads = [Collections.Generic.List[string]]::new()
    $global:InstallerZip = $script:releaseZip
}

AfterAll {
    Remove-Item -LiteralPath $script:staging -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Variable InstallerDownloads, InstallerZip -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Install-RunnerFleet.ps1' {
    BeforeEach {
        $global:InstallerDownloads.Clear()
        $global:InstallerZip = $script:releaseZip
        $script:dest = Join-Path $TestDrive "install-$([guid]::NewGuid().ToString('n'))"
        # curl.exe -o <file> <url>: copy the stand-in release to <file> and record the url
        Mock curl.exe {
            $global:InstallerDownloads.Add($args[-1])
            Copy-Item -LiteralPath $global:InstallerZip -Destination $args[[array]::IndexOf($args, '-o') + 1]
            $global:LASTEXITCODE = 0
        }
    }

    It 'downloads the release, checks the hash, unpacks it and returns the module path' {
        $path = & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest
        $path | Should -Be (Join-Path $script:dest '9.9.9\RunnerFleet')
        Test-Path (Join-Path $path 'RunnerFleet.psd1') | Should -BeTrue
        $global:InstallerDownloads | Should -Be @('https://github.com/kothar-hq/windows-runner-fleet/releases/download/v9.9.9/RunnerFleet-9.9.9.zip')
        Get-ChildItem -LiteralPath (Join-Path $script:dest '9.9.9') -Filter '*.partial' | Should -BeNullOrEmpty
    }

    It 'throws on a bad hash and deletes the download' {
        { & $script:installer -Version 9.9.9 -Sha256 $script:otherHash -Destination $script:dest } |
            Should -Throw '*failed its SHA-256 check*'
        Get-ChildItem -LiteralPath $script:dest -Recurse -File | Should -BeNullOrEmpty
    }

    It 'throws when the download fails' {
        Mock curl.exe { $global:LASTEXITCODE = 22 }
        { & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest } |
            Should -Throw '*downloading*failed*22*'
        Get-ChildItem -LiteralPath $script:dest -Recurse -File | Should -BeNullOrEmpty
    }

    It 'reuses an install whose hash still matches' {
        $first = & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest
        $second = & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest
        $second | Should -Be $first
        Should -Invoke curl.exe -Times 1 -Exactly
    }

    It 'downloads again when the kept zip no longer matches the pin' {
        $null = & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest
        Add-Content -LiteralPath (Join-Path $script:dest '9.9.9\RunnerFleet-9.9.9.zip') -Value 'tampered'
        $null = & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest
        Should -Invoke curl.exe -Times 2 -Exactly
    }

    It 'downloads again with -Force' {
        $null = & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest
        $null = & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest -Force
        Should -Invoke curl.exe -Times 2 -Exactly
    }

    It 'throws when the zip has no module in it' {
        $empty = Join-Path $script:staging 'empty'
        New-Item -ItemType Directory -Path (Join-Path $empty 'other') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $empty 'other\x.txt') -Value 'x'
        $emptyZip = Join-Path $script:staging 'empty.zip'
        Compress-Archive -Path (Join-Path $empty 'other') -DestinationPath $emptyZip
        $emptyHash = (Get-FileHash -LiteralPath $emptyZip -Algorithm SHA256).Hash.ToLowerInvariant()
        $global:InstallerZip = $emptyZip
        { & $script:installer -Version 9.9.9 -Sha256 $emptyHash -Destination $script:dest } | Should -Throw '*no RunnerFleet*'
    }

    It 'rejects a version or hash that is not in the expected form' {
        { & $script:installer -Version latest -Destination $script:dest } | Should -Throw
        { & $script:installer -Sha256 ABC -Destination $script:dest } | Should -Throw
    }

    Context 'RUNNERFLEET_VERSION and RUNNERFLEET_SHA256' {
        AfterEach { Remove-Item Env:RUNNERFLEET_VERSION, Env:RUNNERFLEET_SHA256 -ErrorAction SilentlyContinue }

        It 'installs the release they name instead of the pin, with a warning' {
            $env:RUNNERFLEET_VERSION = '9.9.9'
            $env:RUNNERFLEET_SHA256 = $script:releaseHash
            $path = & $script:installer -Destination $script:dest -WarningVariable warnings 3>$null
            $path | Should -Be (Join-Path $script:dest '9.9.9\RunnerFleet')
            $global:InstallerDownloads | Should -Be @('https://github.com/kothar-hq/windows-runner-fleet/releases/download/v9.9.9/RunnerFleet-9.9.9.zip')
            ($warnings -join ' ') | Should -Match 'Installing RunnerFleet 9\.9\.9 from RUNNERFLEET_VERSION'
        }

        It 'still checks the download against RUNNERFLEET_SHA256' {
            $env:RUNNERFLEET_VERSION = '9.9.9'
            $env:RUNNERFLEET_SHA256 = $script:otherHash
            { & $script:installer -Destination $script:dest 3>$null } | Should -Throw '*failed its SHA-256 check*'
        }

        It 'refuses <Set> alone' -ForEach @(@{ Set = 'RUNNERFLEET_VERSION'; Value = '9.9.9' }, @{ Set = 'RUNNERFLEET_SHA256'; Value = ('a' * 64) }) {
            Set-Item -Path "Env:$Set" -Value $Value
            { & $script:installer -Destination $script:dest } | Should -Throw '*only together*'
            $global:InstallerDownloads | Should -BeNullOrEmpty
        }

        It 'refuses a malformed <Name>' -ForEach @(
            @{ Name = 'version'; Version = '9.9'; Sha256 = ('a' * 64); Message = '*not X.Y.Z*' }
            @{ Name = 'hash'; Version = '9.9.9'; Sha256 = ('A' * 64); Message = '*64 lower-case hex*' }
        ) {
            $env:RUNNERFLEET_VERSION = $Version
            $env:RUNNERFLEET_SHA256 = $Sha256
            { & $script:installer -Destination $script:dest } | Should -Throw $Message
            $global:InstallerDownloads | Should -BeNullOrEmpty
        }

        It 'lets -Version and -Sha256 win over them' {
            $env:RUNNERFLEET_VERSION = '1.2.3'
            $env:RUNNERFLEET_SHA256 = ('b' * 64)
            $path = & $script:installer -Version 9.9.9 -Sha256 $script:releaseHash -Destination $script:dest
            $path | Should -Be (Join-Path $script:dest '9.9.9\RunnerFleet')
        }
    }
}
