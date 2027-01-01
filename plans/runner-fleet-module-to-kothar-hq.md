# Move the RunnerFleet module to kothar-hq

## Goal

The `RunnerFleet` PowerShell module lives in its own public repository, `kothar-hq/windows-runner-fleet`, with its history, CI, releases on the PowerShell Gallery and GitHub, a licence and a security policy. windows-nano-demos keeps only its configuration (`ci/runner-fleet/fleet.psd1`), the wrapper scripts and the runner image, and runs a pinned, checksum-verified release of the module. Done when the fleet on the host runs from that release, and `ci/runner-fleet/RunnerFleet/` is gone from this repository.

## Context

- The module was built in the stack ending in `fleet/generic-module` (ADR [0021](../docs/adr/0021-runners-check-free-disk-space-before-every-job.md), [0022](../docs/adr/0022-the-runner-fleet-module-is-configured-per-owner.md)). After that stack, everything the module needs is in `ci/runner-fleet/RunnerFleet/`:
  - `RunnerFleet.psd1`, `RunnerFleet.psm1`, `README.md` (the getting-started guide and the configuration schema);
  - `compose/compose.yaml`, `compose.nocache.yaml`, `compose.runners.yaml`, `compose.ci.yaml`;
  - `tests/RunnerFleet.Tests.ps1` (Pester, run against this repository's config and an organization's).
- Its history is older than the folder: the compose files and scripts began in `ci/runner-fleet/` (ADR [0015](../docs/adr/0015-runner-fleet-and-artifact-cache-run-under-docker-compose.md), [plan](runner-fleet-compose.md)).
- What stays tied to windows-nano-demos: `ci/runner-fleet/fleet.psd1`, the wrappers (`Start-RunnerFleet.ps1` and the rest), the `Compose files` workflow that tests on the self-hosted host, the runner image `nano-server/nano-server-gh-runner/` with its job-started disk hook, and the Python convention tests in `tests/test_compose.py`.
- kothar-hq exists, and the owner is an admin. Its repositories include `repo-template`, `host-container-capabilities` and `plans`. `repo-template` brings markdownlint, categorized ADRs (`OP-`, `BIZ-`, `SEC-`, `PLT-` under `docs/adr/<category>/`, which must be `Accepted` on `main`), `scripts/validate-adrs.py`, issue and PR templates, `plans/`, and agents for planning, ADRs, workflow, Markdown and code review. `host-container-capabilities` is the precedent for a released package: MIT, `SECURITY.md` with private vulnerability reporting, `CODEOWNERS`, Dependabot, `CHANGELOG.md`, and a release workflow that publishes when a merged pull request changes the version.
- windows-nano-demos has no licence file. The module name `RunnerFleet` is free on the PowerShell Gallery (checked 2026-12-10).
- Issue #91 plans several runners in one container and more runner settings; open PR #94 (`fleet/configurable-runners`) implements its first four items. #94 is two changes in one:
  - **Runner image** (`nano-server/nano-server-gh-runner/`): `RUNNER_COUNT`, `RUNNER_GROUP`, `RUNNER_WORKDIR`, `RUNNER_EPHEMERAL`, `RUNNER_DISABLE_UPDATE`, `RUNNER_NO_DEFAULT_LABELS`, the supervisor that restarts a runner that exits, `start.ps1 -Mode Plan|Prepare`, `run-runner.ps1 -Count`, the smoke test, and ADR 0019. None of it depends on the module.
  - **Fleet** (`ci/runner-fleet/`): `-RunnersPerContainer`, `-Labels` and `-DisableUpdate` on the old start scripts, and `Stop-ActionRunners.ps1` waiting for every runner in a container. These edit the loose scripts and compose files that the stack moved into the module and rewrote around `fleet.psd1`, so they can't be rebased, only rewritten.
  - Both #94 and #113 add `RUNNER_GROUP` to `start.ps1`.

## Decisions

1. **Repository: `kothar-hq/windows-runner-fleet`, public; the module keeps the name `RunnerFleet`.** The name says what it is to someone searching GitHub, follows the org's kebab-case names, and the module name is already in every command and test.
2. **Extract with history (`git filter-repo`), not a fresh start.** The history is small, confined to a few paths, and explains decisions the ADRs refer to. A fresh start would lose `git blame` on the safety rules. The extraction keeps `ci/runner-fleet/RunnerFleet/` and the compose files' earlier paths, and renames them to the repository's root. The old loose scripts stay behind: the module's first commit records where they went.
3. **The runner image stays in windows-nano-demos.** It builds on `zippy1981/nanoserver-base`, is published by this repository's image refresh (ADR 0006), and is one of the demos. The module documents the image's contract (`RUNNER_URL`, `RUNNER_TOKEN`, `RUNNER_NAME`, `RUNNER_LABELS`, `RUNNER_GROUP`, the job-started hook and the disk probe volume), so other images can meet it.
4. **windows-nano-demos consumes a pinned GitHub release, verified by SHA-256; outside owners use the PowerShell Gallery.**
   - **Pinned release (recommended here).** A new `ci/runner-fleet/Install-RunnerFleet.ps1` downloads `RunnerFleet-<version>.zip` from the release, checks it against the SHA-256 pinned beside the version, unpacks it under `%LOCALAPPDATA%`, and the wrappers import that path. It is the pattern `Install-Compose` already uses (ADR 0015). The module runs as administrator with the Docker pipe, so a pinned hash matters more than convenience. It needs no Gallery account or API to start the fleet, and `version-check` can report a newer release.
   - **PowerShell Gallery** gives outside owners `Install-PSResource RunnerFleet`. Gallery versions can't be replaced, but packages aren't signed, and the wrappers would trust whatever the Gallery account publishes.
   - **Git submodule: rejected.** Every worktree, agent session and CI checkout would need `--recurse-submodules`. It pins a commit, not a release, and breaks the "branch in a worktree" workflow in CLAUDE.md.
5. **Versioning: SemVer, from `ModuleVersion` in the manifest.** Stay on 0.x until the configuration schema is stable. Add `SchemaVersion = 1` to the schema, so a breaking change to the configuration file is a major version and `Get-FleetConfig` can name the version it needs. A release is a merged pull request that changes `ModuleVersion`, as in `host-container-capabilities`. The release workflow tags `vX.Y.Z`, attaches the zip and `SHA256SUMS`, and publishes to the Gallery from an environment that needs the owner's approval. `CHANGELOG.md` records each version.
6. **CI in the new repository runs on GitHub-hosted runners only.**
   - `ubuntu-latest`: markdownlint and ADR validation (from the template), PSScriptAnalyzer 1.25.0 with this repository's two custom rules, actionlint, and pytest for the compose files' safety rules (moved from `tests/test_compose.py`).
   - `windows-latest`: Pester, because the module calls Windows APIs and paths.
   - `windows-2025`: `compose config` for every file combination, and the end-to-end `Test-FleetCompose` (cache, client downloads, runner connectivity) under process isolation on the hosted runner's own Docker engine, on a schedule, on manual runs, and on pull requests that change `compose/`.
   - **No self-hosted leg.** A public repository with self-hosted runners is the risk the README warns about. The real-host test stays here: windows-nano-demos' `Compose files` workflow runs each pinned version on the fleet's host before the pin moves.
7. **Licence: MIT,** as `host-container-capabilities`. The owner must confirm, because windows-nano-demos has no licence today. **`SECURITY.md`:** private vulnerability reporting, only the latest release supported, and what the module does on a host: Docker pipe access is administrator access, it never prunes, it never touches containers outside `Prefix`, and tokens are held only for one `compose up`.
8. **ADRs in the new repository use the template's categories:**
   - `PLT-0001`: runners are Windows containers on the host's Docker pipe, under Compose (from ADR 0003 and 0015);
   - `PLT-0002`: per-owner configuration (from ADR 0022);
   - `OP-0002`: the disk-space guard (from ADR 0021);
   - `OP-0003`: releases and distribution (decisions 4 and 5);
   - `SEC-0001`: the security model (fork guard, persistent runners, run-time tokens, the `Prefix` bound).

   They are written as `Accepted` before they reach `main`, as the template requires. ADR: **"The runner fleet module lives in kothar-hq/windows-runner-fleet and is consumed as a pinned release"** (ADR 0023 here) records the move and points 0015, 0021 and 0022 at their successors.
9. **#91 and #94 split along the same line as the module.**
   - **The image half stays here and ships.** Fewer containers and more than five jobs a host are worth it, even though an extra runner saves little memory. It is rebased onto #113 as a new stacked PR, drops its own `RUNNER_GROUP` in favour of #113's, and keeps ADR 0019. The image's contract (decision 3) gains `RUNNER_COUNT` and the other settings, so the module can rely on them.
   - **The fleet half moves to the new repository and is rewritten in the module,** not in the loose scripts: `Runner.PerContainer`, `Runner.DisableUpdate` and `Runner.Ephemeral` in the configuration schema (`Runner.Labels` already exists after #113), passed through `compose/`, and `Stop-ActionRunner` draining every runner in a container. It lands after the first release, so the extracted history and `0.3.0` match what this repository runs today.
   - **#91's later items go with the half they belong to.** "Any number of containers" (one Compose service with `--scale`) and "ephemeral runners with just-in-time configs" (a host-side supervisor) are fleet work and become issues in the new repository, unscheduled. `RUNNER_EPHEMERAL` in the image is the building block for the second. "Per-repository settings in one file" is done by `fleet.psd1` (ADR 0022). "Try it on the host" is done twice: once for the image here, once for the fleet setting there.
   - **#94 is closed** with a link to its replacements, and **#91 is closed** once the image half merges and its fleet items are filed in the new repository, each issue linking back.

## Plan

### Phase 0: Decisions the owner makes

- [x] **Owner**: confirm the repository name, public visibility, the MIT licence, and who holds the PowerShell Gallery account (two-factor authentication on). Accept: answers recorded on this plan's PR. _Done 2026-12-11: public, MIT, Gallery account held by zippy1981 (ownership can move later through the package's owners)._
- [x] **Owner**: merge the module stack (`fleet/disk-size-check` … `fleet/generic-module`). Accept: `ci/runner-fleet/RunnerFleet/` is on `main`. _Done: #111, #112 and #113 merged._
- [x] **container-author**: split #94 (decision 9). Open a new PR with only the image half, stacked on `fleet/generic-module` (#113) and retargeted as the stack merges (the `pr-shepherd` skill), without its own `RUNNER_GROUP` change, and close #94 with links to it and to the fleet issue. Accept: the new PR touches nothing under `ci/runner-fleet/`, its smoke test passes for every Windows version, and #94 is closed. _Done: #117 (image half, merged), #94 closed._
- [x] **Owner**: on the host, run `./nano-server/nano-server-gh-runner/run-runner.ps1 -Name "$env:COMPUTERNAME-multi" -Count 2 -Labels multi-test` with the image from that PR, check both runners come online and each takes a job, then remove them. Accept: noted on the PR before it merges. _Done 2026-12-11: two runners in one container each took a job (`pwsh 7.6.11`), noted on #117._

### Phase 1: Get the module ready to leave

- [x] **powershell-author**: add `SchemaVersion` (required, `1`) to the schema, `Get-FleetConfig` and `fleet.psd1`, and fail with a clear message on an unknown version. Accept: Pester passes, including a test for an unsupported version, and `./scripts/Invoke-RepoPester.ps1` is green. _Done in windows-runner-fleet#7 (0.3.0)._
- [x] **powershell-author**: make `RunnerFleet.psd1` packable: `FileList`, `LicenseUri`, `ProjectUri` and `ReleaseNotes` pointing at the new repository, and no path outside the module folder. Accept: `Test-ModuleManifest` passes, and `Publish-PSResource -WhatIf` (or `Compress-PSResource`) on the folder builds a package. _Done in windows-runner-fleet#7._
- [x] **python-author**: split `tests/test_compose.py` into the rules about the compose files (they move) and the rules about `fleet.psd1` and the wrappers (they stay). Accept: `uv run pytest` passes, and the moving tests read only `ci/runner-fleet/RunnerFleet/`. _Done in #123: the compose rules moved; later ported to Pester in windows-runner-fleet#14._
- [x] **Owner**: freeze changes to `ci/runner-fleet/RunnerFleet/` from here to Phase 5. Accept: noted in the repository's open PRs. _Done: no changes landed there before #123 deleted it._

### Phase 2: Create the repository (owner, by hand)

- [x] **Owner**: `gh repo create kothar-hq/windows-runner-fleet --public --template kothar-hq/repo-template`. Turn on private vulnerability reporting, protect `main` (required checks, no force push), add `CODEOWNERS`, and create a `release` environment that requires the owner's approval and holds `PSGALLERY_API_KEY`. Accept: the repository exists, and `gh api repos/kothar-hq/windows-runner-fleet/environments/release` shows the reviewer. _Done (created private, made public 2026-12-11). `main` protected (PRs, squash only); `release` environment with a required reviewer and protected branches only._

### Phase 3: Extract with history

- [x] **cicd-engineer**: in a fresh clone of windows-nano-demos (never the main checkout or a worktree), keep only the module's paths and move them to the root: _Done._

  ```sh
  git clone --no-local --single-branch --branch main <windows-nano-demos> runner-fleet-extract
  cd runner-fleet-extract
  git filter-repo \
    --path ci/runner-fleet/RunnerFleet/ \
    --path ci/runner-fleet/compose.yaml --path ci/runner-fleet/compose.ci.yaml --path ci/runner-fleet/compose.runners.yaml \
    --path-rename ci/runner-fleet/RunnerFleet/: \
    --path-rename ci/runner-fleet/compose.yaml:compose/compose.yaml \
    --path-rename ci/runner-fleet/compose.ci.yaml:compose/compose.ci.yaml \
    --path-rename ci/runner-fleet/compose.runners.yaml:compose/compose.runners.yaml
  ```

  Accept: `git log --follow compose/compose.yaml` reaches the ADR 0015 commits, and the tree has only the module, `compose/` and `tests/`.
- [ ] **cicd-engineer**: scan the extracted history for secrets with gitleaks (pinned version) before anything is pushed. Accept: no findings, or each finding shown to the owner and resolved. _Not done as written: no gitleaks result was recorded. Before making the repository public, the full history (20 commits, all branches) was scanned with git and secret patterns instead, with no findings; most of it was already public in this repository and in kothar-hq/repo-template._
- [x] **cicd-engineer**: merge the extracted history into a branch of the new repository with `--allow-unrelated-histories`, over the template's files, and open a pull request. Accept: the PR shows the module at the root and the template's files intact, and its history includes the windows-nano-demos commits. _Done._

### Phase 4: The new repository's CI, docs and first release

- [x] **workflow-author**: `ci.yml` with the jobs in decision 6, pinned actions, `permissions: contents: read`, timeouts, and path filters for the `windows-2025` end-to-end job. Accept: actionlint is clean, and every job is green on the Phase 3 PR. _Done; compose-e2e waits for the Docker engine (windows-runner-fleet#9)._
- [x] **python-author**: the compose safety tests from Phase 1, under uv with `UV_PYTHON`. Accept: the pytest job is green. _Done, then replaced: windows-runner-fleet#14 ported them to Pester and removed Python (its PLT-0004)._
- [x] **powershell-author**: bring the two PSScriptAnalyzer custom rules and `PSScriptAnalyzerSettings.psd1`. Accept: the analyzer job reports no findings. _Done._
- [x] **workflow-author**: `release.yml`, following `host-container-capabilities`: when `ModuleVersion` changes on `main`, build the zip and `SHA256SUMS`, create the `vX.Y.Z` release, then publish to the Gallery from the `release` environment. Accept: a dry run (`workflow_dispatch` with publishing off) produces the zip and checksums as artifacts. _Done in windows-runner-fleet#7._
- [x] **adr**: write `PLT-0001`, `PLT-0002`, `OP-0002`, `OP-0003` and `SEC-0001` (decision 8), and add them to the index. Accept: `python3 scripts/validate-adrs.py` passes. _Done._
- [x] **markdown-reviewer**: review `README.md` (from the module's), `SECURITY.md`, `CHANGELOG.md` and `LICENSE`, and hand fixes to **markdown-fixer**. Accept: the template's Markdown lint job is green. _Done._
- [x] **Owner**: merge the PR, then approve the `release` environment for the first version, `0.3.0`. Accept: `Find-PSResource RunnerFleet -Version 0.3.0` finds it, and the GitHub release has the zip and `SHA256SUMS`. _Done 2026-12-11: v0.3.0 on GitHub and the PowerShell Gallery._

### Phase 5: windows-nano-demos runs the release

- [x] **powershell-author**: `ci/runner-fleet/Install-RunnerFleet.ps1`, with the version and SHA-256 pinned in it, downloading the release zip to a file (never piped into `tar`) and checking the hash. Point every wrapper at the module it returns, then delete `ci/runner-fleet/RunnerFleet/`. Accept: Pester tests for the installer (good hash, bad hash deleted, reuse) pass, and the wrappers' parameter-parity tests pass against the installed module.
- [x] **python-author**: keep the `fleet.psd1` and wrapper tests, add a test that the installer pins a version and a 64-hex SHA-256, and add `RunnerFleet` to `scripts/check_versions.py` so `version-check` reports new releases. Accept: `uv run pytest` passes with coverage of `scripts/` at 95% or more.
- [x] **workflow-author**: the `Compose files` workflow installs the pinned module and runs `test-compose.ps1` against it. The PowerShell lint workflow's Pester job no longer finds the module's tests here. Accept: both workflows are green on the PR.
- [x] **adr**: ADR 0023 here (decision 8), updating the index and adding "Superseded in part by 0023" notes to 0015, 0021 and 0022. Accept: the ADR index lists 0023, and markdownlint passes.
- [x] **cicd-engineer**: update `ci/runner-fleet/README.md`, `DEVELOPER.md` and `.claude/agents/README.md` to point at the new repository, and update `CLAUDE.md` and `AGENTS.md` together if any rule changes. Accept: no link to `ci/runner-fleet/RunnerFleet/` is left (`git grep`), and markdownlint passes.

### Phase 6: Cut over on the host

- [x] **Owner**: on the host, run `./ci/runner-fleet/Start-RunnerFleet.ps1 -WhatIf`, then `./ci/runner-fleet/Start-RunnerFleet.ps1`. The compose files are unchanged, so `compose up` leaves the running containers as they are. Accept: the `-WhatIf` output names the same five runners, project and network as before, `docker ps` shows no recreated runner, and the next workflow run passes. _Done 2026-12-11, but not as written. The compose files weren't unchanged in effect: every start recreates the runners (the token is in their configuration, windows-runner-fleet#15), and the running ones predated the disk guard. The runners moved to `docker.io/zippy1981/windows-nano-gh-runner:2022` (#124). Draining without `-IncludeFleet` cut off one job, re-run after a force-cancel (README fixed in #125). The base-image runners were cut over too. All seven runners are online with the disk probe, and a job log shows `Disk check: 54.92 GB free`._
- [x] **governance**: audit both repositories for links, ADR references, and agents or skills that still name the old paths. Accept: a gap report with nothing above "low". _Done 2026-12-11: this repository is clean; windows-runner-fleet had three broken PLT-0004 links (fixed in its #16), and its Accepted SEC-0001 still names the old pytest file._

### Phase 7: #91's fleet work in the new repository

- [x] **planning**: file issues in `kothar-hq/windows-runner-fleet` for several runners per container (the fleet half of #94), any number of containers with `--scale`, and ephemeral runners with just-in-time configs, each linking to #91 and #94. Then close #91 here, once the image half has merged. Accept: three issues exist there, and #91 is closed with links to them. _Done: windows-runner-fleet#10, #11 and #12; #91 closed._
- [ ] **powershell-author**: `Runner.PerContainer` (1 to 16, default 1), `Runner.DisableUpdate` and `Runner.Ephemeral` in the schema, `Get-FleetConfig`, `Test-FleetConfig` and the compose files, with `Stop-ActionRunner` waiting for every runner in a container before it stops the container. Accept: Pester passes, including a drain test with two runners in one container, and `compose config` shows `RUNNER_COUNT` for each service. _Partly done in windows-runner-fleet#13 (unreleased; 0.4.0): `Runner.PerContainer` and draining every runner in a container, plus `Disk.WarnFreeGB`. `Runner.DisableUpdate` and `Runner.Ephemeral` are not done._
- [x] **powershell-author**: after `compose up`, the module counts the runners that registered and fails, naming the image, if there are fewer than `Runner.PerContainer` times the container count (an image too old for `RUNNER_COUNT` registers one). `Test-FleetCompose` does the same check. Accept: a Pester test with a mocked one-runner image fails with that message. _Done in windows-runner-fleet#13 (unreleased)._
- [ ] **cicd-engineer**: in windows-nano-demos, move the pin to the release that has it. `fleet.psd1` stays at one runner per container: the 4-core host is limited by CPU and disk, not by containers (#90). Accept: the `Compose files` workflow is green on the host with the new pin. _Waiting for the 0.4.0 release._

## Risks

- **Supply chain: the module runs as administrator with the Docker pipe.** Mitigation: windows-nano-demos pins a SHA-256, not just a version. Gallery publishing needs the owner's approval in the `release` environment, and the Gallery account has two-factor authentication. Authenticode signing is a later step.
- **Secrets in the extracted history.** Mitigation: the gitleaks scan in Phase 3 runs before the first push, and the extraction keeps only the module's paths.
- **Changes land in both places during the move.** Mitigation: the Phase 1 freeze, and Phase 5 deletes the in-tree copy in the same PR that switches to the release.
- **PR #94 conflicts with the module stack.** Mitigation: Phase 0 splits it before the freeze. The image half no longer touches the fleet, and the fleet half is rewritten in the new repository (decision 9).
- **A configuration asks for several runners per container on an image that can't run them.** An older image ignores `RUNNER_COUNT` and registers one runner, so the fleet silently has fewer runners than configured. Mitigation: the module counts registered runners after it starts the fleet and fails when there are fewer than configured (Phase 7), and the README names the minimum image version for `Runner.PerContainer` greater than 1.
- **The new repository loses the real-host test.** Mitigation: hosted `windows-2025` runs the end-to-end test, and windows-nano-demos' `Compose files` workflow tests each version on the host before its pin moves.
- **A public module invites unsafe setups, such as self-hosted runners on public repositories.** Mitigation: the README's security section comes first, the defaults are conservative, and `SEC-0001` records the model.
- **Licence.** windows-nano-demos has none, so the module has no explicit grant today. Mitigation: the owner confirms MIT in Phase 0, before anything is public.
- **The Gallery name could be taken before the first release.** Mitigation: Phase 4 publishes `0.3.0` as soon as the repository's CI is green.
- **Hosted Windows runners pull base images slowly.** Mitigation: the end-to-end job runs on a schedule and only on pull requests that touch `compose/`.

## Owners

| Agent | Tasks |
| --- | --- |
| Owner (by hand) | Phase 0 decisions, merging the stack, the several-runners host test, creating the repository, the `release` environment and Gallery key, approving releases, the host cut-over |
| `container-author` | The image half of #94 |
| `planning` | The #91 issues in the new repository |
| `powershell-author` | `SchemaVersion`, the packable manifest, analyzer rules in the new repository, `Install-RunnerFleet.ps1`, `Runner.PerContainer` and draining |
| `python-author` | Splitting `tests/test_compose.py`, the moved compose tests, the installer pin test, `check_versions.py` |
| `cicd-engineer` | History extraction, the gitleaks scan, the import PR, docs pointing at the new repository, the pin move for `Runner.PerContainer` |
| `workflow-author` | The new repository's `ci.yml` and `release.yml`, windows-nano-demos' `Compose files` workflow |
| `adr` | ADR 0023 here; `PLT-0001`, `PLT-0002`, `OP-0002`, `OP-0003`, `SEC-0001` there |
| `markdown-reviewer`, `markdown-fixer` | The new repository's README, `SECURITY.md`, `CHANGELOG.md` and `LICENSE` |
| `governance` | The audit after the cut-over |
