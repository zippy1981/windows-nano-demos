<#
.SYNOPSIS
Pester tests for Test-FleetDiskSpace.ps1 and the disk check in the fleet's start and scale scripts.
.DESCRIPTION
Mocks docker, gh and Get-PSDrive, so nothing starts, stops or registers, and the real disk doesn't matter.
.EXAMPLE
Invoke-Pester -Path ./ci/runner-fleet/Test-FleetDiskSpace.Tests.ps1
#>
[CmdletBinding()]
param()

BeforeAll {
    $script:check = Join-Path $PSScriptRoot 'Test-FleetDiskSpace.ps1'
    $script:saved = @{}
    foreach ($name in 'FLEET_MIN_FREE_GB', 'RUNNER_REPO', 'RUNNER_NAME_PREFIX', 'RUNNER_IMAGE', 'CACHE_IMAGE', 'CACHE_ROOT',
        'FLEET_PROJECT', 'FLEET_NETWORK', 'CACHE_IP') {
        $script:saved[$name] = [Environment]::GetEnvironmentVariable($name)
    }
}

AfterAll {
    foreach ($name in $script:saved.Keys) { [Environment]::SetEnvironmentVariable($name, $script:saved[$name]) }
}

Describe 'Test-FleetDiskSpace.ps1' {
    BeforeEach {
        Remove-Item Env:FLEET_MIN_FREE_GB -ErrorAction SilentlyContinue
        Mock docker { $global:LASTEXITCODE = 0; 'D:\docker-data' }
        Mock Get-PSDrive { [pscustomobject]@{ Free = 25GB } }
    }

    It 'measures the drive of docker info''s data root' {
        $result = & $script:check -MinFreeGB 20
        $result.DockerRootDir | Should -Be 'D:\docker-data'
        $result.Drive | Should -Be 'D'
        $result.FreeGB | Should -Be 25
        $result.Enough | Should -BeTrue
        Should -Invoke Get-PSDrive -ParameterFilter { $Name -eq 'D' }
    }

    It 'is enough exactly at the minimum' {
        Mock Get-PSDrive { [pscustomobject]@{ Free = 20GB } }
        (& $script:check -MinFreeGB 20).Enough | Should -BeTrue
    }

    It 'is not enough below the minimum, and says how much is free' {
        Mock Get-PSDrive { [pscustomobject]@{ Free = 0.02GB } }
        $result = & $script:check -MinFreeGB 20
        $result.Enough | Should -BeFalse
        $result.Message | Should -Match 'only 0\.02 GB free on D:.*below the minimum of 20 GB'
    }

    It 'defaults to 20 GB, or FLEET_MIN_FREE_GB' {
        Mock Get-PSDrive { [pscustomobject]@{ Free = 19GB } }
        (& $script:check).MinFreeGB | Should -Be 20
        $env:FLEET_MIN_FREE_GB = '10'
        (& $script:check).Enough | Should -BeTrue
    }

    It 'is off at 0' {
        Mock Get-PSDrive { [pscustomobject]@{ Free = 0 } }
        $result = & $script:check -MinFreeGB 0
        $result.Enough | Should -BeTrue
        $result.Message | Should -Match 'off'
    }

    It 'skips docker when given the data root' {
        (& $script:check -DockerRootDir 'E:\docker').Drive | Should -Be 'E'
        Should -Invoke docker -Times 0
    }

    It 'throws when docker is unavailable' {
        Mock docker { $global:LASTEXITCODE = 1 }
        { & $script:check -MinFreeGB 20 } | Should -Throw '*docker info failed*'
    }

    It 'throws on a minimum of <Value>' -ForEach @(
        @{ Value = 'lots' }
        @{ Value = '-1' }
        @{ Value = 'NaN' }
    ) {
        { & $script:check -MinFreeGB $Value } | Should -Throw '*must be a number of GB*'
    }
}

Describe 'callers refuse to start runners when the disk is low' {
    BeforeEach {
        Mock Get-PSDrive { [pscustomobject]@{ Free = 5GB } }
        Mock gh { throw 'gh must not be called' }
        # docker info gives the data root; docker ps, network inspect and image inspect succeed with no output.
        Mock docker {
            $global:LASTEXITCODE = 0
            if ($args[0] -eq 'info') { 'C:\ProgramData\docker' }
        }
    }

    Context 'Start-RunnerFleet.ps1' {
        BeforeAll { $script:start = Join-Path $PSScriptRoot 'Start-RunnerFleet.ps1' }

        It 'refuses below the minimum' {
            { & $script:start -ComposeExe 'compose.exe' -MinFreeGB 20 -WhatIf } | Should -Throw '*only 5 GB free*-SkipDiskCheck*'
        }

        It 'warns and goes on with -SkipDiskCheck' {
            & $script:start -ComposeExe 'compose.exe' -MinFreeGB 20 -SkipDiskCheck -WhatIf -WarningVariable warned 3>$null
            $warned | Should -Match 'Starting anyway'
        }

        It 'passes the minimum on to the runners' {
            & $script:start -ComposeExe 'compose.exe' -MinFreeGB 4.5 -WhatIf
            $env:FLEET_MIN_FREE_GB | Should -Be '4.5'
        }
    }

    Context 'Start-RepoRunners.ps1' {
        BeforeAll { $script:repoStart = Join-Path $PSScriptRoot 'Start-RepoRunners.ps1' }

        It 'refuses below the minimum' {
            { & $script:repoStart -Repo 'someone/other' -ComposeExe 'compose.exe' -MinFreeGB 20 -WhatIf } |
                Should -Throw '*only 5 GB free*'
        }

        It 'goes on with -SkipDiskCheck' {
            { & $script:repoStart -Repo 'someone/other' -ComposeExe 'compose.exe' -MinFreeGB 20 -SkipDiskCheck -WhatIf 3>$null } |
                Should -Not -Throw
        }
    }

    Context 'Set-RunnerCount.ps1' {
        BeforeAll { $script:scale = Join-Path $PSScriptRoot 'Set-RunnerCount.ps1' }
        BeforeEach {
            Mock docker {
                $global:LASTEXITCODE = 0
                switch ($args[0]) {
                    'info' { 'C:\ProgramData\docker' }
                    'ps' { 'windows-nano-ci|runner1|windows-nano-ci-runner1-1|running', 'windows-nano-ci|runner2|windows-nano-ci-runner2-1|exited' }
                }
            }
        }

        It 'refuses to start runners below the minimum' {
            { & $script:scale -Count 2 -MinFreeGB 20 -WhatIf } | Should -Throw '*Not starting windows-nano-ci-runner2-1*'
        }

        It 'starts them with -SkipDiskCheck' {
            { & $script:scale -Count 2 -MinFreeGB 20 -SkipDiskCheck -WhatIf 3>$null } | Should -Not -Throw
        }

        It 'never checks the disk when only stopping' {
            Mock docker {
                $global:LASTEXITCODE = 0
                if ($args[0] -eq 'ps') { 'windows-nano-ci|runner1|windows-nano-ci-runner1-1|running' }
            }
            & $script:scale -Count 1 -MinFreeGB 20 | Out-Null
            Should -Invoke Get-PSDrive -Times 0
        }
    }
}
