# Module manifest for RunnerFleet: self-hosted GitHub Actions runners in Windows containers under docker compose,
# configured per owner (fleet.psd1), with a free disk space guard. ci/runner-fleet/'s scripts wrap these functions.
@{
    RootModule           = 'RunnerFleet.psm1'
    ModuleVersion        = '0.2.0'
    GUID                 = '6a0c7a52-58e4-4d0b-9d2f-3c1d3b1f7e21'
    Author               = 'Justin Dearing'
    Copyright            = '(c) Justin Dearing.'
    Description          = 'Start, scale, drain and test self-hosted GitHub Actions runners in Windows containers under docker compose, with a free disk space guard.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @(
        'Get-FleetConfig'
        'Install-Compose'
        'Set-RunnerCount'
        'Start-RepoRunner'
        'Start-RunnerFleet'
        'Stop-ActionRunner'
        'Test-FleetCompose'
        'Test-FleetConfig'
        'Test-FleetDiskSpace'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @('Start-RepoRunners', 'Stop-ActionRunners')
    PrivateData          = @{
        PSData = @{
            Tags       = @('GitHub', 'Actions', 'runner', 'Windows', 'containers', 'docker', 'compose', 'nanoserver')
            ProjectUri = 'https://github.com/kothar-hq/windows-runner-fleet'
        }
    }
}
