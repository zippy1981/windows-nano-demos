<#
.SYNOPSIS
Smoke tests a built windows-nano-pandoc image: markdown to HTML, docx, odt and epub, and docx back to markdown. Throws on failure.
.EXAMPLE
./nano-server/nano-server-pandoc/smoke-test.ps1 -Image windows-nano-pandoc:2025
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Image
)
$ErrorActionPreference = 'Stop'

# The files go in and out with docker cp, and the container runs a script, so cmd's quoting never touches the markdown.
$work = Join-Path ([IO.Path]::GetTempPath()) ("pandoc-smoke-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$name = 'pandoc-smoke-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$home_ = 'C:\Users\ContainerUser'
try {
    Set-Content -Path (Join-Path $work 'in.md') -Encoding utf8 -Value @'
# Smoke Heading

A paragraph with **bold text** and a [link](https://example.com).

- first item
- second item
'@
    # CRLF, because it is a .cmd file.
    Set-Content -Path (Join-Path $work 'run.cmd') -Encoding ascii -Value @(
        '@echo on'
        'cd /d C:\Users\ContainerUser'
        'pandoc --version || exit /b 1'
        'pandoc in.md --standalone -o out.html || exit /b 1'
        'pandoc in.md -o out.docx || exit /b 1'
        'pandoc in.md -o out.odt || exit /b 1'
        'pandoc in.md -o out.epub || exit /b 1'
        'pandoc out.docx -t gfm -o roundtrip.md || exit /b 1'
    )

    docker create --name $name $Image "$home_\run.cmd" | Out-Null
    if ($LASTEXITCODE) { throw "docker create failed: $LASTEXITCODE" }
    foreach ($file in 'in.md', 'run.cmd') {
        docker cp (Join-Path $work $file) "${name}:$home_\$file"
        if ($LASTEXITCODE) { throw "docker cp $file in failed: $LASTEXITCODE" }
    }
    docker start -a $name | Out-Host
    if ($LASTEXITCODE) { throw "pandoc run failed: $LASTEXITCODE" }
    foreach ($file in 'out.html', 'out.docx', 'out.odt', 'out.epub', 'roundtrip.md') {
        docker cp "${name}:$home_\$file" (Join-Path $work $file)
        if ($LASTEXITCODE) { throw "docker cp $file out failed: $LASTEXITCODE" }
    }

    $html = Get-Content -Raw (Join-Path $work 'out.html')
    if ($html -notmatch '<h1[^>]*>Smoke Heading</h1>') { throw 'html is missing the heading' }
    if ($html -notmatch '<strong>bold text</strong>') { throw 'html is missing the bold text' }
    if ($html -notmatch '<a\s+href="https://example.com"\s*>link</a>') { throw 'html is missing the link' }
    if ($html -notmatch '<li>second item</li>') { throw 'html is missing the list items' }

    # docx, odt and epub are zips (they start with PK), and the docx holds the text in word/document.xml.
    foreach ($file in 'out.docx', 'out.odt', 'out.epub') {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $work $file))
        if ($bytes.Length -lt 1000 -or $bytes[0] -ne 0x50 -or $bytes[1] -ne 0x4B) { throw "$file is not a zip" }
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $work 'out.docx'))
    try {
        $entry = $zip.GetEntry('word/document.xml')
        if (-not $entry) { throw 'docx has no word/document.xml' }
        $reader = [IO.StreamReader]::new($entry.Open())
        $xml = $reader.ReadToEnd()
        $reader.Dispose()
    } finally { $zip.Dispose() }
    if ($xml -notmatch 'Smoke Heading') { throw 'docx is missing the heading' }

    $md = Get-Content -Raw (Join-Path $work 'roundtrip.md')
    Write-Host $md
    if ($md -notmatch '# Smoke Heading') { throw 'docx to markdown lost the heading' }
    if ($md -notmatch '\*\*bold text\*\*') { throw 'docx to markdown lost the bold text' }
    if ($md -notmatch '\[link\]\(https://example.com\)') { throw 'docx to markdown lost the link' }
    if ($md -notmatch '(?m)^-\s+second item') { throw 'docx to markdown lost the list' }
    Write-Host 'pandoc smoke test passed'
} finally {
    docker rm -f $name 2>&1 | Out-Null
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
