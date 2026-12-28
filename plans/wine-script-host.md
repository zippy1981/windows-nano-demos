# Windows Script Host on Nano Server

## Goal

`.vbs` and `.js` console scripts run on Nano Server 2019, 2022 and 2025 as they do with Microsoft's `cscript`.

## Steps

- [x] **1. Feasibility.** Every import of Wine's script host resolves on Nano Server, and the COM classes register.
- [x] **2. Patches.** COM apartments, standard streams, child processes, environment variables, named arguments.
- [x] **3. Ship.** [Builder](../tools/wine-script-host/README.md) and [image](../nano-server/nano-server-cscript/README.md).
- [ ] **4. Later, if someone needs it.** `.wsf` files, `GetObject`, the members listed as missing in the image's README.

## Decision log

- **2026-12-28: Wine, not Microsoft's files.** Copying `vbscript.dll` from Server Core into a published image isn't clearly allowed, and Microsoft is [removing VBScript from Windows](https://techcommunity.microsoft.com/discussions/WindowsServerInsiders/blog-windows-insiders---state-of-vbscript-deprecation-june-2026/4525768).
- **2026-12-28: nobody seems to have done this before.** A web search found only Wine's own [script host bug](https://www.winehq.org/pipermail/wine-bugs/2017-February/462848.html).
- **2026-12-28: Wine 12.0-rc3.** 11.0 is the stable release, but 12.0 is close and has the newer VBScript.
- **2026-12-28: classes are registered as `Both`.** Nano Server has no single-threaded apartments. A console script uses one thread, so nothing calls the objects in parallel.
- **2026-12-28: the package is a release file, not built in the Dockerfile.** Wine needs a Linux build, and the image builds run on Windows.
- **2026-12-28: no `wscript.exe`.** It reports everything in message boxes.
- **2026-12-28: expected results come from Microsoft's `cscript`** on Server Core 2022, run with the same smoke test.
- **2026-12-28: the patches stay here.** Wine doesn't accept AI-written code.
