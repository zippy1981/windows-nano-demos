# LibreOffice command-line conversions on Nano Server

## Goal

`soffice --headless --convert-to` works in a Nano Server image for doc to docx, docx to pdf, xls to xlsx, xlsx to pdf, ppt to pptx and pptx to pdf. No GUI, installer, Java or Base.

## Steps

- [x] **1. Baseline.** What the official build needs that Nano Server lacks ([baseline](../docs/libreoffice/baseline.md)), and reference conversions ([samples](../docs/libreoffice/samples/README.md)). Still open: the same check on the Collabora Office package.
- [ ] **2. Linux builder.** Cross-build LibreOffice 26.8 for Windows in a Linux container on WSL, with clang-cl and lld-link. Start with `sal`.
- [ ] **3. Server Core builder, only if Linux fails.** Visual Studio Build Tools in a Server Core container. Stop and discuss first.
- [ ] **4. Start on Nano.** `soffice.com --version` on ltsc2025, one patch per blocking DLL.
- [ ] **5. Convert.** One format at a time on ltsc2025, then ltsc2022 and ltsc2019, then in parallel.
- [ ] **6. Ship.** `nano-server/nano-server-libreoffice`, with its workflow, README, ADR and smoke test.

## Decision log

- **2026-12-24: LibreOffice 26.8 is the base, not a fork.** Collabora's Windows build is the only comparable one, and its headless support is already in 26.8. Macro's `libreofficekit` has had no commits since June 2024.
- **2026-12-24: x64 only.** Standard Nano Server images can't run 32-bit programs.
- **2026-12-24: Linux builder first.** It runs on the Docker Engine already in WSL Ubuntu. The Server Core builder is a fallback.
- **2026-12-24: builder images are never published.** Microsoft's Build Tools licence forbids sharing or publishing the software. Its limit on changing open source code doesn't apply to use under a Visual Studio Community licence, which allows developing software under OSI-approved licences.
- **2026-12-24: imports are resolved by Nano Server itself**, not by comparing DLL files, because API sets and forwarders make file comparison unreliable.
- **2026-12-24: reference conversions come from the official Linux build.** The official Windows build can't start on Server Core ([baseline](../docs/libreoffice/baseline.md#the-official-build-doesnt-start-on-server-core-either)). The Linux build of the same version uses the same filters.
- **2026-12-24: Media Foundation and `oledlg` are the first upstream patches.** They also fix Server Core.
