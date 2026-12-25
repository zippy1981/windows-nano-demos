# Developer guide: finding what Nano Server is missing

Nano Server is a much smaller Windows than Server Core. Most command-line developer tools run on it, but some need DLLs, APIs or subsystems that only Server Core has. This guide explains how this repo worked out what a tool needs, what we found for each image, and when we gave up on Nano Server and used Server Core instead. Read it before adding an image, and before deciding that something "doesn't work on nanoserver".

For how images are built and tested, see the [ADRs](docs/adr/README.md), especially [0008](docs/adr/0008-images-take-windows-version-defaulting-to-2025-built-as-a-matrix.md) (version arguments and the matrix), [0009](docs/adr/0009-all-image-builds-use-one-reusable-workflow.md) (the shared build workflow) and [0011](docs/adr/0011-repository-conventions-are-enforced-by-tests-in-ci.md) (the convention tests). The agents that do this work are listed in [.claude/agents/README.md](.claude/agents/README.md).

## The method

We used the same loop for every tool, cheapest step first. Stop as soon as the tool works.

### 1. Run it and read the exit code

Install the tool into a throwaway Nano Server container and run something trivial, such as `--version` or `-?`. A program that can't start doesn't print anything useful, but its exit code says why. Docker prints it as a negative decimal number. Convert it to hex and look it up in Microsoft's NTSTATUS list ([MS-ERREF: NTSTATUS values](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-erref/596a1078-e883-4972-9bbc-49e60bebca55)):

| Decimal exit code | NTSTATUS | Name | Meaning |
| --- | --- | --- | --- |
| -1073741515 | `0xC0000135` | `STATUS_DLL_NOT_FOUND` | A DLL it imports doesn't exist in this image. |
| -1073741511 | `0xC0000139` | `STATUS_ENTRYPOINT_NOT_FOUND` | The DLL exists, but lacks a function the program imports. |
| -1073741502 | `0xC0000142` | `STATUS_DLL_INIT_FAILED` | A DLL loaded but its initialization failed. |

Errors from Win32 APIs, as opposed to the loader, are [system error codes](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes). For example, 1355 is `ERROR_NO_SUCH_DOMAIN`.

Test every Windows version the image targets (ADR 0008). A tool can work on ltsc2025 and fail on ltsc2019 or ltsc2022, as Neovim does.

### 2. Read the import table

When the loader can't find a DLL, the [PE import table](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format) of the executable and of each DLL it loads lists exactly what it needs. Any PE tool can show it, for example `dumpbin /imports` from the Visual C++ build tools or `llvm-objdump -p`. Compare that list with the files in `C:\Windows\System32` of the Nano Server image.

### 3. Diff Nano Server against Server Core

List `C:\Windows\System32` in both base images for the same Windows version and diff them. That shows which DLLs and programs exist only in Server Core. The ReactOS plan's audit found 251 executables in Server Core System32 that Nano Server lacks: `find`, `more`, `fc`, `where`, `whoami`, `tree`, `tasklist` and `taskkill` among them. Nano Server does have `findstr`, `sort`, `xcopy`, `reg`, `attrib`, `tar` and `curl` ([PR #9](https://github.com/zippy1981/windows-nano-demos/pull/9)).

### 4. Copy the missing pieces from a Server Core build stage

Use a Server Core stage only for this, for running an MSI or installer, or for something proven not to work on Nano Server. Build and fetch stages that only download, hash-check or unzip default to `zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts`, which has pwsh, curl, bsdtar and jq and saves a 5.6 GB pull. A Server Core stage in a `nano-server` image needs a `Server Core needed: <reason>` comment directly above its `FROM`; `tests/test_servercore_stages.py` enforces it (ADR 0017).

Nano Server Features on Demand are the first thing to check before reaching for Server Core: `dism /Online /NoRestart /Add-Capability /CapabilityName:Microsoft.NanoServer.<name>~~~~` as ContainerAdministrator on ltsc2025 (exit 3010 is success; a new container completes it; verify `State : Installed`), see windows-nano-baseimages ADR 0013. FoDs exist only on ltsc2025 (ltsc2019 and ltsc2022 have no `dism`), so a stage for those versions still needs Server Core. Tested on ltsc2025: `CommandLine.Utilities` gives robocopy, find, fc, where, tree, makecab and similar; `OpenSSH.Server` and `OpenSSH.Client` give stock OpenSSH under `System32OpenSSH`; none of those gives `whoami.exe` or the ODBC Driver Manager.

`Expand-Archive` crashes pwsh silently (exit 255) on the ltsc2019 and ltsc2022 `-pwsh` bases, so unpack zips with `tar.exe -xf <file> -C <dir>` and check `$LASTEXITCODE`.

Nano Server can't run 32-bit executables (no WoW64). A tool that exits with `0xC0000135` may be i386 rather than missing a DLL, so check its PE machine type (`0x14C` is 32-bit) before blaming DLLs. `7zr.exe` is 32-bit; the 64-bit `7za.exe` from the 7-Zip extra package runs, and the base's bsdtar unpacks that .7z.

If only a few DLLs are missing, take them from a Server Core stage of the **same Windows version** and `COPY --from=` them into the Nano Server image. Never copy them from the build host. CI runs inside a container that can't see the host's files, and the host's DLLs belong to a different Windows build. Build stages are covered in [Microsoft's container base image docs](https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/container-base-images). The final image is still Nano Server.

This works when the missing DLLs are self-contained. It fails when they pull in more and more of the desktop: each copied DLL needs others, and eventually `0xC0000139` shows that a core Nano Server DLL is smaller than the Server Core one the copied DLLs expect.

### 5. Probe the APIs systematically

For anything beyond one tool, the Win32 API test framework ([PR #22](https://github.com/zippy1981/windows-nano-demos/pull/22), plan in [PR #12](https://github.com/zippy1981/windows-nano-demos/pull/12)) checks three levels per image and Windows version:

- **L1:** the DLL loads
- **L2:** its exports resolve, checked against a Server Core System32 inventory
- **L3:** behaviour checks, each in a child process with a timeout

Each image and version has a committed baseline, so CI fails only when something gets worse.

### 6. Fall back to Server Core, and say why

When steps 1 to 5 don't produce a working Nano Server image, set the image's default `BASE_IMAGE` to Server Core, or override one version through `base-image-overrides` (ADR 0009). Record the exact error in a Dockerfile comment and the image README, so a later base image release can be retested.

## What we found, image by image

### Images that run on Nano Server with pieces from Server Core

| Image | Missing on Nano Server | How we found it | Fix |
| --- | --- | --- | --- |
| PHP ([README](nano-server/nano-server-php/README.md)) | `vcruntime140.dll`, `vcruntime140_1.dll`, `msvcp140.dll` | PHP and its extensions import the Visual C++ runtime. | Server Core doesn't ship it either. A Server Core stage used to install the [VC++ redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist) and copy the three DLLs. Now the base image ships them ([windows-nano-baseimages#14](https://github.com/zippy1981/windows-nano-baseimages/issues/14), ADR 0017). |
| PHP | `where.exe` | The smoke test's `where micro` failed. | `where.exe` used to be copied from the Server Core stage. Now the smoke test runs the tools by name, so nothing needs `where.exe` (#71). |
| SSH ([README](nano-server/nano-server-ssh/README.md)) | `netapi32.dll`, `whoami.exe` | `sshd.exe`, `sshd-session.exe` and `ssh.exe` exited with `0xC0000135`, and their imports include `netapi32.dll`. | Both are copied from a Server Core stage of the same version. [Win32-OpenSSH](https://github.com/PowerShell/Win32-OpenSSH) then runs, as a LocalSystem service so it can create user tokens. |
| MySQL ([draft PR #33](https://github.com/zippy1981/windows-nano-demos/pull/33)) | The same three VC++ runtime DLLs, plus `icacls.exe` | `mysqld` imports the Visual C++ runtime. The entrypoint's `icacls` call failed because Nano Server has no `icacls`. | The base image's runtime DLLs, as for PHP. `icacls` turned out not to be needed, because a folder created under `C:` is already writable by ContainerUser. MySQL 8.4 runs as ContainerUser on ltsc2019, ltsc2022 and ltsc2025. |
| Caddy artifact cache ([PR #31](https://github.com/zippy1981/windows-nano-demos/pull/31)) | `certutil.exe` and `certoc.exe` | Neither exists on Nano Server ltsc2025. | The cache's root CA is imported by writing the certificate to the registry, under `HKLM\SOFTWARE\Microsoft\SystemCertificates\ROOT`. |

### Images that fell back to Server Core

| Image | What failed on Nano Server | Why we stopped |
| --- | --- | --- |
| Far Manager ([README](server-core/server-core-far/README.md)) | `far.exe -?` exits with `0xC0000135`. Far statically imports `WINSPOOL.DRV`, `COMDLG32`, `SHELL32`, `SETUPAPI`, `IMM32`, `VERSION`, `NETAPI32` and `PSAPI`. | After copying those and their dependencies from Server Core, the error became `0xC0000139`. Nano Server's own core DLLs lack exports that the desktop DLLs need, so the copied DLLs can't run on it. The image is Server Core for every version. |
| lessmsi ([README](server-core/server-core-lessmsi/README.md)) | `lessmsi.exe` is a 32-bit .NET Framework program with 32-bit native DLLs, and reads packages through `msi.dll`. | Nano Server has no WoW64, no .NET Framework and no Windows Installer, so none of this can be supplied by copying DLLs. The image is Server Core for every version. |
| SSH on ltsc2025 only ([README](nano-server/nano-server-ssh/README.md)) | sshd runs, but every local-account logon fails in LSA: [`LsaLogonUser`](https://learn.microsoft.com/en-us/windows/win32/api/ntsecapi/nf-ntsecapi-lsalogonuser) S4U returns `0xC00000DF` (`STATUS_NO_SUCH_DOMAIN`), and `LogonUser` fails with error 1355. | The computer name and the local SAM look right, and copying the LSA-related DLLs from Server Core didn't help. ltsc2019 and ltsc2022 stay on Nano Server, and 2025 uses Server Core through `base-image-overrides`. The root cause is still unknown. |

### Version-specific findings

- **Neovim** ([PR #16](https://github.com/zippy1981/windows-nano-demos/pull/16)): on Nano Server ltsc2019, [Neovim](https://github.com/neovim/neovim/releases) 0.11.3 and later exit with `0xC0000142`. On ltsc2022, 0.11.7 and later exit with code 255 and print nothing when stdout is Docker's pipe. Both were bisected by running each release. Each Windows version is pinned to the newest release that works: 0.11.2 on 2019, 0.11.6 on 2022, and 0.12.6 on 2025.
- **32-bit programs:** Nano Server has no WoW64 layer ([WoW64 implementation details](https://learn.microsoft.com/en-us/windows/win32/winprog64/wow64-implementation-details)). On ltsc2025, `C:\Windows\SysWOW64` contains only `edit.exe`. The 32-bit [nginx for Windows](https://nginx.org/en/docs/windows.html) exits with `0xC0000135`. Copying Server Core's `SysWOW64` and `wow64*.dll` gets further, then fails at 32-bit process startup with `0xC0000481`, and importing the WoW64 registry keys is refused during the build. We stopped there and use 64-bit tools only, such as Caddy for the artifact cache.
- **Pseudo consoles:** [`CreatePseudoConsole`](https://learn.microsoft.com/en-us/windows/console/createpseudoconsole) works on Nano Server. The probe in PR #22 checks it, and the console editor plan ([PR #15](https://github.com/zippy1981/windows-nano-demos/pull/15)) relies on it.

### What the API probe found on Nano Server ltsc2025

The first baselines from [PR #22](https://github.com/zippy1981/windows-nano-demos/pull/22) list the following behaviour-level gaps. Server Core baselines have only 26 to 33 lines each.

- **DLLs that don't exist:** `avrt`, `d3d11`, `dxgi`, `gdiplus`, `hid`, `winusb`, `winscard`, `wininet`, `urlmon`, `msi`, `mscoree`, `odbc32`, `opengl32`, `riched20`, `uxtheme`, `credui`, `clbcatq`, `msvcp140`, `vcruntime140` and `windowscodecs`.
- **Present but failing:**
  - `user32`: window creation, the clipboard and `MapVirtualKey`
  - `gdi32`: `CreateCompatibleBitmap` and `CreateFontIndirectW`
  - `shell32`: `SHGetKnownFolderPath`, `ShellExecuteExW` and `SHFileOperationW`
  - `kernel32.CreateSymbolicLinkW`, `msvcrt.setlocale`, `netapi32.NetGetJoinInformation` and `pdh.PdhAddEnglishCounterW`
  - COM `CoCreateInstance` for `FileSystemObject`, `WbemLocator` and `XMLHTTPRequest`

So a tool that draws windows, uses the shell's file operations, needs MSI or .NET Framework, or talks to WMI through COM won't run on Nano Server, and copying DLLs is unlikely to fix it.

## Replacing missing programs with ReactOS or Wine builds

Two plans look at filling Nano Server's gaps with open-source builds of the missing programs, instead of with Server Core:

- **[ReactOS](https://reactos.org/)** ([plan, PR #9](https://github.com/zippy1981/windows-nano-demos/pull/9)): ReactOS releases are x86 only, which Nano Server can't run without WoW64, so the plan uses the x64 nightly builds. Those import `kernel32!__chkstk`, which Microsoft's x64 `kernel32.dll` doesn't export, so they fail with `0xC0000139`. A small shim DLL that forwards kernel32 and provides `__chkstk` made 20 of the 25 tools tried work.
- **[Wine](https://gitlab.winehq.org/wine/wine)** ([plan, PR #11](https://github.com/zippy1981/windows-nano-demos/pull/11); implementation, [PR #21](https://github.com/zippy1981/windows-nano-demos/pull/21)): Wine builds its programs as PE files, and nine of them work unmodified on every Nano Server version. A build-time import check refuses any module that needs Wine's own core DLLs or a Unix library.

## Helper scripts and skills

[CLAUDE.md](CLAUDE.md) summarises the conventions for Claude Code sessions and agents. These scripts save time, and tokens, for people and agents alike:

| Task | Script | Skill or agent |
| --- | --- | --- |
| What's open, what's running, which worktrees are dirty | `uv run python scripts/repo_status.py` | `repo-status` |
| Why a PR or run failed | `uv run python scripts/ci_triage.py --pr <n>` | `ci-triage`, `ci-watcher` |
| Merge conflicts in list-like files (the README image table) | `uv run python scripts/union_merge.py README.md` | `pr-shepherd` |
| Remove an experiment's containers and images | `./scripts/Remove-DockerArtifacts.ps1 -Prefix <p> -WhatIf` | `safe-docker-cleanup` |
| Start a new image folder | `./scripts/New-NanoServerImage.ps1 -Name <name> -Url <artifact-url>` | `image-scaffolder`, `windows-demo-scaffolder` |
| Build and smoke-test one image as CI does, then clean up | `uv run python scripts/local_image_check.py <folder> --version 2025` | `local-image-check`, `windows-container-builder` |
| Which pinned tool versions are behind upstream | `uv run python scripts/check_versions.py --outdated` | `version-check`, `windows-deps-updater` |
| Which pinned downloads the binary scan covers, or fetch one the way `scan-binaries.yml` does (ADR 0025) | `uv run python scripts/binary_pins.py matrix` | `scan-binaries.yml`, `cicd-engineer` |
| Which published images and tags the image scan covers, or how one splits at its base (ADR 0025) | `uv run python scripts/scan_images.py matrix` and `layers --image <name> --tag <tag> --out <dir>` | `scan-images.yml`, `cicd-engineer` |
| Which Go release lines in the matrix need work (daily alert issue) | `uv run python scripts/go_releases.py` | `go-release-alert.yml` |
| Lint the workflows (pinned actionlint, downloaded once) | `uv run python scripts/actionlint.py` | `actionlint`, `workflow-author` |
| Why containers won't build or run on this host | `./scripts/Test-ContainerHost.ps1` | `container-host-check`, `windows-host-doctor` |
| Is there enough free space on Docker's data-root drive for the runner fleet (ADR 0021) | `./ci/runner-fleet/Test-FleetDiskSpace.ps1` | `cicd-engineer` |
| Install the pinned RunnerFleet module, checked against its SHA-256 (ADR 0023; the module lives in [kothar-hq/windows-runner-fleet](https://github.com/kothar-hq/windows-runner-fleet)) | `./ci/runner-fleet/Install-RunnerFleet.ps1` | `cicd-engineer` |
| The mechanical part of a governance audit | `uv run pytest -q --tb=line` | `governance-scan`, `governance` |

### Reading a failed build

When `docker build` or a smoke test fails in `build-windows-image.yml`, the step prints one annotation, so the failure shows on the run's summary page and the PR checks without opening the log:

```text
docker build failed (ltsc2022): Step 8/18 : RUN $zip = 'C:\pandoc.zip'; curl.exe ... failed with exit code 255 (0xFF). The shell (pwsh or cmd) died without printing an error. ...
```

- **The step** is the Dockerfile instruction that failed, from Docker's `Step N/M :` line, cut to a readable length.
- **The exit code** is the one in Docker's `returned a non-zero code: N` line, in decimal and hex. `docker build` itself only ever exits 1. A negative decimal such as -1073741515 is the same NTSTATUS as `0xC0000135`.
- **The hint** comes from `scripts/exit-code-hints.json`: 255 (the shell died silently, for example `Expand-Archive` on the ltsc2019 and ltsc2022 `-pwsh` bases; extract with tar), `0xC0000135` (DLL not found, or a 32-bit exe on Nano), `0xC0000139` (entry point not found), `0xC0000142` (DLL init failed), `0xC0000409` and `0xC0000005`. Add a row there when you learn a new cause; the workflow and `ci_triage.py` both read it.
- **The step summary** repeats it with the last 20 lines of output, without the "Pulling fs layer" and "Already exists" noise.

A failed smoke test is annotated with the message its script threw, and the exit code if it ended in a failing native command.

`scripts/Write-BuildFailure.ps1` does the work; `build-windows-image.yml` tees the build output to a file and calls it. To see what it would print for a log you have, run `./scripts/Write-BuildFailure.ps1 -Kind build -LogPath build.log -ExitCode 1 -SummaryPath out.md`.

To triage a run from your terminal, use `uv run python scripts/ci_triage.py --run <id>`. It shows the same step and decoded code. When the latest attempt of a run is still running, or passed after a re-run, it says so and triages the most recent earlier attempt that failed ("attempt 3 in progress with no failed jobs; attempt 2 failed: ...").

### Scaffolding a new image

`scripts/New-NanoServerImage.ps1` writes a first-draft `Dockerfile`, `build.cmd` and `README.md` under `nano-server/nano-server-<name>`, plus `.github/workflows/<name>-container.yml`:

```powershell
./scripts/New-NanoServerImage.ps1 -Name ripgrep `
    -Url https://github.com/BurntSushi/ripgrep/releases/download/14.1.1/ripgrep-14.1.1-x86_64-pc-windows-msvc.zip `
    -VersionString 14.1.1
```

The script refuses to overwrite an existing folder or workflow unless `-Force` is passed, and supports `-WhatIf`. It uses `tar.exe` by default; pass `-ExtractionTool 7z.exe` for a Deflate64 ZIP that tar cannot read, or `-ExtractionArguments` for another extractor. It writes LF Dockerfiles, READMEs and workflows and a CRLF `build.cmd`. The generated workflow calls `.github/workflows/build-windows-image.yml`, with the image folder and reusable workflow in its path filters. It does not add the smoke test, `.gitignore` or root README row; the generated README lists those as remaining work.

## PowerShell lint

The PowerShell lint workflow runs PSScriptAnalyzer 1.25.0 over every tracked `.ps1`, `.psm1` and `.psd1` file. It uses `PSScriptAnalyzerSettings.psd1` and two custom rules from `tools/psscriptanalyzer/RepoRules.psm1`:

- every script has `[CmdletBinding()]` on its param block, plus an empty `param()` if it takes no parameters
- every script starts with comment-based help with a `.SYNOPSIS`, before `[CmdletBinding()]`. A `#Requires` line goes after the help, or `Get-Help` doesn't find it.

Warnings fail the check too. Fix a finding, or suppress it in the code with `[Diagnostics.CodeAnalysis.SuppressMessageAttribute(...)]` and a justification. To run it locally without installing the module, use the PowerShell image:

```pwsh
docker run --rm -v "${PWD}:C:\src" -w C:\src windows-nano-powershell:2025 pwsh -File scripts/Invoke-RepoScriptAnalyzer.ps1
```

The same workflow's `pester` job runs every tracked `*.Tests.ps1` file with Pester 5.9.1 on a GitHub-hosted Windows runner, through `scripts/Invoke-RepoPester.ps1`. Tests mock docker, gh, curl and the disk, so they never need a docker daemon. Run them locally with:

```pwsh
./scripts/Invoke-RepoPester.ps1
```

## Pre-commit hooks

The repo has [pre-commit](https://pre-commit.com/) hooks that run before each commit:

- ruff format and lint
- markdownlint
- the pytest suite: the convention tests from ADR 0011 plus unit tests

The pytest hook and the Repo tests workflow run with `--cov`, which fails if the tests cover less than 95% of `scripts/` (`[tool.coverage]` in `pyproject.toml`). CI also adds the coverage table to the run summary, and uploads the coverage and test results to [Codecov](https://codecov.io/gh/zippy1981/windows-nano-demos), which comments on pull requests with the coverage of the changed lines (`codecov.yml`). The Codecov checks are informational; the local 95% gate is the one that blocks. To see what isn't covered, run `uv run pytest -q --cov --cov-report=json` and then `uv run python scripts/coverage_gaps.py`. A test that checks every image, workflow or badge is parametrized over them, so each one passes or fails on its own instead of the loop stopping at the first failure.

They use the repo's own uv-managed tools, so you need [uv](https://docs.astral.sh/uv/), and Node.js for `npx`, on your PATH. Install them once per clone:

```bash
uv run pre-commit install
uv run pre-commit run --all-files   # optional: check everything now
```

The hooks are configured in [.pre-commit-config.yaml](.pre-commit-config.yaml). CI runs the same checks in the Repo tests and Lint Markdown workflows, so a commit made without the hooks still fails in its pull request.

## Checklist for a new image

1. Install the tool in a throwaway Nano Server container and run `--version` on 2019, 2022 and 2025. Decode any NTSTATUS exit code.
2. If a DLL is missing, read the import table and diff System32 against Server Core of the same version.
3. Copy only self-contained DLLs from a Server Core build stage of the same version. Never copy them from the host.
4. If copying turns into `0xC0000139`, or the tool needs a subsystem that isn't there (desktop UI, WoW64, LSA logon on 2025), use Server Core and record the exact error in the Dockerfile and README.
5. Write a `smoke-test.ps1` that exercises the real feature, not just `--version`, and add the image to the API probe's targets if it adds DLLs.
6. Follow the image conventions in [ADR 0008](docs/adr/0008-images-take-windows-version-defaulting-to-2025-built-as-a-matrix.md) and the [windows-demo-scaffolder agent](.claude/agents/windows-demo-scaffolder.md), and check with `uv run pytest` (ADR 0011).
7. Download every archive to a file before unpacking it. Never pipe a download into `tar`: on Windows, libarchive silently drops the first ~64 KB of a zip read from a pipe and exits 0 ([windows-nano-baseimages#8](https://github.com/zippy1981/windows-nano-baseimages/issues/8)). `tests/test_no_tar_from_pipe.py` fails on any `| tar` outside a comment.

## Further reading

- [Windows container base images](https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/container-base-images): what Nano Server and Server Core each include.
- [Windows container version compatibility](https://learn.microsoft.com/en-us/virtualization/windowscontainers/deploy-containers/version-compatibility): which base image versions run on which hosts, under process and Hyper-V isolation.
- [Hyper-V isolation](https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/hyperv-container): the default isolation on this repo's Windows 11 runner host.
- [MS-ERREF: NTSTATUS values](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-erref/596a1078-e883-4972-9bbc-49e60bebca55) and [Win32 system error codes](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes): decoding exit codes and API errors.
- [PE format](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format): import tables.
- This repo:
  - [README](README.md): the list of images
  - [ADRs](docs/adr/README.md)
  - [Patch Tuesday plan](plans/patch-tuesday-image-refresh.md)
  - each image's README under `nano-server/` and `server-core/`
  - the [agents](.claude/agents/README.md)
