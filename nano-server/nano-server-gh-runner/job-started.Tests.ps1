<#
.SYNOPSIS
Pester tests for job-started.ps1, the runner's disk-space hook.
.DESCRIPTION
Mocks the free-space reading, so the tests run anywhere and never depend on the real disk.
.EXAMPLE
Invoke-Pester -Path ./nano-server/nano-server-gh-runner/job-started.Tests.ps1
#>
[CmdletBinding()]
param()

BeforeAll {
    $script:hook = Join-Path $PSScriptRoot 'job-started.ps1'

    # A stand-in so Pester can mock the hook's own Get-FreeSpaceByte: a mock is an alias, and an alias wins over the
    # function of the same name the hook defines when it runs.
    function Get-FreeSpaceByte {
        param([string]$Path)
        throw "not mocked: $Path"
    }

    function Invoke-Hook {
        param([hashtable]$Parameters = @{})
        $global:LASTEXITCODE = 0
        $script:output = @(& $script:hook -ProbePath $TestDrive @Parameters) -join "`n"
        $script:exitCode = $LASTEXITCODE
    }
}

Describe 'job-started.ps1' {
    BeforeEach {
        Remove-Item Env:FLEET_MIN_FREE_GB, Env:FLEET_DISK_PROBE -ErrorAction SilentlyContinue
    }

    Context 'with enough space' {
        BeforeEach { Mock Get-FreeSpaceByte { 25GB } }

        It 'passes above the threshold and says how much is free' {
            Invoke-Hook @{ MinFreeGB = '20' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Match 'Disk check: 25 GB free .*minimum 20 GB'
            $script:output | Should -Not -Match '::error'
        }

        It 'passes exactly at the threshold' {
            Mock Get-FreeSpaceByte { 20GB }
            Invoke-Hook @{ MinFreeGB = '20' }
            $script:exitCode | Should -Be 0
        }

        It 'defaults to 20 GB' {
            Mock Get-FreeSpaceByte { 19GB }
            Invoke-Hook
            $script:exitCode | Should -Be 1
            $script:output | Should -Match 'minimum of 20 GB'
        }

        It 'reads the threshold from FLEET_MIN_FREE_GB' {
            $env:FLEET_MIN_FREE_GB = '30'
            & $script:hook -ProbePath $TestDrive | Out-Null
            $LASTEXITCODE | Should -Be 1
        }
    }

    Context 'below the threshold' {
        BeforeEach { Mock Get-FreeSpaceByte { 25GB } }

        It 'fails the job with an ::error annotation that says how much is free' {
            Mock Get-FreeSpaceByte { 10.5GB }
            Invoke-Hook @{ MinFreeGB = '20' }
            $script:exitCode | Should -Be 1
            $script:output | Should -Match '^::error title=Not enough disk space::Only 10\.5 GB is free'
            $script:output | Should -Match 'minimum of 20 GB'
        }

        It 'accepts fractional thresholds' {
            Mock Get-FreeSpaceByte { 1GB }
            Invoke-Hook @{ MinFreeGB = '1.5' }
            $script:exitCode | Should -Be 1
        }
    }

    Context 'configuration' {
        BeforeEach { Mock Get-FreeSpaceByte { 25GB } }

        It 'is off when the threshold is 0, without reading the disk' {
            Invoke-Hook @{ MinFreeGB = '0' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Match 'off'
            Should -Invoke Get-FreeSpaceByte -Times 0
        }

        It 'fails on a threshold of <Value>' -ForEach @(
            @{ Value = 'twenty' }
            @{ Value = '-5' }
            @{ Value = 'NaN' }
            @{ Value = 'Infinity' }
        ) {
            Invoke-Hook @{ MinFreeGB = $Value }
            $script:exitCode | Should -Be 1
            $script:output | Should -Match '::error title=Bad FLEET_MIN_FREE_GB::'
            Should -Invoke Get-FreeSpaceByte -Times 0
        }

        It 'warns and lets the job run when the probe is missing' {
            $global:LASTEXITCODE = 0
            $out = & $script:hook -ProbePath (Join-Path $TestDrive 'missing') -MinFreeGB 20
            $LASTEXITCODE | Should -Be 0
            ($out -join "`n") | Should -Match '::warning title=Disk check skipped::'
        }

        It 'reads the probe path from FLEET_DISK_PROBE' {
            $env:FLEET_DISK_PROBE = Join-Path $TestDrive 'elsewhere'
            $global:LASTEXITCODE = 0
            $out = & $script:hook -MinFreeGB 20
            ($out -join "`n") | Should -Match ([regex]::Escape($env:FLEET_DISK_PROBE))
        }

        It 'warns and lets the job run when the reading fails' {
            Mock Get-FreeSpaceByte { throw 'device not ready' }
            Invoke-Hook @{ MinFreeGB = '20' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Match '::warning title=Disk check skipped::.*device not ready'
        }
    }

    Context 'the real reading' -Skip:(-not $IsWindows) {
        It 'reads the free space of a real folder' {
            Invoke-Hook @{ MinFreeGB = '0.001' }
            $script:exitCode | Should -Be 0
        }

        It 'fails a threshold no disk meets' {
            Invoke-Hook @{ MinFreeGB = '1000000000' }
            $script:exitCode | Should -Be 1
        }
    }
}
