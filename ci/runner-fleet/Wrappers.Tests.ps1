<#
.SYNOPSIS
Pester tests for the wrapper scripts, fleet.psd1 and kothar-hq.psd1 in ci/runner-fleet/, against the pinned RunnerFleet release.
.DESCRIPTION
Installs the pinned module with Install-RunnerFleet.ps1 (it reuses an existing verified install, and downloads the
release from GitHub otherwise), then checks that every wrapper takes the parameters of the module function it calls,
and that fleet.psd1 and kothar-hq.psd1 are valid for that release. Starts, stops and registers nothing.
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

Describe 'kothar-hq.psd1' {
    BeforeAll {
        $script:org = Get-FleetConfig -Path (Join-Path $script:fleetDir 'kothar-hq.psd1') -ComputerName HOST
        $script:repo = Get-FleetConfig -Path $script:repoConfig -ComputerName HOST
    }

    It 'names the schema the pinned release reads' {
        $script:org.SchemaVersion | Should -Be 1
    }

    It 'registers two organization runners for kothar-hq in its Default group' {
        $script:org.Scope | Should -Be 'Org'
        $script:org.Url | Should -Be 'https://github.com/kothar-hq'
        $script:org.RunnerGroup | Should -BeNullOrEmpty -Because 'GitHub Free organizations only have the Default group'
        $script:org.RunnerCount | Should -Be 2
        $script:org.RunnerNames | Select-Object -First 2 | Should -Be @('HOST-kothar1', 'HOST-kothar2')
        $script:org.RunnerImage | Should -Be $script:repo.RunnerImage
    }

    It 'carries the kothar-windows label that only workflows meant for this host name' {
        $script:org.RunnerLabels -split ',' | Should -Contain 'kothar-windows'
        $script:repo.RunnerLabels -split ',' | Should -Not -Contain 'kothar-windows'
    }

    It 'is its own compose project on its own network, apart from the fleet and the Compose test' {
        $script:org.Project | Should -Be 'windows-nano-kothar'
        $script:org.Project | Should -Not -Be $script:repo.Project
        $script:org.NetworkName | Should -Not -Be $script:repo.NetworkName
        $script:org.Subnet | Should -Be '172.31.252.0/24'
        $script:org.Subnet | Should -Not -BeIn @($script:repo.Subnet, '172.31.251.0/24')
        $script:org.CacheEnabled | Should -BeFalse
    }

    It 'shares the fleet''s prefix, so Stop-ActionRunners.ps1 -IncludeFleet drains it too' {
        $script:org.Prefix | Should -Be $script:repo.Prefix
        $script:org.Project | Should -BeLike "$($script:repo.Prefix)*"
    }

    It 'keeps the fleet''s disk minimum' {
        $script:org.MinFreeGB | Should -Be $script:repo.MinFreeGB
    }
}
