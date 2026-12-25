# LibreOffice findings for upstream

**Written by Claude Code. Do not paste any of this into Bugzilla, Gerrit or the mailing list.**

LibreOffice's [AI policy](https://wiki.documentfoundation.org/Development/AI_policy) (read 2026-12-24) says:

- Using an LLM on a contribution needs permission from the Engineering Steering Committee first, requested by email to the developer mailing list.
- With permission, the commit message must name the tool, and the contributor must be able to explain every changed line.
- An LLM must not write commit messages, code comments, bug reports, or messages to others, even with permission.
- LLM use is not allowed in document format filters, interoperability code, or code for platforms the contributor has no access to.

The files in [`patches/`](patches/) were written by an LLM, including their commit messages and comments. They exist to build LibreOffice for this repo. None may be submitted as they are.

## Existing reports

| Report | Status | Relevance |
| --- | --- | --- |
| [171392](https://bugs.documentfoundation.org/show_bug.cgi?id=171392) | NEW | 26.2 doesn't start on Windows N because `MFPlat.DLL` is missing. A comment calls it a hard dependency through the merged library. |
| [174394](https://bugs.documentfoundation.org/show_bug.cgi?id=174394) | UNCONFIRMED | Asks for LibreOffice to run without Media Foundation. |
| [170933](https://bugs.documentfoundation.org/show_bug.cgi?id=170933) | NEW | Meta bug for headless builds, including on Windows. |

Our own observation for the first two: the official 26.8.4 x64 release doesn't start on Server Core 2025, where `mfplat`, `mfplay`, `mfreadwrite` and `oledlg` are missing. See [baseline.md](baseline.md).

Searches for Nano Server, `SetSearchPathMode` and `--disable-nss` found no matching report. The search was by keyword, so it can miss some.

## Findings

"Applies" means the patch applies to `master` at 3522c0c1d1b (2026-12-24). No patch has been built on `master` or on a Windows build machine.

| Patch | Observed | Applies |
| --- | --- | --- |
| 0003 `sal` | `sal3.dll` fails to load on Nano Server with `0xC0000139`: `kernel32.dll` there has no `SetSearchPathMode`. The import came with 515d2579d305 (2019-04-05). With the patch, a test program passes on Nano 2019, 2022 and 2025. | Yes |
| 0005 fontconfig | The Windows headless settings predate the bundled 2.18.4, and the library doesn't compile with them. | Yes |
| 0011 FreeType | 2.15.0 registers the `hvf` module, but the file list omits it, so `cairo.dll` fails to link with `hvf_driver_class` undefined. | Yes |
| 0014 fontconfig | `cairo.dll` imports `dwrite.dll`, which Nano Server lacks. From reading the code, not from a crash: `appx_fonts_get_dirs()` can return null, and its caller passes that to `strchr`. | Yes |
| 0015 PDFium | `pdfiumlo.dll` imports `GdiComment`, `SetMiterLimit` and `WidenPath`, which Nano Server's `gdi32.dll` lacks. | Yes |
| 0008, 0009 | `--disable-nss` still asks for NSS on Windows, and `xsec_xmlsec` is skipped without NSS or OpenSSL. | Yes |
| 0006 pixman | `clang-cl` rejects the SSSE3 code without that instruction set enabled. | Yes |
| 0007 cairo | `_access` is undeclared with `clang-cl`. | No |
| 0002, 0004, 0010, 0013 | Only needed to build for Windows on Linux. | Yes |
| 0001, 0012 | Only needed to build for Windows on Linux. | No |

Patches 0001 to 0025 build together on 26.8. With them, `soffice.com` ran all six target conversions on Nano Server 2019, 2022 and 2025 (2026-12-24), including four at once. The "Applies" column covers 0001 to 0015 only; 0016 to 0027 have not been checked against `master`.

Patches 0016 to 0027, all observed while building or running 26.8:

| Patch | Observed |
| --- | --- |
| 0016 `svidl` | It picks `const` or `constexpr` from the compiler that built the tool, so tables generated on Linux don't compile for Windows. |
| 0017, 0021, 0022 | A missing include and two missing exports, seen with `clang-cl` in this configuration. |
| 0018 `svl` | `svllo.dll` imports 17 DDE functions that Nano Server's `user32.dll` lacks. |
| 0019 `tools` | `tllo.dll` needs `netapi32.dll`, which Nano 2019 and 2022 lack. On 2025 it has no `DavGetHTTPFromUNCPath`. The call came with 20b1e6440aa (2019-01-09). |
| 0020 `embeddedobj` | `emboleobj.dll` needs `oledlg.dll` for the Insert Object dialog. Server Core lacks it too. |
| 0023 `sw` | `swlo.dll` imports `PathIsNetworkPathW`, which Nano 2019 lacks. The call came with fdd69f4dc8c (2026-03-02). |
| 0024 `desktop` | `soffice.com` returned 259 at once on Nano Server: waiting for window messages failed, so it didn't wait for `soffice.bin`. The loop came with 506173a7f42 (2018-11-19). |
| 0025 | Without `midl`, the screen reader bridge fails to build and blocks the list of UNO components. |
| 0026 `desktop` | Every start on Windows registers two OLE servers, also in headless mode. `emserlo.dll` doesn't load on Nano Server and nothing catches the exception, so `soffice.bin` crashed after each conversion, once the file was written. A `catch` in `Desktop::Main` was removed on purpose in 79eb754cbfe (2020-05-20), so that crash reports show the real error. 0026 therefore only covers these two calls. |
| 0027 `vcl` | After that crash the process ended with exit code 0: the abort path calls `FatalAppExitW`, which shows a message box. The same path on Linux ends with 1. |

0014 also fixes a crash seen on both Nano Server and Server Core: after the Store fonts entry, fontconfig copies a null path.

0026 and 0027 were found on 2026-12-25. Until then every conversion here reported 0, including failed ones, which should return 1 since 633ce6b17007 (tdf#148275, 2025-06-26). With both patches, on Nano Server 2019, 2022 and 2025, the six conversions return 0 without an unhandled exception, and five failing ones return 1: a missing input, a truncated input, an unknown format, an output folder that is a file, and one bad input next to a good one. With 0027 alone, the crash returns 1.
