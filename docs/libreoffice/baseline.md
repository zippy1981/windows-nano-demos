# Baseline: what stops LibreOffice on Nano Server

Measured on 2026-12-24 with the official LibreOffice 26.8.4 x64 installer (`LibreOffice_26.8.4_Win_x86-64.msi`, SHA-256 checked against the published one), unpacked with `msiexec /a` in a Server Core container.

## Method

1. `scripts/pe_imports.py` lists every DLL and function that LibreOffice's x64 files import from outside its own folder.
2. `scripts/Test-NanoImport.ps1` runs inside a container and resolves each one with `LoadLibraryExW` and `GetProcAddress`, so API sets and forwarded functions behave as they do for a real program.

```powershell
uv run python scripts/pe_imports.py <program folder> -o imports.json
# then, in a container that holds both files:
pwsh -File Test-NanoImport.ps1 -Path imports.json -OutputPath result.json
```

It checks load-time and delay-load imports only. DLLs the code loads by name, and functions that exist but fail when called, need run-time tests.

## The official build doesn't start on Server Core either

Every `soffice.com --headless --convert-to` run on `servercore:ltsc2025` exited with `0xC0000135` (a DLL is missing), with the Visual C++ runtime in place. `mergedlo.dll` imports four DLLs that image doesn't have:

- `mfplat.dll`, `mfplay.dll` and `mfreadwrite.dll` (Media Foundation, a Windows feature that is off by default). `avmedia/Library_avmediawin.mk` links them.
- `oledlg.dll` (the "Insert Object" dialogs). `embeddedobj/Library_emboleobj.mk` links it, for `embeddedobj/source/msole/xdialogcreator.cxx`.

None of the four is needed to convert a document. This is the strongest upstream argument so far, because it affects everyone who runs LibreOffice in a Windows container.

## What `soffice` needs to start on Nano Server

`soffice.com`, the launcher, imports only DLLs the base image has. It starts `soffice.bin`, which loads 53 of LibreOffice's own DLLs. These are the imports in that set that fail:

- **Absent on 2019, 2022 and 2025:** `d2d1`, `d3d9`, `gdiplus`, `mfplat`, `mfplay`, `mfreadwrite` and `oledlg` (from `mergedlo.dll`); `msvcp140_1` (`mergedlo.dll` and `sal3.dll`); `msvcp140_2` (`mergedlo.dll`).
- **Absent on 2019 only:** `fontsub` and `usp10` (`skialo.dll`).
- **Absent on 2019 and 2022:** `netapi32`. On 2025 it loads, without `DavGetHTTPFromUNCPath`.
- **Absent on 2025 only:** `propsys`.
- **Missing functions, all versions:** 19 in `user32` (17 of them `Dde*`), 13 in `gdi32`, `OleCreateDefaultHandler` in `ole32` and `SetSearchPathMode` in `kernel32`. 2019 also lacks one function each in `advapi32`, `shlwapi` and `winmm`. These counts cover every x64 file, so the set for `soffice.bin` may be smaller.

`dwrite`, `uxtheme`, `winspool`, `imm32` and `dwmapi` are also absent on some or all versions, but only the GUI plugin (`vclplug_winlo.dll`) imports them. No x64 file in the program folder imports `msi.dll`. The makefiles name `dwrite` and `msi` for core libraries too, but the linker leaves out libraries nothing uses.

## Runtime DLLs for nanoserver-base

`msvcp140_1.dll` and `msvcp140_2.dll` are the only Visual C++ runtime DLLs `soffice.bin` needs that the base doesn't have. `msvcp140_atomic_wait.dll`, whose name the base image's checks reject, isn't imported.
