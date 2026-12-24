<#
.SYNOPSIS
Unpacks every zip in zip-extraction.json with each extractor the container builds can reach, and checks each result against 7-Zip's own listing of the archive.

.DESCRIPTION
For each zip in the config, the script downloads it (checking the SHA-256 when the config pins one) and lists its files with the 64-bit 7za.exe from the 7-Zip extra package. That listing is the reference: every file path and size it reports must appear, with the same size, in the output of each extractor.

The extractors are:

- shipped-tar: C:\Windows\System32\tar.exe in the Microsoft nanoserver image for the version.
- libarchive-tar: tar.exe in zippy1981/nanoserver-base:ltsc<version>, the bsdtar built from libarchive in windows-nano-baseimages.
- 7za: 7za.exe (copied in from the host) run in the Microsoft nanoserver image.
- pwsh-lts: Expand-Archive in zippy1981/nanoserver-base:ltsc<version>-pwshlts (PowerShell LTS).
- pwsh-latest: Expand-Archive in zippy1981/nanoserver-base:ltsc<version>-pwsh (PowerShell latest).
- ps5-host: Expand-Archive in Windows PowerShell 5.1 (powershell.exe) on this host. It runs once per zip, because the host is one machine.

Each container run is named with the zipx- prefix and removed afterwards. The script writes results.json, summary.md and a log per run under -WorkDir.

Verdicts: pass (exit 0 and every reference file present at its size, with no extras), fail (non-zero exit, with the exit code in hex), wrong-output (exit 0 but the files don't match the listing, such as zero-byte files), and error (the harness couldn't run it).

.PARAMETER ConfigPath
The zip list. Defaults to zip-extraction.json next to this script.

.PARAMETER WorkDir
Where downloads, extracted trees, logs and reports go. Defaults to a zip-extraction folder under %TEMP%.

.PARAMETER Versions
Windows versions to test. Defaults to 2019, 2022 and 2025.

.PARAMETER Only
Limit the run to zips with these names from the config.

.PARAMETER Tools
Limit the run to these extractors.

.EXAMPLE
./scripts/Test-ZipExtraction.ps1 -Only 'mingit-2.56.1.2' -Versions 2025
#>
#Requires -Version 7.4
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'zip-extraction.json'),
    [string]$WorkDir = (Join-Path $env:TEMP 'zip-extraction'),
    [string[]]$Versions = @('2019', '2022', '2025'),
    [string[]]$Only = @(),
    [string[]]$Tools = @('shipped-tar', 'libarchive-tar', '7za', 'pwsh-lts', 'pwsh-latest', 'ps5-host'),
    # The 64-bit Info-ZIP unzip.exe for the infozip-unzip extractor. Checked against its pinned SHA-256 before use.
    [string]$InfoZipExe = ''
)

$ErrorActionPreference = 'Stop'

# 7-Zip's extra package holds the standalone 64-bit 7za.exe. It is the same pin as nano-server-editors/Dockerfile.
$SevenZipVersion = '26.06'
$SevenZipExtraSha256 = '396C180F12D2247C24B0B1FCD482C6FC2A2700F61211FFEDE1061DD971F5E104'

# The run script is written with CRLF because cmd.exe in the container reads .cmd files line by line.
$CmdRunScriptTemplate = @(
    '@echo off'
    '<VERSION>'
    'mkdir C:\out'
    '<TOOL>'
    'exit /b %ERRORLEVEL%'
) -join "`r`n"

$PsRunScript = @'
param([string]$ZipPath = 'C:\in.zip', [string]$Destination = 'C:\out')
$ErrorActionPreference = 'Stop'
Write-Output ('PowerShell ' + $PSVersionTable.PSVersion)
try {
    Expand-Archive -LiteralPath $ZipPath -DestinationPath $Destination -Force
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.GetType().FullName + ': ' + $_.Exception.Message)
    exit 1
}
'@ -replace "`r?`n", "`r`n"

function Get-ExitHex {
    param([Parameter(Mandatory)][long]$ExitCode)
    # 0xFFFFFFFF would parse as the signed int -1 here, so the mask is written in decimal.
    '0x{0:X8}' -f [uint32]($ExitCode -band 4294967295)
}

function Get-Crc32 {
    <# CRC-32 (zip's checksum) of one file, as the 8-digit hex 7-Zip prints. Used only to tell a real all-zero file from a zero-filled one. #>
    param([Parameter(Mandatory)][string]$Path)
    if (-not $script:Crc32Table) {
        $script:Crc32Table = [uint32[]]::new(256)
        for ($n = 0; $n -lt 256; $n++) {
            [uint32]$c = $n
            for ($k = 0; $k -lt 8; $k++) {
                if ($c -band 1) { $c = [uint32](3988292384 -bxor ($c -shr 1)) } else { $c = [uint32]($c -shr 1) }
            }
            $script:Crc32Table[$n] = $c
        }
    }
    [uint32]$crc = [uint32]::MaxValue
    $buffer = [byte[]]::new(65536)
    $stream = [IO.File]::OpenRead($Path)
    try {
        while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            for ($i = 0; $i -lt $read; $i++) {
                $crc = [uint32]($script:Crc32Table[[int](($crc -bxor $buffer[$i]) -band 0xFF)] -bxor ($crc -shr 8))
            }
        }
    } finally { $stream.Dispose() }
    '{0:X8}' -f [uint32]($crc -bxor [uint32]::MaxValue)
}

function Invoke-SevenZipList {
    <# Runs 7za and returns its stdout as lines plus the exit code. Reads the bytes as UTF-8 itself: PowerShell decodes a
    native command's output with the console code page, and with no console (a hidden or scheduled process) that is OEM 437,
    which turns non-ASCII names in the archive (go's fixedbugs test files, for one) into other characters. #>
    param(
        [Parameter(Mandatory)][string]$SevenZip,
        [Parameter(Mandatory)][string[]]$Arguments
    )
    $startInfo = [Diagnostics.ProcessStartInfo]::new($SevenZip)
    # A batch file (the tests' stand-in for 7za) can only be started through cmd.exe.
    if ([IO.Path]::GetExtension($SevenZip) -in '.cmd', '.bat') {
        $startInfo.FileName = 'cmd.exe'
        $startInfo.ArgumentList.Add('/d')
        $startInfo.ArgumentList.Add('/c')
        $startInfo.ArgumentList.Add($SevenZip)
    }
    foreach ($argument in $Arguments) { $startInfo.ArgumentList.Add($argument) }
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = [Text.Encoding]::UTF8
    $startInfo.UseShellExecute = $false
    $process = [Diagnostics.Process]::Start($startInfo)
    $errorText = $process.StandardError.ReadToEndAsync()
    $text = $process.StandardOutput.ReadToEnd()
    $null = $errorText.Result
    $process.WaitForExit()
    [pscustomobject]@{
        ExitCode = $process.ExitCode
        Lines    = @($text -split "`r?`n" | ForEach-Object { $_.TrimEnd() })
    }
}

function Get-ReferenceEntry {
    <# Parses `7za l -slt` output into the files of one archive. Directories are left out. #>
    param(
        [Parameter(Mandatory)][string]$SevenZip,
        [Parameter(Mandatory)][string]$ZipPath
    )
    # -sccUTF-8 keeps names with characters outside the console code page. Without it 7-Zip prints them as '_', so
    # two go zip entries read differently from what every extractor writes (the "wrong-output" runs before this fix).
    $listing = Invoke-SevenZipList -SevenZip $SevenZip -Arguments @('l', '-slt', '-sccUTF-8', $ZipPath)
    if ($listing.ExitCode) { throw "7za could not list $ZipPath (exit $($listing.ExitCode))" }
    $lines = $listing.Lines
    $entries = [System.Collections.Generic.List[object]]::new()
    $block = @{}
    foreach ($line in $lines + '') {
        # Keys can hold spaces ("Packed Size") and values can be empty ("Created = "); a line that fails to match ends the block.
        if ($line -match '^(\w[\w ]*?) =\s?(.*)$') {
            $block[$matches[1]] = $matches[2]
        } elseif ($block.Count) {
            if ($block.ContainsKey('Path') -and $block['Folder'] -eq '-') {
                $entries.Add([pscustomobject]@{
                        Path = ($block['Path'] -replace '\\', '/').ToLowerInvariant()
                        Size = [long]$block['Size']
                        Crc  = "$($block['CRC'])".ToUpperInvariant()
                    })
            }
            $block = @{}
        }
    }
    , $entries.ToArray()
}

function Compare-Extraction {
    <# Compares an extracted tree with the reference listing. Paths are case-insensitive, as on Windows. #>
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Expected,
        [Parameter(Mandatory)][string]$OutDir
    )
    $want = @{}
    $wantCrc = @{}
    foreach ($entry in $Expected) { $want[$entry.Path] = $entry.Size; $wantCrc[$entry.Path] = $entry.Crc }
    $actual = @{}
    $zeroFilled = 0
    if (Test-Path -LiteralPath $OutDir) {
        Get-ChildItem -LiteralPath $OutDir -Recurse -File | ForEach-Object {
            $rel = ([IO.Path]::GetRelativePath($OutDir, $_.FullName) -replace '\\', '/').ToLowerInvariant()
            $actual[$rel] = $_.Length
            # bsdtar on the base image writes zero-filled files of the right size (windows-nano-baseimages#7), so the size
            # check alone misses them. A file whose start is all zeros is only flagged when its CRC-32 isn't the listed one:
            # Go's test data holds real all-zero files.
            if ($_.Length -gt 0) {
                $head = [byte[]]::new([Math]::Min(4096, $_.Length))
                $stream = [IO.File]::OpenRead($_.FullName)
                try { $null = $stream.Read($head, 0, $head.Length) } finally { $stream.Dispose() }
                if (-not ($head | Where-Object { $_ -ne 0 } | Select-Object -First 1)) {
                    $listed = $wantCrc[$rel]
                    if (-not $listed -or (Get-Crc32 -Path $_.FullName) -ne $listed) { $zeroFilled++ }
                }
            }
        }
    }
    $missing = 0
    $sizeMismatch = 0
    foreach ($path in $want.Keys) {
        if (-not $actual.ContainsKey($path)) { $missing++ } elseif ($actual[$path] -ne $want[$path]) { $sizeMismatch++ }
    }
    $extra = @($actual.Keys | Where-Object { -not $want.ContainsKey($_) }).Count
    [pscustomobject]@{
        Expected     = $want.Count
        Missing      = $missing
        SizeMismatch = $sizeMismatch
        Extra        = $extra
        ZeroFilled   = $zeroFilled
    }
}

function Get-Verdict {
    param(
        [Parameter(Mandatory)][long]$ExitCode,
        [Parameter(Mandatory)][object]$Comparison
    )
    if ($ExitCode -ne 0) { return 'fail' }
    if ($Comparison.Missing -or $Comparison.SizeMismatch -or $Comparison.Extra -or $Comparison.ZeroFilled) { return 'wrong-output' }
    'pass'
}

function ConvertTo-UuEncoded {
    <# uuencode, as GNU uuencode writes it: 'begin', 45-byte lines, zero as a backtick, 'end'. #>
    param(
        [Parameter(Mandatory)][byte[]]$Bytes,
        [Parameter(Mandatory)][string]$Name
    )
    $out = [System.Text.StringBuilder]::new()
    [void]$out.Append("begin 644 $Name`n")
    for ($offset = 0; $offset -lt $Bytes.Length; $offset += 45) {
        $count = [Math]::Min(45, $Bytes.Length - $offset)
        [void]$out.Append([char](32 + $count))
        for ($j = 0; $j -lt $count; $j += 3) {
            $b0 = [int]$Bytes[$offset + $j]
            $b1 = if ($j + 1 -lt $count) { [int]$Bytes[$offset + $j + 1] } else { 0 }
            $b2 = if ($j + 2 -lt $count) { [int]$Bytes[$offset + $j + 2] } else { 0 }
            $sextets = @(
                ($b0 -shr 2),
                ((($b0 -band 3) -shl 4) -bor ($b1 -shr 4)),
                ((($b1 -band 15) -shl 2) -bor ($b2 -shr 6)),
                ($b2 -band 63)
            )
            foreach ($value in $sextets) {
                [void]$out.Append($(if ($value -eq 0) { '`' } else { [char](32 + $value) }))
            }
        }
        [void]$out.Append("`n")
    }
    [void]$out.Append("``" + "`n" + "end`n")
    $out.ToString()
}

function Get-ZipFile {
    <# Downloads one zip into its own folder under WorkDir\downloads, unless it is already there, and checks its SHA-256. #>
    param(
        [Parameter(Mandatory)][object]$Entry,
        [Parameter(Mandatory)][string]$WorkDir
    )
    $dir = Join-Path $WorkDir "downloads\$($Entry.name)"
    $null = New-Item -ItemType Directory -Force -Path $dir
    $file = Join-Path $dir ([IO.Path]::GetFileName(([uri]$Entry.url).AbsolutePath))
    if (-not (Test-Path -LiteralPath $file)) {
        & curl.exe -fsSL -o $file $Entry.url
        if ($LASTEXITCODE) { throw "download of $($Entry.url) failed with curl exit $LASTEXITCODE" }
    }
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash
    if ($Entry.sha256 -and $actual -ne $Entry.sha256) {
        throw "$($Entry.name) has SHA-256 $actual, expected $($Entry.sha256)"
    }
    [pscustomobject]@{ Path = $file; Sha256 = $actual; Bytes = (Get-Item -LiteralPath $file).Length }
}

function Get-SevenZipExe {
    <# The 64-bit 7za.exe from 7-Zip's extra package, checked against its pinned SHA-256 and unpacked with the host's tar.exe. #>
    param([Parameter(Mandatory)][string]$WorkDir)
    $name = "7z$($SevenZipVersion -replace '[.]', '')-extra.7z"
    $tool = Join-Path $WorkDir 'tools\7zip'
    $exe = Join-Path $tool 'x64\7za.exe'
    if (Test-Path -LiteralPath $exe) { return $exe }
    $dl = Join-Path $WorkDir "tools\7zip-download"
    $null = New-Item -ItemType Directory -Force -Path $dl, $tool
    $archive = Join-Path $dl $name
    & curl.exe -fsSL -o $archive "https://github.com/ip7z/7zip/releases/download/$SevenZipVersion/$name"
    if ($LASTEXITCODE) { throw "download of $name failed with curl exit $LASTEXITCODE" }
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash -ne $SevenZipExtraSha256) {
        throw "$name has the wrong SHA-256"
    }
    & tar.exe -xf $archive -C $tool
    if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $exe)) { throw "could not unpack 7za.exe from $name" }
    $exe
}

function Get-StaticBsdtar {
    <#
    The bsdtar.exe from one libarchive release of windows-nano-baseimages (its static-tools zip), in its own folder under WorkDir.
    Version 3.8.11 is pinned by nanoserver-base's Dockerfile, so its zip's SHA-256 is checked. Other versions are recorded only.
    #>
    param(
        [Parameter(Mandatory)][string]$Version,
        [Parameter(Mandatory)][string]$WorkDir
    )
    $name = "libarchive-$Version-windows-x64-static-tools"
    $dir = Join-Path $WorkDir "tools\libarchive-$Version"
    $exe = Join-Path $dir "$name\bsdtar.exe"
    if (Test-Path -LiteralPath $exe) { return $exe }
    $null = New-Item -ItemType Directory -Force -Path $dir
    $zip = Join-Path $dir "$name.zip"
    & curl.exe -fsSL -o $zip "https://github.com/zippy1981/windows-nano-baseimages/releases/download/static-$Version/$name.zip"
    if ($LASTEXITCODE) { throw "download of $name.zip failed with curl exit $LASTEXITCODE" }
    if ($Version -eq '3.8.11' -and (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash -ne '959FB0B232FEAB4B00972FA1E80C1195ABC64288FC1C675371D3E8073BCFBB10') {
        throw "$name.zip has the wrong SHA-256 for the 3.8.11 pin"
    }
    & tar.exe -xf $zip -C $dir
    if ($LASTEXITCODE -or -not (Test-Path -LiteralPath $exe)) { throw "could not unpack bsdtar.exe from $name.zip" }
    $exe
}

function Get-InfoZipExe {
    <#
    The Info-ZIP unzip.exe the infozip-unzip extractor copies into containers. It's the x64 UnZip 6.00 build from
    unpins/unzip v6.0-2 (a third-party build of Info-ZIP's source), so its SHA-256 is checked before use.
    #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
        throw 'infozip-unzip needs -InfoZipExe <path to the unzip.exe from unpins/unzip v6.0-2>'
    }
    $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash
    if ($hash -ne '140A716E54BB05F4324CE3C38BAE283BC0285EFCE20BE9CA00E5407784A7E0E8') {
        throw "$Path has SHA-256 $hash, not the pinned UnZip 6.00 build"
    }
    $Path
}

function Invoke-ContainerExtraction {
    <# Runs one extractor in a fresh container: copy in the zip and the run script, start it, copy the output out, remove it. #>
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Image,
        [Parameter(Mandatory)][string]$ZipPath,
        [Parameter(Mandatory)][string]$RunDir,
        [Parameter(Mandatory)][string]$Command,
        [string]$RunScriptPath,
        [string]$RunScriptTarget,
        [string]$ExtraCopy = '',
        [string]$ExtraTarget = 'C:\7za.exe'
    )
    $outDir = Join-Path $RunDir 'out'
    $null = & docker rm -f $Name 2>&1
    $createOutput = & docker create --name $Name $Image $Command.Split(' ') 2>&1
    if ($LASTEXITCODE) { return [pscustomobject]@{ ExitCode = -1; Log = ($createOutput | Out-String); OutDir = $null; Harness = $true } }
    try {
        $null = & docker cp $ZipPath "${Name}:C:\in.zip" 2>&1
        $null = & docker cp $RunScriptPath "${Name}:$RunScriptTarget" 2>&1
        if ($ExtraCopy) { $null = & docker cp $ExtraCopy "${Name}:$ExtraTarget" 2>&1 }
        $log = & docker start -a $Name 2>&1
        $exit = $LASTEXITCODE
        $null = New-Item -ItemType Directory -Force -Path $RunDir
        $null = & docker cp "${Name}:C:\out" $RunDir 2>&1
        $copied = ($LASTEXITCODE -eq 0) -and (Test-Path -LiteralPath $outDir)
        [pscustomobject]@{
            ExitCode = $exit
            Log      = ($log | Out-String)
            OutDir   = $(if ($copied) { $outDir } else { $null })
            Harness  = $false
        }
    } finally {
        $null = & docker rm -f $Name 2>&1
    }
}

function Invoke-HostExtraction {
    <# Runs Expand-Archive in the Windows PowerShell 5.1 on this host, with the same run script the containers use. #>
    param(
        [Parameter(Mandatory)][string]$ZipPath,
        [Parameter(Mandatory)][string]$RunDir,
        [Parameter(Mandatory)][string]$RunScriptPath
    )
    $outDir = Join-Path $RunDir 'out'
    $null = New-Item -ItemType Directory -Force -Path $RunDir
    $log = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $RunScriptPath -ZipPath $ZipPath -Destination $outDir 2>&1
    [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Log      = ($log | Out-String)
        OutDir   = $(if (Test-Path -LiteralPath $outDir) { $outDir } else { $null })
        Harness  = $false
    }
}

function Get-ToolCommand {
    <# The command each container extractor runs, and the image that has it. Images are named for the Windows version. #>
    param(
        [Parameter(Mandatory)][string]$Tool,
        [Parameter(Mandatory)][string]$Version
    )
    switch ($Tool) {
        'shipped-tar' {
            [pscustomobject]@{ Image = "mcr.microsoft.com/windows/nanoserver:ltsc$Version-amd64"; Kind = 'cmd'; Version = 'C:\Windows\System32\tar.exe --version'; Line = 'C:\Windows\System32\tar.exe -xf C:\in.zip -C C:\out'; Extra = $false }
        }
        'libarchive-tar' {
            [pscustomobject]@{ Image = "zippy1981/nanoserver-base:ltsc$Version"; Kind = 'cmd'; Version = 'tar.exe --version'; Line = 'tar.exe -xf C:\in.zip -C C:\out'; Extra = $false }
        }
        '7za' {
            [pscustomobject]@{ Image = "mcr.microsoft.com/windows/nanoserver:ltsc$Version-amd64"; Kind = 'cmd'; Version = 'C:\7za.exe'; Line = 'C:\7za.exe x -y C:\in.zip -oC:\out'; Extra = $true }
        }
        'pwsh-lts' {
            [pscustomobject]@{ Image = "zippy1981/nanoserver-base:ltsc$Version-pwshlts"; Kind = 'ps'; Line = $null; Extra = $false }
        }
        'infozip-unzip' {
            # Info-ZIP's unzip, copied into a plain Microsoft nanoserver container. -o overwrites and -q keeps the output short.
            [pscustomobject]@{ Image = "mcr.microsoft.com/windows/nanoserver:ltsc$Version-amd64"; Kind = 'cmd'; Version = 'C:\unzip.exe -v'; Line = 'C:\unzip.exe -q -o C:\in.zip -d C:\out'; Extra = $true }
        }
        { $_ -match '^bsdtar-(\d+\.\d+\.\d+)$' } {
            # A libarchive release's static bsdtar.exe, copied into a plain Microsoft nanoserver container.
            [pscustomobject]@{ Image = "mcr.microsoft.com/windows/nanoserver:ltsc$Version-amd64"; Kind = 'cmd'; Version = 'C:\bsdtar.exe --version'; Line = 'C:\bsdtar.exe -xf C:\in.zip -C C:\out'; Extra = $true }
        }
        'pwsh-latest' {
            [pscustomobject]@{ Image = "zippy1981/nanoserver-base:ltsc$Version-pwsh"; Kind = 'ps'; Line = $null; Extra = $false }
        }
        default { throw "unknown extractor '$Tool'" }
    }
}

function Get-ToolVersion {
    <# The first line the extractor printed, which names its version (bsdtar, the 7-Zip banner, or the PowerShell version). #>
    param([string]$Log)
    $first = ($Log -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
    if ($first) { "$first".Trim() } else { '' }
}

function Invoke-ZipExtractionRun {
    param(
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][string]$WorkDir,
        [Parameter(Mandatory)][string[]]$Versions,
        [string[]]$Only = @(),
        [Parameter(Mandatory)][string[]]$Tools,
        [string]$InfoZipExe = ''
    )
    $seven = Get-SevenZipExe -WorkDir $WorkDir
    $psScriptPath = Join-Path $WorkDir 'run.ps1'
    [IO.File]::WriteAllText($psScriptPath, $PsRunScript)

    $results = [System.Collections.Generic.List[object]]::new()
    $zips = @($Config.zips | Where-Object { -not $Only -or $Only -contains $_.name })
    foreach ($entry in $zips) {
        Write-Host "== $($entry.name)"
        try {
            $download = Get-ZipFile -Entry $entry -WorkDir $WorkDir
            $expected = Get-ReferenceEntry -SevenZip $seven -ZipPath $download.Path
        } catch {
            Write-Host "   reference failed: $($_.Exception.Message)"
            $results.Add([pscustomobject]@{ Zip = $entry.name; Tool = 'reference'; Windows = ''; Verdict = 'error'; ExitCode = $null; ExitHex = ''; ToolVersion = ''; Detail = $_.Exception.Message; Expected = 0; Missing = 0; SizeMismatch = 0; Extra = 0; Image = ''; RunDir = '' })
            continue
        }
        foreach ($tool in $Tools) {
            $targets = if ($tool -eq 'ps5-host') { @('host') } else { $Versions }
            foreach ($version in $targets) {
                $runName = if ($tool -eq 'ps5-host') { 'host-ps5' } else { "ltsc$version" }
                $runDir = Join-Path $WorkDir "runs\$($entry.name)\$tool-$runName"
                $label = "   $tool $runName"
                if ($tool -eq 'ps5-host') {
                    $run = Invoke-HostExtraction -ZipPath $download.Path -RunDir $runDir -RunScriptPath $psScriptPath
                    $image = 'host (powershell.exe 5.1)'
                } else {
                    $spec = Get-ToolCommand -Tool $tool -Version $version
                    $image = $spec.Image
                    $safeZip = ($entry.name -replace '[^a-zA-Z0-9]', '').ToLowerInvariant()
                    $containerName = "zipx-$($safeZip.Substring(0, [Math]::Min(20, $safeZip.Length)))-$tool-$version"
                    if ($spec.Kind -eq 'cmd') {
                        $null = New-Item -ItemType Directory -Force -Path $runDir
                        $cmdScriptPath = Join-Path $runDir 'run-cmd.cmd'
                        $cmdText = $CmdRunScriptTemplate.Replace('<VERSION>', $spec.Version).Replace('<TOOL>', $spec.Line)
                        [IO.File]::WriteAllText($cmdScriptPath, $cmdText)
                        $extraPath = if ($tool -match '^bsdtar-(.+)$') { Get-StaticBsdtar -Version $Matches[1] -WorkDir $WorkDir } elseif ($tool -eq 'infozip-unzip') { Get-InfoZipExe -Path $InfoZipExe } elseif ($spec.Extra) { $seven } else { '' }
                        $extraTarget = if ($tool -match '^bsdtar-') { 'C:\bsdtar.exe' } elseif ($tool -eq 'infozip-unzip') { 'C:\unzip.exe' } else { 'C:\7za.exe' }
                        $run = Invoke-ContainerExtraction -Name $containerName -Image $spec.Image -ZipPath $download.Path -RunDir $runDir -Command 'cmd /c C:\run-cmd.cmd' -RunScriptPath $cmdScriptPath -RunScriptTarget 'C:\run-cmd.cmd' -ExtraCopy $extraPath -ExtraTarget $extraTarget
                    } else {
                        $run = Invoke-ContainerExtraction -Name $containerName -Image $spec.Image -ZipPath $download.Path -RunDir $runDir -Command 'pwsh -NoProfile -NonInteractive -File C:\run.ps1' -RunScriptPath $psScriptPath -RunScriptTarget 'C:\run.ps1'
                    }
                }
                $logPath = Join-Path $runDir 'run.log'
                $null = New-Item -ItemType Directory -Force -Path $runDir
                [IO.File]::WriteAllText($logPath, $run.Log)
                if ($run.Harness) {
                    $verdict = 'error'
                    $comparison = [pscustomobject]@{ Expected = $expected.Count; Missing = 0; SizeMismatch = 0; Extra = 0 }
                    $detail = 'docker create failed'
                } else {
                    $comparison = Compare-Extraction -Expected $expected -OutDir ($run.OutDir ?? (Join-Path $runDir 'none'))
                    $verdict = Get-Verdict -ExitCode $run.ExitCode -Comparison $comparison
                    $detail = if ($run.ExitCode) { "exit $($run.ExitCode) ($(Get-ExitHex $run.ExitCode))" } elseif ($verdict -eq 'wrong-output') { "$($comparison.Missing) missing, $($comparison.SizeMismatch) wrong size, $($comparison.Extra) extra of $($comparison.Expected) files" } else { '' }
                }
                Write-Host "$label -> $verdict $detail"
                $results.Add([pscustomobject]@{
                        Zip          = $entry.name
                        Tool         = $tool
                        Windows      = $runName
                        Image        = $image
                        Verdict      = $verdict
                        ExitCode     = $run.ExitCode
                        ExitHex      = if ($run.ExitCode -is [long] -or $run.ExitCode -is [int]) { Get-ExitHex $run.ExitCode } else { '' }
                        ToolVersion  = Get-ToolVersion $run.Log
                        Detail       = $detail
                        Expected     = $comparison.Expected
                        Missing      = $comparison.Missing
                        SizeMismatch = $comparison.SizeMismatch
                        Extra        = $comparison.Extra
                        RunDir       = $runDir
                    })
            }
        }
    }
    , $results.ToArray()
}

function Write-Summary {
    param([object[]]$Results, [string]$Path)
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('| Zip | Extractor | Windows | Verdict | Exit | Detail |')
    $lines.Add('| --- | --- | --- | --- | --- | --- |')
    foreach ($r in $Results) {
        $lines.Add("| $($r.Zip) | $($r.Tool) | $($r.Windows) | $($r.Verdict) | $($r.ExitHex) | $($r.Detail) |")
    }
    [IO.File]::WriteAllText($Path, ($lines -join "`n") + "`n")
}

if ($MyInvocation.InvocationName -ne '.') {
    $config = Get-Content -Raw -LiteralPath $ConfigPath | ConvertFrom-Json
    $null = New-Item -ItemType Directory -Force -Path $WorkDir
    $results = Invoke-ZipExtractionRun -Config $config -WorkDir $WorkDir -Versions $Versions -Only $Only -Tools $Tools -InfoZipExe $InfoZipExe
    $resultsPath = Join-Path $WorkDir 'results.json'
    [IO.File]::WriteAllText($resultsPath, (ConvertTo-Json -InputObject @($results) -Depth 6))
    Write-Summary -Results $results -Path (Join-Path $WorkDir 'summary.md')
    Write-Host "results: $resultsPath"
    Write-Host "summary: $(Join-Path $WorkDir 'summary.md')"
}
