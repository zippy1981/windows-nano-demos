<#
.SYNOPSIS
Pester tests for Test-PeHardening.ps1.
.DESCRIPTION
Builds tiny PE files (just the headers the script reads) with chosen mitigation flags, so the tests need no real
executables and no network.
.EXAMPLE
Invoke-Pester -Path ./scripts/Test-PeHardening.Tests.ps1
#>
[CmdletBinding()]
param()

BeforeAll {
    $script:script = Join-Path $PSScriptRoot 'Test-PeHardening.ps1'
    $script:dir = Join-Path ([IO.Path]::GetTempPath()) "pehard-$([guid]::NewGuid().ToString('n'))"
    New-Item -ItemType Directory -Path $script:dir | Out-Null

    # Writes a PE with the given DllCharacteristics (0x40 ASLR, 0x20 high entropy, 0x100 DEP, 0x4000 CFG)
    function Get-FakePe {
        param(
            [string]$Name, [uint16]$Dll, [switch]$Pe32, [switch]$RelocsStripped, [uint32]$RelocSize = 16,
            [uint32]$SizeOfCode = 100, [uint32]$ClrSize = 0, [uint32]$SecuritySize = 0
        )
        $optionalSize = $Pe32 ? 224 : 240
        $bytes = [byte[]]::new(0x98 + $optionalSize)
        $put16 = { param($At, [uint16]$V) [BitConverter]::GetBytes($V).CopyTo($bytes, $At) }
        $put32 = { param($At, [uint32]$V) [BitConverter]::GetBytes($V).CopyTo($bytes, $At) }
        & $put16 0 0x5A4D
        & $put32 0x3C 0x80
        & $put32 0x80 0x00004550
        & $put16 0x84 ($Pe32 ? 0x14C : 0x8664)
        & $put16 (0x84 + 16) $optionalSize
        & $put16 (0x84 + 18) ($RelocsStripped ? 1 : 0)
        $optional = 0x98
        & $put16 $optional ($Pe32 ? 0x10B : 0x20B)
        & $put32 ($optional + 4) $SizeOfCode
        & $put16 ($optional + 70) $Dll
        $directories = $optional + ($Pe32 ? 96 : 112)
        & $put32 ($directories - 4) 16
        & $put32 ($directories + 8 * 4 + 4) $SecuritySize
        & $put32 ($directories + 8 * 5 + 4) $RelocSize
        & $put32 ($directories + 8 * 14 + 4) $ClrSize
        $path = Join-Path $script:dir $Name
        New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
        [IO.File]::WriteAllBytes($path, $bytes)
        $path
    }

    function Invoke-Check {
        param([string[]]$Path, [string[]]$Require, [string[]]$Exclude)
        $splat = @{ Path = $Path; ErrorAction = 'SilentlyContinue' }
        if ($PSBoundParameters.ContainsKey('Require')) { $splat.Require = $Require }
        if ($Exclude) { $splat.Exclude = $Exclude }
        $global:LASTEXITCODE = 0
        & $script:script @splat 2>$null 3>$null 6>$null
    }
}

AfterAll {
    Remove-Item -Recurse -Force $script:dir -ErrorAction SilentlyContinue
}

Describe 'Test-PeHardening' {
    It 'passes a 64-bit file with ASLR, 64-bit ASLR, relocations and DEP' {
        $file = Get-FakePe -Name 'good.exe' -Dll (0x40 + 0x20 + 0x100)
        $r = Invoke-Check -Path $file
        $r.Failed | Should -BeNullOrEmpty
        $r.Kind | Should -Be 'Native'
        $r.Machine | Should -Be 'x64'
        $LASTEXITCODE | Should -Be 0
    }

    It 'fails a file without <Missing>' -ForEach @(
        @{ Missing = 'ASLR'; Dll = 0x20 + 0x100; Expected = 'DynamicBase' }
        @{ Missing = '64-bit ASLR'; Dll = 0x40 + 0x100; Expected = 'HighEntropyVA' }
        @{ Missing = 'DEP'; Dll = 0x40 + 0x20; Expected = 'NxCompat' }
    ) {
        $file = Get-FakePe -Name "no-$Expected.exe" -Dll $Dll
        $r = Invoke-Check -Path $file
        $r.Failed | Should -Contain $Expected
        $LASTEXITCODE | Should -Be 1
    }

    It 'fails ASLR that is silently off because the relocations were stripped' {
        $file = Get-FakePe -Name 'stripped.exe' -Dll (0x40 + 0x20 + 0x100) -RelocsStripped
        (Invoke-Check -Path $file).Failed | Should -Contain 'Relocations'
    }

    It 'does not ask a 32-bit file for 64-bit ASLR' {
        $file = Get-FakePe -Name 'x86.dll' -Dll (0x40 + 0x100) -Pe32
        $r = Invoke-Check -Path $file
        $r.Machine | Should -Be 'x86'
        $r.Failed | Should -BeNullOrEmpty
    }

    It 'does not ask a .NET assembly for relocations or 64-bit ASLR' {
        $file = Get-FakePe -Name 'managed.dll' -Dll (0x40 + 0x100) -ClrSize 72 -RelocSize 0
        $r = Invoke-Check -Path $file
        $r.Kind | Should -Be 'Managed'
        $r.Failed | Should -BeNullOrEmpty
    }

    It 'does not ask a resource-only DLL for relocations or 64-bit ASLR' {
        $file = Get-FakePe -Name 'resources.dll' -Dll (0x40 + 0x100) -SizeOfCode 0 -RelocSize 0
        $r = Invoke-Check -Path $file
        $r.Kind | Should -Be 'ResourceOnly'
        $r.Failed | Should -BeNullOrEmpty
    }

    It 'reports a signature and Control Flow Guard without requiring them' {
        $file = Get-FakePe -Name 'signed.exe' -Dll (0x40 + 0x20 + 0x100 + 0x4000) -SecuritySize 8
        $r = Invoke-Check -Path $file
        $r.Signed | Should -BeTrue
        $r.ControlFlowGuard | Should -BeTrue
        $r.Failed | Should -BeNullOrEmpty
    }

    It 'reports without failing when -Require is empty' {
        $file = Get-FakePe -Name 'bare.exe' -Dll 0
        (Invoke-Check -Path $file -Require @()).Failed | Should -BeNullOrEmpty
        $LASTEXITCODE | Should -Be 0
    }

    It 'reports an excluded file but never fails it' {
        $file = Get-FakePe -Name 'third-party.exe' -Dll 0
        $r = Invoke-Check -Path $file -Exclude 'third-*'
        $r.Excluded | Should -BeTrue
        $r.Failed | Should -BeNullOrEmpty
        $LASTEXITCODE | Should -Be 0
    }

    It 'searches a folder recursively for executables and DLLs, naming them relative to it' {
        $null = Get-FakePe -Name 'tree/bin/a.exe' -Dll (0x40 + 0x20 + 0x100)
        $null = Get-FakePe -Name 'tree/lib/b.dll' -Dll (0x40 + 0x20 + 0x100)
        Set-Content -Path (Join-Path $script:dir 'tree/readme.txt') -Value 'not a PE'
        $r = Invoke-Check -Path (Join-Path $script:dir 'tree')
        @($r).Count | Should -Be 2
        $r.Name | Should -Contain 'bin/a.exe'
        $r.Name | Should -Contain 'lib/b.dll'
    }

    It 'throws on a file that is not a PE' {
        $bad = Join-Path $script:dir 'bad.exe'
        Set-Content -Path $bad -Value ('x' * 200)
        { & $script:script -Path $bad } | Should -Throw '*not a PE file*'
    }

    It 'throws when a folder holds no executables' {
        $empty = New-Item -ItemType Directory -Path (Join-Path $script:dir 'empty')
        { & $script:script -Path $empty.FullName } | Should -Throw 'No .exe or .dll files*'
    }
}
