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
        Remove-Item Env:FLEET_MIN_FREE_GB, Env:FLEET_WARN_FREE_GB, Env:FLEET_DISK_PROBE -ErrorAction SilentlyContinue
    }

    Context 'with enough space' {
        BeforeEach { Mock Get-FreeSpaceByte { 25GB } }

        It 'passes above the threshold and says how much is free' {
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '20' }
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

    Context 'the warning band' {
        It 'says nothing extra above both thresholds' {
            Mock Get-FreeSpaceByte { 45GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '40' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Match '^Disk check: 45 GB free'
            $script:output | Should -Not -Match '::(warning|error)'
        }

        It 'passes exactly at the warning level without warning' {
            Mock Get-FreeSpaceByte { 40GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '40' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Not -Match '::warning'
        }

        It 'warns and lets the job run between the minimum and the warning level' {
            Mock Get-FreeSpaceByte { 30.5GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '40' }
            $script:exitCode | Should -Be 0
            $script:output | Should -BeExactly "::warning title=Low disk space::30.5 GB free on the runner host's Docker data-root drive, below the warning level of 40 GB (FLEET_WARN_FREE_GB). Jobs start failing below 20 GB."
        }

        It 'warns at exactly the minimum' {
            Mock Get-FreeSpaceByte { 20GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '40' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Match '^::warning title=Low disk space::20 GB free'
        }

        It 'defaults the warning level to 40 GB' {
            Mock Get-FreeSpaceByte { 39GB }
            Invoke-Hook @{ MinFreeGB = '20' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Match 'warning level of 40 GB'
        }

        It 'gives only the error below the minimum, not the warning too' {
            Mock Get-FreeSpaceByte { 10GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '40' }
            $script:exitCode | Should -Be 1
            $script:output | Should -Match '^::error title=Not enough disk space::'
            $script:output | Should -Not -Match '::warning'
        }

        It 'turns the warning off with 0' {
            Mock Get-FreeSpaceByte { 25GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '0' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Not -Match '::warning'
        }

        It 'has no warning band when the warning level is <Warn> and the minimum 20' -ForEach @(
            @{ Warn = '20' }
            @{ Warn = '10' }
        ) {
            Mock Get-FreeSpaceByte { 15GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = $Warn }
            $script:exitCode | Should -Be 1
            $script:output | Should -Match '^::error title=Not enough disk space::'
            $script:output | Should -Not -Match '::warning'
        }

        It 'does not warn above the minimum when the warning level is below it' {
            Mock Get-FreeSpaceByte { 25GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '15' }
            $script:exitCode | Should -Be 0
            $script:output | Should -Not -Match '::warning'
        }

        It 'fails on a warning level of <Value>' -ForEach @(
            @{ Value = 'forty' }
            @{ Value = '-5' }
            @{ Value = 'NaN' }
            @{ Value = 'Infinity' }
        ) {
            Mock Get-FreeSpaceByte { 25GB }
            Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = $Value }
            $script:exitCode | Should -Be 1
            $script:output | Should -Match '::error title=Bad FLEET_WARN_FREE_GB::'
            Should -Invoke Get-FreeSpaceByte -Times 0
        }

        It 'parses the warning level with the invariant culture' {
            Mock Get-FreeSpaceByte { 30GB }
            $previous = [Globalization.CultureInfo]::CurrentCulture
            try {
                [Globalization.CultureInfo]::CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('de-DE')
                Invoke-Hook @{ MinFreeGB = '20'; WarnFreeGB = '35.5' }
            }
            finally {
                [Globalization.CultureInfo]::CurrentCulture = $previous
            }
            $script:exitCode | Should -Be 0
            $script:output | Should -Match 'warning level of 35\.5 GB'
        }

        It 'reads the warning level from FLEET_WARN_FREE_GB' {
            Mock Get-FreeSpaceByte { 30GB }
            $env:FLEET_WARN_FREE_GB = '50'
            $global:LASTEXITCODE = 0
            $out = (& $script:hook -ProbePath $TestDrive -MinFreeGB 20) -join "`n"
            $LASTEXITCODE | Should -Be 0
            $out | Should -Match 'warning level of 50 GB'
        }

        It 'fails on a bad FLEET_WARN_FREE_GB from the environment' {
            Mock Get-FreeSpaceByte { 30GB }
            $env:FLEET_WARN_FREE_GB = 'lots'
            $global:LASTEXITCODE = 0
            $out = (& $script:hook -ProbePath $TestDrive -MinFreeGB 20) -join "`n"
            $LASTEXITCODE | Should -Be 1
            $out | Should -Match '::error title=Bad FLEET_WARN_FREE_GB::'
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
