<#
.SYNOPSIS
Pester tests for the pure parts of Test-ZipExtraction.ps1: exit codes, verdicts, the 7-Zip listing parser, the tree comparison, uuencode and the extractor table. No docker, no network.
.EXAMPLE
Invoke-Pester -Path ./scripts/Test-ZipExtraction.Tests.ps1
#>
#Requires -Version 7.4
[CmdletBinding()]
param()

BeforeAll {
    $script:harness = Join-Path $PSScriptRoot 'Test-ZipExtraction.ps1'
    . $script:harness
}

Describe 'Get-ExitHex' {
    It 'prints a negative NTSTATUS code as its unsigned hex value' {
        Get-ExitHex -ExitCode -1073741515 | Should -Be '0xC0000135'
    }

    It 'pads small codes to eight digits' {
        Get-ExitHex -ExitCode 255 | Should -Be '0x000000FF'
    }
}

Describe 'Get-Verdict' {
    It 'passes only when the exit code is 0 and the tree matches' {
        $same = [pscustomobject]@{ Expected = 3; Missing = 0; SizeMismatch = 0; Extra = 0 }
        Get-Verdict -ExitCode 0 -Comparison $same | Should -Be 'pass'
    }

    It 'fails on any non-zero exit code, whatever the tree holds' {
        $same = [pscustomobject]@{ Expected = 3; Missing = 0; SizeMismatch = 0; Extra = 0 }
        Get-Verdict -ExitCode 255 -Comparison $same | Should -Be 'fail'
    }

    It 'reports wrong-output when exit is 0 but a file is missing, the wrong size or extra' {
        Get-Verdict -ExitCode 0 -Comparison ([pscustomobject]@{ Expected = 3; Missing = 1; SizeMismatch = 0; Extra = 0 }) | Should -Be 'wrong-output'
        Get-Verdict -ExitCode 0 -Comparison ([pscustomobject]@{ Expected = 3; Missing = 0; SizeMismatch = 2; Extra = 0 }) | Should -Be 'wrong-output'
        Get-Verdict -ExitCode 0 -Comparison ([pscustomobject]@{ Expected = 3; Missing = 0; SizeMismatch = 0; Extra = 1 }) | Should -Be 'wrong-output'
    }
}

Describe 'Compare-Extraction' {
    BeforeEach {
        $script:tree = Join-Path $TestDrive 'out'
        $null = New-Item -ItemType Directory -Force -Path (Join-Path $tree 'Sub')
        [IO.File]::WriteAllBytes((Join-Path $tree 'Sub\A.TXT'), [byte[]](1, 2, 3))
        [IO.File]::WriteAllBytes((Join-Path $tree 'b.txt'), [byte[]](1))
    }

    It 'matches paths case-insensitively and counts a file present at its size' {
        $expected = @([pscustomobject]@{ Path = 'sub/a.txt'; Size = 3 }, [pscustomobject]@{ Path = 'b.txt'; Size = 1 })
        $result = Compare-Extraction -Expected $expected -OutDir $tree
        $result.Missing | Should -Be 0
        $result.SizeMismatch | Should -Be 0
        $result.Extra | Should -Be 0
        $result.Expected | Should -Be 2
    }

    It 'counts a zero-byte file as a size mismatch, the way a broken Deflate64 unpack looks' {
        $expected = @([pscustomobject]@{ Path = 'sub/a.txt'; Size = 3 }, [pscustomobject]@{ Path = 'b.txt'; Size = 9 })
        (Compare-Extraction -Expected $expected -OutDir $tree).SizeMismatch | Should -Be 1
    }

    It 'counts a zero-filled file of the right size, and that makes the verdict wrong-output even at exit 0' {
        $zeroDir = Join-Path $TestDrive 'zeros'
        $null = New-Item -ItemType Directory -Force -Path $zeroDir
        [IO.File]::WriteAllBytes((Join-Path $zeroDir 'zeros.bin'), [byte[]]::new(10))
        $expected = @([pscustomobject]@{ Path = 'zeros.bin'; Size = 10 })
        $result = Compare-Extraction -Expected $expected -OutDir $zeroDir
        $result.SizeMismatch | Should -Be 0
        $result.ZeroFilled | Should -Be 1
        Get-Verdict -ExitCode 0 -Comparison $result | Should -Be 'wrong-output'
    }

    It 'counts a missing file and an extra file' {
        $expected = @([pscustomobject]@{ Path = 'gone.txt'; Size = 1 })
        $result = Compare-Extraction -Expected $expected -OutDir $tree
        $result.Missing | Should -Be 1
        $result.Extra | Should -Be 2
    }

    It 'treats a missing output folder as empty' {
        $result = Compare-Extraction -Expected @([pscustomobject]@{ Path = 'a'; Size = 1 }) -OutDir (Join-Path $TestDrive 'nothing')
        $result.Missing | Should -Be 1
        $result.Extra | Should -Be 0
    }
}

Describe 'Get-ReferenceEntry' {
    BeforeAll {
        # Stands in for 7za.exe: prints the `l -slt` layout for one archive, a folder entry and a file entry.
        $script:fakeSevenZip = Join-Path $TestDrive 'fake7za.cmd'
        $listing = @(
            '@echo off'
            'echo 7-Zip 26.06'
            'echo.'
            'echo Path = fixture.zip'
            'echo Type = zip'
            'echo.'
            'echo Path = Tools'
            'echo Folder = +'
            'echo Size = 0'
            'echo.'
            'echo Path = Tools\Bin\Tool.EXE'
            'echo Folder = -'
            'echo Size = 5'
            'echo.'
            # Records its arguments, so the test can check the UTF-8 switch is passed.
            'echo %* > "%~dp0args.txt"'
        ) -join "`r`n"
        [IO.File]::WriteAllText($script:fakeSevenZip, $listing + "`r`n")
    }

    It 'asks 7-Zip for UTF-8 output, so names with characters outside the console code page match the extractors' {
        $null = Get-ReferenceEntry -SevenZip $script:fakeSevenZip -ZipPath 'fixture.zip'
        $recorded = Get-Content -Raw -LiteralPath (Join-Path $TestDrive 'args.txt')
        $recorded | Should -Match '-sccUTF-8'
        $recorded | Should -Match 'fixture.zip'
    }

    It 'returns the files only, with forward slashes, lower case and sizes' {
        $entries = Get-ReferenceEntry -SevenZip $script:fakeSevenZip -ZipPath 'fixture.zip'
        @($entries).Count | Should -Be 1
        $entries[0].Path | Should -Be 'tools/bin/tool.exe'
        $entries[0].Size | Should -Be 5
    }
}

Describe 'ConvertTo-UuEncoded' {
    It 'encodes the classic "Cat" example' {
        $text = ConvertTo-UuEncoded -Bytes ([Text.Encoding]::ASCII.GetBytes('Cat')) -Name 'cat.txt'
        $expected = "begin 644 cat.txt`n#0V%T`n``" + "`n" + "end`n"
        $text | Should -Be $expected
    }

    It 'writes lines of at most 45 bytes, each starting with its length character' {
        $bytes = [byte[]](0..199 | ForEach-Object { $_ })
        $lines = (ConvertTo-UuEncoded -Bytes $bytes -Name 'x.bin') -split "`n" | Where-Object { $_ -and $_ -notmatch '^(begin 644 |end$|`$)' }
        $lines.Count | Should -Be 5
        [int][char]$lines[0][0] - 32 | Should -Be 45
        [int][char]$lines[4][0] - 32 | Should -Be 20
    }
}

Describe 'Get-ToolCommand' {
    It 'picks the Microsoft image for the shipped tools and the base image for the libarchive and PowerShell tests' {
        (Get-ToolCommand -Tool 'shipped-tar' -Version '2022').Image | Should -Be 'mcr.microsoft.com/windows/nanoserver:ltsc2022-amd64'
        (Get-ToolCommand -Tool 'libarchive-tar' -Version '2019').Image | Should -Be 'zippy1981/nanoserver-base:ltsc2019'
        (Get-ToolCommand -Tool 'pwsh-lts' -Version '2025').Image | Should -Be 'zippy1981/nanoserver-base:ltsc2025-pwshlts'
        (Get-ToolCommand -Tool 'pwsh-latest' -Version '2025').Image | Should -Be 'zippy1981/nanoserver-base:ltsc2025-pwsh'
    }

    It 'gives 7za the zip and output paths the run script expects' {
        (Get-ToolCommand -Tool '7za' -Version '2025').Line | Should -Be 'C:\7za.exe x -y C:\in.zip -oC:\out'
    }

    It 'refuses an unknown extractor' {
        { Get-ToolCommand -Tool 'winrar' -Version '2025' } | Should -Throw
    }
}

Describe 'Get-ToolVersion' {
    It 'returns the first non-blank line of the log' {
        Get-ToolVersion -Log "`r`n  bsdtar 3.8.11 - libarchive 3.8.11`r`nmore" | Should -Be 'bsdtar 3.8.11 - libarchive 3.8.11'
    }

    It 'returns an empty string for an empty log' {
        Get-ToolVersion -Log '' | Should -Be ''
    }
}

Describe 'infozip-unzip' {
    It 'runs unzip.exe from a plain nanoserver image, quietly, overwriting into the output folder' {
        $spec = Get-ToolCommand -Tool 'infozip-unzip' -Version '2022'
        $spec.Image | Should -Be 'mcr.microsoft.com/windows/nanoserver:ltsc2022-amd64'
        $spec.Line | Should -Be 'C:\unzip.exe -q -o C:\in.zip -d C:\out'
        $spec.Extra | Should -BeTrue
    }

    It 'refuses to run without a unzip.exe path' {
        { Get-InfoZipExe -Path '' } | Should -Throw '*needs -InfoZipExe*'
    }

    It 'refuses a unzip.exe whose SHA-256 is not the pinned UnZip 6.00 build' {
        $fake = Join-Path $TestDrive 'unzip.exe'
        [IO.File]::WriteAllBytes($fake, [byte[]](1, 2, 3))
        { Get-InfoZipExe -Path $fake } | Should -Throw '*not the pinned UnZip 6.00 build*'
    }
}

Describe 'Get-ReferenceEntry keeps fields after blank-valued lines' {
    It 'reads the CRC of a file whose listing has empty and multi-word keys before it' {
        $fake = Join-Path $TestDrive 'fake7za-crc.cmd'
        $listing = @(
            '@echo off'
            'echo Path = fixture.zip'
            'echo.'
            'echo Path = data.in'
            'echo Folder = -'
            'echo Size = 65535'
            'echo Packed Size = 79'
            'echo Created = '
            'echo Accessed = '
            'echo CRC = 953675C7'
            'echo Method = Deflate'
            'echo.'
        ) -join "`r`n"
        [IO.File]::WriteAllText($fake, $listing + "`r`n")
        $entries = @(Get-ReferenceEntry -SevenZip $fake -ZipPath 'fixture.zip')
        $entries.Count | Should -Be 1
        $entries[0].Crc | Should -Be '953675C7'
        $entries[0].Size | Should -Be 65535
    }
}

Describe 'Get-ReferenceEntry decodes 7-Zip output as UTF-8' {
    It 'reads a name with a non-ASCII letter as written, whatever the console code page' {
        # `type` writes the file's bytes to stdout unchanged, so this fake prints a UTF-8 listing as 7-Zip would.
        $listingFile = Join-Path $TestDrive 'listing-utf8.txt'
        $utf8 = [Text.UTF8Encoding]::new($false)
        $thorn = [char]0x00DE
        $text = "Path = go\test\$($thorn)foo.go`r`nFolder = -`r`nSize = 3`r`nCRC = ABCDEF01`r`n`r`n"
        [IO.File]::WriteAllText($listingFile, $text, $utf8)
        $fake = Join-Path $TestDrive 'fake7za-utf8.cmd'
        [IO.File]::WriteAllText($fake, "@echo off`r`ntype `"$listingFile`"`r`n", [Text.UTF8Encoding]::new($false))
        $entries = @(Get-ReferenceEntry -SevenZip $fake -ZipPath 'fixture.zip')
        $entries.Count | Should -Be 1
        $entries[0].Path | Should -BeExactly "go/test/$([char]0x00FE)foo.go"
        $entries[0].Crc | Should -Be 'ABCDEF01'
    }
}

Describe 'Get-Crc32 and all-zero files' {
    It 'computes the standard CRC-32 check value' {
        $file = Join-Path $TestDrive 'check.txt'
        [IO.File]::WriteAllBytes($file, [Text.Encoding]::ASCII.GetBytes('123456789'))
        Get-Crc32 -Path $file | Should -Be 'CBF43926'
    }

    It 'does not flag a real all-zero file whose listed CRC matches its bytes' {
        $dir = Join-Path $TestDrive 'real-zeros'
        $null = New-Item -ItemType Directory -Force -Path $dir
        $file = Join-Path $dir 'huffman-null-max.in'
        [IO.File]::WriteAllBytes($file, [byte[]]::new(10000))
        $expected = @([pscustomobject]@{ Path = 'huffman-null-max.in'; Size = 10000; Crc = (Get-Crc32 -Path $file) })
        (Compare-Extraction -Expected $expected -OutDir $dir).ZeroFilled | Should -Be 0
    }

    It 'still flags a zero-filled file whose listed CRC is the real content' {
        $dir = Join-Path $TestDrive 'bad-zeros'
        $null = New-Item -ItemType Directory -Force -Path $dir
        [IO.File]::WriteAllBytes((Join-Path $dir 'x.txt'), [byte[]]::new(10))
        $expected = @([pscustomobject]@{ Path = 'x.txt'; Size = 10; Crc = 'CBF43926' })
        (Compare-Extraction -Expected $expected -OutDir $dir).ZeroFilled | Should -Be 1
    }
}
