# LibreOffice command-line conversions on Nano Server

## Goal

`soffice --headless --convert-to` works in a Nano Server image for doc to docx, docx to pdf, xls to xlsx, xlsx to pdf, ppt to pptx and pptx to pdf. No GUI, installer, Java or Base.

## Steps

- [x] **1. Baseline.** What the official build needs that Nano Server lacks ([baseline](../docs/libreoffice/baseline.md)), and reference conversions ([samples](../docs/libreoffice/samples/README.md)). Still open: the same check on the Collabora Office package.
- [x] **2. Linux builder.** Cross-build LibreOffice 26.8 for Windows in a Linux container on WSL, with clang-cl and lld-link ([builder](../tools/libreoffice-builder/README.md), [patches](../docs/libreoffice/patches)).
- [x] **3. Server Core builder, only if Linux fails.** Not needed.
- [x] **4. Start on Nano.** One patch per blocking DLL.
- [x] **5. Convert.** A build from scratch passes all 12 checks on ltsc2019, ltsc2022 and ltsc2025 (2026-12-25): the six conversions, five that must fail, and four at once. Each format was tested with one small sample.
- [ ] **6. Ship.** `nano-server/nano-server-libreoffice`, with its workflow, README, ADR and smoke test.

## Decision log

- **2026-12-24: LibreOffice 26.8 is the base, not a fork.** Collabora's Windows build is the only comparable one, and its headless support is already in 26.8. Macro's `libreofficekit` has had no commits since June 2024.
- **2026-12-24: x64 only.** Standard Nano Server images can't run 32-bit programs.
- **2026-12-24: Linux builder first.** It runs on the Docker Engine already in WSL Ubuntu. The Server Core builder is a fallback.
- **2026-12-24: builder images are never published.** Microsoft's Build Tools licence forbids sharing or publishing the software. Its limit on changing open source code doesn't apply to use under a Visual Studio Community licence, which allows developing software under OSI-approved licences.
- **2026-12-24: imports are resolved by Nano Server itself**, not by comparing DLL files, because API sets and forwarders make file comparison unreliable.
- **2026-12-24: reference conversions come from the official Linux build.** The official Windows build can't start on Server Core ([baseline](../docs/libreoffice/baseline.md#the-official-build-doesnt-start-on-server-core-either)). The Linux build of the same version uses the same filters.
- **2026-12-24: Media Foundation and `oledlg` are the first upstream patches.** They also fix Server Core.
- **2026-12-24: compiler shims instead of Wine for most tools.** Small wrappers give clang-cl and lld-link the names and arguments LibreOffice's build expects. Tools the build runs itself are built for Linux first.
- **2026-12-24: NSS, OpenSSL and the Impress remote are off.** Conversions don't need them and each adds work to a cross-build. Password-protected files probably won't open without OpenSSL, so it is the first one to turn back on.
- **2026-12-24: parts that need Microsoft's IDL compiler are skipped.** These are the ActiveX control, the SharePoint plug-in, the Explorer extension and `winaccessibility`. None is used on the command line.
- **2026-12-24: 128-bit division comes from a small helper library.** clang calls a function that Microsoft's runtime doesn't have. The helper matched the compiler's own division in 1,000,000 random tests.
- **2026-12-24: 25 patches, not about 10** (27 since 2026-12-25). Most make cross-compiling work rather than change LibreOffice, and each fixes one thing.
- **2026-12-24: header changes were not tracked in cross-builds.** The first builds could keep stale objects, so only a complete build from scratch counts as proof.
- **2026-12-24: no upstream bug reports or patches written by an LLM.** [LibreOffice's AI policy](https://wiki.documentfoundation.org/Development/AI_policy) forbids it. The [findings](../docs/libreoffice/upstream-findings.md) are notes for a person to work from.
- **2026-12-25: exit code 0 did not mean a clean exit.** Until this date every conversion wrote its file and then crashed while registering LibreOffice as an OLE server, and the crash ended with code 0. Failed conversions reported 0 too. Both causes get a patch, and the smoke test has to check failing conversions as well as good ones.
- **2026-12-25: a build from scratch gives the same files as the step-by-step one** (3,408 files, 247 DLLs), so the patches are complete.
- **2026-12-25: the builder ends with an error only for unexpected failures.** Four parts can't be built without Microsoft's tools. They are listed in a file, and anything else fails the build.
- **2026-12-25: the builder runs by hand, not in CI.** It takes hours, and its image may not be published. The self-hosted runners are Windows containers, so they can't run it either.
- **2026-12-28: the builder in this repo is proven.** A build with nothing but `tools/libreoffice-builder` gave the same list of 3,408 files, and passed the same 12 checks on the published `nanoserver-base` images for ltsc2019, ltsc2022 and ltsc2025. It needed no runtime files beyond those in the base image.
