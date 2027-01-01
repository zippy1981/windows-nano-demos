<#
.SYNOPSIS
Pester tests for Write-BuildFailure.ps1. The same behaviour is also covered, with recorded logs, by tests/test_ci_build_errors.py.
.EXAMPLE
Invoke-Pester -Path ./scripts/Write-BuildFailure.Tests.ps1
#>
[CmdletBinding()]
param()

BeforeAll {
    $script:script = Join-Path $PSScriptRoot 'Write-BuildFailure.ps1'
    $script:fixture = Join-Path (Split-Path -Parent $PSScriptRoot) 'tests/fixtures/ci_logs/docker_build_255.log'
}

Describe 'Write-BuildFailure' {
    It 'names the Dockerfile step, the code in decimal and hex, and the hint' {
        $annotation = & $script:script -Kind build -LogPath $script:fixture -ExitCode 1 -Label ltsc2019 -SummaryPath ''
        $annotation | Should -Match '^::error title=docker build failed \(ltsc2019\)::Step 8/18 : RUN'
        $annotation | Should -Match 'exit code 255 \(0xFF\)'
        $annotation | Should -Match 'Expand-Archive'
    }

    It 'writes a summary without the pull noise' {
        $summary = Join-Path $TestDrive 'summary.md'
        & $script:script -Kind build -LogPath $script:fixture -SummaryPath $summary | Out-Null
        $text = Get-Content -Raw $summary
        $text | Should -Match 'Last 20 lines of output'
        $text | Should -Not -Match 'Already exists'
    }

    It 'maps the negative decimal form of an NTSTATUS' {
        $log = Join-Path $TestDrive 'smoke.log'
        'boom' | Set-Content $log
        $annotation = & $script:script -Kind smoke -LogPath $log -ExitCode -1073741515 -SummaryPath ''
        $annotation | Should -Match '\(0xC0000135\) STATUS_DLL_NOT_FOUND'
    }
}
