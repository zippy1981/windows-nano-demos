# Working in this repo

Windows container images (nanoserver, with servercore where needed), built and tested on self-hosted Windows runners, published to Docker Hub as `zippy1981/<image>`. Read [DEVELOPER.md](DEVELOPER.md) before working on an image, and the [ADRs](docs/adr/README.md) before changing CI or conventions.

## Other agent tools

- [AGENTS.md](AGENTS.md) carries the same rules for Muse Code and OpenCode. When a rule changes, change both files in the same commit.
- OpenCode support is [`opencode.json`](opencode.json) (the skill paths) plus `.opencode/agent/*.md`, thin subagents that point at the playbooks in `.claude/agents/`. Keep the wrappers' descriptions, mode and permissions in sync with the playbooks; `tests/test_opencode_config.py` enforces it.
- `.claude/settings.json` configures Claude Code only. Under OpenCode, set `UV_PYTHON=3.14` and `UV_PYTHON_PREFERENCE=only-managed` in the shell before running `uv`.

## Environment (Windows host)

- **Python:** always through uv (ADR 0010): `uv run pytest`, `uv run python scripts/<x>.py`. `.claude/settings.json` sets `UV_PYTHON=3.14` and `UV_PYTHON_PREFERENCE=only-managed`. Without them uv picks 3.15, which has no PyYAML wheel, and fails building it. If `uv` isn't on PATH, it's at `%LOCALAPPDATA%\Microsoft\WinGet\Packages\astral-sh.uv_*\uv.exe`. `python3` on this host is only the Microsoft Store stub.
- **Before committing:** run `uv run pre-commit run --all-files`, which runs ruff format and check, markdownlint and pytest. Never weaken a test to make it pass. Coverage of `scripts/` must stay at 95% or more: a new script or branch comes with its tests. Parametrize tests over images, workflows and badges rather than looping inside one test.
- **Line endings:** Markdown, YAML, Python, TOML, JSON and Dockerfiles are LF. `.cmd`, `.bat` and `.ps1` are CRLF. In an older CRLF working copy, `sed` and `perl` edits anchored at line ends silently miss, so use the Edit tool or re-check out.
- **PowerShell quirks:** don't name a variable `$args`. Write `${name}:` when a colon follows a variable in a string. A function returns everything it outputs, so send command output to `Out-Host` in helpers.

## Images and CI (ADRs 0008, 0009, 0011)

- **Dockerfiles** start with `ARG WINDOWS_VERSION=2025` and `ARG BASE_IMAGE=zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}` (`-pwshlts` for images that run PowerShell, PowerShell's LTS line: 7.7 can't start a nested `pwsh` on Nano Server, [PowerShell#28635](https://github.com/PowerShell/PowerShell/issues/28635)), and the last stage is `FROM ${BASE_IMAGE}` (ADR 0017). The base already has bsdtar, `jq`, Microsoft Edit, `curl` and the Visual C++ runtime, so images don't add them again, and smoke tests cover only what the image adds. Server Core images use `mcr.microsoft.com/windows/servercore:ltsc${WINDOWS_VERSION}-amd64`. Get any other DLLs from a servercore build stage, never from the host.
- **Build and fetch stages** default to `zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts` (pwsh, curl, bsdtar and jq; llvm-mingw runs on it). Use Server Core only to harvest system DLLs or executables, run MSIs or installers, or for something proven not to work on Nano Server, and say why in a `Server Core needed:` comment directly above its `FROM`. `tests/test_servercore_stages.py` enforces it (ADR 0017).
- **Builds:** `docker build --memory 4g`, because Hyper-V's 1 GB default hangs builds. To check one image locally as CI builds it, use `scripts/local_image_check.py` (the `local-image-check` skill).
- **Never pipe a download into `tar`** (`curl ... | tar -xf -`). On Windows, libarchive silently drops the first ~64 KB of a zip read from a pipe and exits 0 ([windows-nano-baseimages#8](https://github.com/zippy1981/windows-nano-baseimages/issues/8)). Download to a file, then `tar -xf <file>`. `tests/test_no_tar_from_pipe.py` enforces it in every Dockerfile, script and workflow.
- **Workflows:** each image has a small workflow that calls `.github/workflows/build-windows-image.yml`, plus a `<folder>/smoke-test.ps1 -Image <tag>`. Variants use matrix `include` entries with `tag-prefix` (ADR 0005). Only `image-refresh.yml` publishes, and only from `main`.
- **Self-hosted runners** (`[self-hosted, windows, docker]`) are nanoserver containers on the host's Docker pipe. Jobs need the fork guard and a timeout. Never bind-mount the workspace into job containers; use `docker cp`. Each job starts by sweeping CI images older than 12 hours (`Remove-DockerArtifacts.ps1 -TagLike ... -OlderThanHours 12`), because cancelled jobs skip their cleanup.
- **Failed builds** are annotated by `scripts/Write-BuildFailure.ps1` (docker build and smoke test steps): the Dockerfile step, the exit code in hex and a hint from `scripts/exit-code-hints.json`. `scripts/ci_triage.py` decodes the same codes and looks at earlier attempts.
- `tests/` enforces all of this. Run it after touching workflows, Dockerfiles or `build.cmd`.

## Shared host safety

- **The Docker daemon is shared** with five runners and other sessions. Never `docker ... prune`. Name what you create with a unique prefix, and clean up with `scripts/Remove-DockerArtifacts.ps1 -Prefix <p>` (the `safe-docker-cleanup` skill). Never touch `DEARING-HP-Z-nano*` containers.
- **When the disk fills or Docker's layer store wedges** (`hcsshim::ActivateLayer` or `ImportLayer` errors, a stuck prune, a container whose layer is in use), follow the `host-storage-recovery` skill. Restart Docker only between jobs, and with the user's go-ahead: this session isn't elevated, so the user runs the elevated command.
- **Never install services or scheduled tasks**, change power, firewall, DNS, hosts or certificate stores, or touch secrets, without asking.
- **Long builds** run in the background (`run_in_background`), and you wait for the notification.

## GitHub workflow

- **Branch from `origin/main` in a worktree** (`git worktree add ../wt-<name> -b <branch> origin/main`). The main checkout belongs to the user.
- **Commits** end with the attribution trailers the session gives you. PR bodies end with the Claude Code line.
- **CI status:** use the `repo-status` and `ci-triage` skills, or the `ci-watcher` agent, instead of polling or reading whole logs.
- **ADRs:** an accepted ADR is frozen, so change a decision with a new one that supersedes or amends it. `Proposed` can't merge into `main`. The `ADR governance` workflow checks both (ADR 0026).
- **Conflicts, stacks and merges:** follow the `pr-shepherd` skill. Merge only when the user asked and every check on the head commit passed. Never use `--admin`.
- **Parallel agents:** at most about 3 at once. Use haiku for watching and fixing, sonnet for implementing, and opus for design and security review ([.claude/agents/README.md](.claude/agents/README.md)).
