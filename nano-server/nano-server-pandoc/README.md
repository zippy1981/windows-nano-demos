# windows-nano-pandoc

[pandoc](https://pandoc.org/), the universal document converter, on Nano Server. The image runs the official `pandoc-<version>-windows-x86_64.zip` release unmodified: `pandoc.exe` is a self-contained Haskell program, and it needs no DLLs beyond what the base image has.

## What it does

Conversions that need no external engine work: markdown, HTML, docx, odt, epub, rst, LaTeX source, plain text and the other formats listed by `pandoc --list-output-formats`. PDF output is not supported, because pandoc needs a PDF engine (LaTeX, typst, wkhtmltopdf and so on) and this image has none. Write `.tex` or `.typ` output and run your own engine if you need a PDF.

## Run

```cmd
docker run --rm -v C:\docs:C:\docs zippy1981/windows-nano-pandoc:2025 pandoc C:\docs\in.md -s -o C:\docs\out.html
```

The default command is `pandoc --version`. The entry point is `cmd /S /C`, so any command works, for example `pandoc -t gfm in.docx`.

## Build

```cmd
build.cmd
```

Set `WINDOWS_VERSION` to 2019, 2022 or 2025, and `BASE_IMAGE` to override the base image. Set `PANDOC_VERSION` to override the version (default `3.14`). The download is checked against `PANDOC_SHA256` in a Server Core build stage, so when you change the version, pass the new release's SHA-256 too (`PANDOC_SHA256`, shown as the digest on the release's zip asset).

## What is installed

- pandoc at `C:\Program Files\pandoc`, on the machine `PATH`. `PANDOC_DIR` and `PANDOC_VERSION` are set in the environment.
- The version is tracked by `scripts/check_versions.py` (the `version-check` skill).

## Tested

`smoke-test.ps1 -Image <tag>` converts markdown to HTML, docx, odt and epub, then converts the docx back to markdown and checks the content survived.
