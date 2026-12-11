<#
.SYNOPSIS
Pester tests for the wrapper scripts and fleet.psd1 in ci/runner-fleet/, against the pinned RunnerFleet release.
.DESCRIPTION
Installs the pinned module with Install-RunnerFleet.ps1 (it reuses an existing verified install, and downloads the
release from GitHub otherwise), then checks that every wrapper takes the parameters of the module function it calls,
and that fleet.psd1 is valid for that release. Starts, stops and registers nothing.
.EXAMPLE
Invoke-Pester -Path ./ci/runner-fleet/Wrappers.Tests.ps1
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingComputerNameHardcoded', '', Justification = 'A made-up host name fills {ComputerName} in runner names; nothing connects to it')]
[CmdletBinding()]
param()

BeforeAll {
    $script:fleetDir = $PSScriptRoot
    $script:repoConfig = Join-Path $script:fleetDir 'fleet.psd1'
    $script:modulePath = & (Join-Path $script:fleetDir 'Install-RunnerFleet.ps1')
    Import-Module $script:modulePath -Force
}

AfterAll {
    Remove-Module RunnerFleet -ErrorAction SilentlyContinue
}

Describe 'the wrapper scripts' {
    It '<Script> takes the same parameters as <Function>' -ForEach @(
        @{ Script = 'Install-Compose.ps1'; Function = 'Install-Compose' }
        @{ Script = 'Test-FleetDiskSpace.ps1'; Function = 'Test-FleetDiskSpace' }
        @{ Script = 'Start-RunnerFleet.ps1'; Function = 'Start-RunnerFleet' }
        @{ Script = 'Start-RepoRunners.ps1'; Function = 'Start-RepoRunner' }
        @{ Script = 'Stop-ActionRunners.ps1'; Function = 'Stop-ActionRunner' }
        @{ Script = 'Set-RunnerCount.ps1'; Function = 'Set-RunnerCount' }
        @{ Script = 'test-compose.ps1'; Function = 'Test-FleetCompose' }
    ) {
        $scriptCommand = Get-Command (Join-Path $script:fleetDir $Script)
        $scriptCommand.Parameters.Keys | Sort-Object | Should -Be ((Get-Command $Function).Parameters.Keys | Sort-Object)
        # Same positions too, so positional calls written for the old scripts still bind the same way.
        $positional = { param($c) $c.Parameters.Values | Where-Object { $_.ParameterSets.Values.Position -ge 0 } | ForEach-Object Name }
        @(& $positional $scriptCommand) | Should -Be @(& $positional (Get-Command $Function))
    }

    It 'Test-FleetDiskSpace.ps1 forwards to the module' {
        $result = & (Join-Path $script:fleetDir 'Test-FleetDiskSpace.ps1') -DockerRootDir "$($env:SystemDrive ?? 'C:')\docker" -MinFreeGB 0
        $result.Enough | Should -BeTrue
    }
}

Describe 'fleet.psd1' {
    BeforeAll { $script:repo = Get-FleetConfig -Path $script:repoConfig -ComputerName HOST }

    It 'names the schema the pinned release reads' {
        $script:repo.SchemaVersion | Should -Be 1
    }

    It 'reproduces the fleet as it was before the module was generic' {
        $script:repo.Target | Should -Be 'zippy1981/windows-nano-demos'
        $script:repo.Url | Should -Be 'https://github.com/zippy1981/windows-nano-demos'
        $script:repo.Project | Should -Be 'windows-nano-ci'
        $script:repo.RunnerNames | Should -Be @('HOST-nano', 'HOST-nano2', 'HOST-nano3', 'HOST-nano4', 'HOST-nano5')
        $script:repo.RunnerCount | Should -Be 5
        $script:repo.RunnerImage | Should -Be 'docker.io/zippy1981/windows-nano-gh-runner:2022'
        $script:repo.RunnerLabels | Should -Be 'nanoserver,docker'
        $script:repo.NetworkName | Should -Be 'windows-nano-ci'
        $script:repo.Subnet | Should -Be '172.31.250.0/24'
        $script:repo.CacheEnabled | Should -BeTrue
        $script:repo.CacheImage | Should -Be 'windows-nano-artifact-cache:2025'
        $script:repo.CacheIp | Should -Be '172.31.250.10'
        $script:repo.CacheRoot | Should -Be 'C:\ProgramData\windows-nano-demos\artifact-cache'
        $script:repo.DockerPipe | Should -Be '\\.\pipe\docker_engine'
        $script:repo.MinFreeGB | Should -Be 20
        $script:repo.ComposeDirectory | Should -Be (Join-Path $env:LOCALAPPDATA 'windows-nano-demos\docker-compose')
        $script:repo.HandStartedNamePattern | Should -Be 'HOST-nano*'
        $script:repo.HandStartedImagePattern | Should -Be '*windows-nano-gh-runner*'
        $script:repo.RepoRunnerNamePrefixes['windows-nano-baseimages'] | Should -Be 'HOST-base'
    }

    It 'finds the cache''s build context relative to the file' {
        $script:repo.CacheBuildContext | Should -Be ([IO.Path]::GetFullPath((Join-Path $script:fleetDir '../../nano-server/nano-server-artifact-cache')))
        Test-Path $script:repo.CacheBuildContext | Should -BeTrue
    }
}
