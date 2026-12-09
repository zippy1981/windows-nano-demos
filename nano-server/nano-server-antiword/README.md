# windows-nano-antiword

[antiword](http://www.winfield.demon.nl/) 0.37, the free converter from Microsoft Word `.doc` files (Word 2, 6, 7, 97 to 2003) to plain text, PostScript and PDF, on Nano Server.

## What it is

antiword has had no upstream release since 2005 and no official Windows build. This image builds it from source: a Nano Server (-pwsh base) build stage downloads the original `antiword_0.37.orig.tar.gz` (from Debian's pool, because the author's site is often down) and the [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) compiler, checks the SHA-256 of both, and compiles antiword with `-D__CYGMING__ -static`. No source patch is needed. The result is one static `antiword.exe` that imports only system DLLs Nano Server already has. The final stage copies it, with the mapping files from `Resources`, into `C:\antiword`.

`C:\antiword` is antiword's built-in global folder for the Windows build, and the image sets `ANTIWORDHOME` to it (antiword also warns about a missing HOME otherwise). Override `ANTIWORDHOME` to use a different resources folder.

## Build

```cmd
build.cmd
```

Set `WINDOWS_VERSION` to 2019, 2022 or 2025, and `BASE_IMAGE` to override the base image. `ANTIWORD_VERSION` and `LLVM_MINGW_VERSION` are build arguments, each with its SHA-256.

## Use

Mount or copy a document in, then run antiword on it:

```cmd
docker run --rm -v C:\docs:C:\docs windows-nano-antiword:2025 "antiword C:\docs\report.doc"
```

## Smoke test

`smoke-test.ps1 -Image <tag>` copies `hello.doc` into a container and checks that antiword prints its text. `hello.doc` is a 31 KB Word 97 document made from plain text (two known lines plus padding, because antiword rejects documents whose text stream is under 4096 bytes: "the text stream of this file is too small") with LibreOffice (`soffice --headless --convert-to "doc:MS Word 97"`) in a Debian container. It is original content with no third-party material.

## License

antiword is GPL-2.0-or-later; its `COPYING` is installed in `C:\antiword`.
