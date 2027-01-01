# LibreOffice builder

Cross-builds LibreOffice 26.8 for Windows x64 on Linux, with the changes that let `soffice --headless --convert-to` run on Nano Server. The changes are in [`docs/libreoffice/patches`](../../docs/libreoffice/patches), and [plans/libreoffice.md](../../plans/libreoffice.md) has the reasons.

**Never publish the builder image.** It holds Microsoft's Visual C++ and Windows SDK files, which may not be redistributed. Building it downloads them from Microsoft and accepts the Visual Studio Build Tools licence for you.

## Build

On Linux or in WSL, with Docker:

```bash
tools/libreoffice-builder/build.sh ~/libreoffice-build 4
```

The first argument is an empty work folder on a Linux drive. The second is the number of parallel jobs (default 3); each gets one CPU and 2 GB of memory. A third argument, such as `5g`, sets another memory limit. The build takes about three and a half hours with three jobs, 15 GB in the work folder and 9 GB for the image.

The result is `out/libreoffice.tar` in the work folder, with everything under `instdir`. It needs the Visual C++ runtime, which `zippy1981/nanoserver-base` has.

The container writes its files as root, so removing the work folder afterwards needs `sudo`.

On WSL, two things can stop a build that takes hours:

- **Windows runs out of memory.** Linux's file cache can grow to everything WSL may use, half of the PC's memory by default. Set `memory=` under `[wsl2]` in `%USERPROFILE%\.wslconfig`.
- **WSL shuts down** when no session is open, even while the container is running. Keep a terminal open.

## How it works

| File | What it does |
| --- | --- |
| `build.sh` | Builds the image, gets the pinned LibreOffice commit, applies the patches and runs the container. |
| `build-inside.sh` | Configures, builds and packs, inside the container. |
| `shims/` | Small wrappers with the names LibreOffice expects (`link.exe`, `rc.exe`, `nmake.exe` and so on) that run the LLVM tools. |
| `stand-ins/` | Replace two tools that the build makes for itself and that would otherwise produce Linux files. |
| `vfs_overlay.py`, `pragma-libs.txt` | Let clang and lld find headers and libraries whose names differ only in case. |
| `udivti3.c` | 128-bit division, which clang may call and Microsoft's runtime doesn't have. |
| `expected-failures.txt` | The parts that can't be built here. Any other error fails the build. |

## What is left out

- **Parts that can't be built here:** the ActiveX control and the SharePoint plug-in need Microsoft's IDL compiler, the Explorer extension needs a tool that isn't built, and cppunit is only for tests. Conversions use none of them.
- **Password-protected files** probably don't open, because OpenSSL and NSS are off.
- **Java, Python, Base's database drivers, help and all languages except US English.**

Only build from an empty folder. LibreOffice's build doesn't notice every changed header when it cross-compiles, so a second build in the same folder can keep stale files.
