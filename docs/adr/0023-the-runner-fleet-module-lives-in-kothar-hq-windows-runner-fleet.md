# 0023. The runner fleet module lives in kothar-hq/windows-runner-fleet and is consumed as a pinned release

- Status: Proposed
- Date: 2026-12-11
- Related: [0003](0003-self-hosted-nanoserver-runners-using-host-docker-daemon-via-named-pipe.md), [0006](0006-publish-to-docker-hub-only-from-main-via-scheduled-workflow.md), [0015](0015-runner-fleet-and-artifact-cache-run-under-docker-compose.md), [0021](0021-runners-check-free-disk-space-before-every-job.md), [0022](0022-the-runner-fleet-module-is-configured-per-owner.md), [plan](../../plans/runner-fleet-module-to-kothar-hq.md)

## Context

ADR 0022 made the `RunnerFleet` PowerShell module generic, so other owners can run private, self-hosted Windows container builds with it. It still lived in `ci/runner-fleet/RunnerFleet/` of a demo repository: no licence, no releases, and its history and security policy were mixed with the images'. The module runs as administrator with the Docker pipe, which is administrator access to the host (ADR 0003), so what this repository runs matters more than where it was written.

## Decision

- **The module lives in [kothar-hq/windows-runner-fleet](https://github.com/kothar-hq/windows-runner-fleet)** (public, MIT), with its history, compose files, tests, CI on GitHub-hosted runners, a security policy and releases. The module keeps the name `RunnerFleet`. Release 0.3.0 is the first, and adds `SchemaVersion` (a configuration file must declare `SchemaVersion = 1`) and `Invoke-FleetMaintenance`.
- **This repository runs a pinned GitHub release, verified by SHA-256.** `ci/runner-fleet/Install-RunnerFleet.ps1` holds the version and the SHA-256 of `RunnerFleet-<version>.zip` from the release's `SHA256SUMS`. It downloads the zip to a file with `curl.exe` (never into a pipe), deletes a download whose hash differs and throws, unpacks it under `%LOCALAPPDATA%\RunnerFleet\<version>`, and returns the module path. It reuses an install whose kept zip still has the pinned hash, and `-Force` installs again. Every wrapper script imports the module it returns. The PowerShell Gallery is for outside owners: its packages can't be replaced but aren't signed, and this repository shouldn't trust whatever the Gallery account publishes next.
- **A Git submodule was rejected.** Every worktree, agent session and CI checkout would need `--recurse-submodules`, and it pins a commit, not a release.
- **Moving the pin is a pull request.** It changes the version and the hash in the installer together. `scripts/check_versions.py` (the `version-check` skill) reports a newer release, and the `Compose files` workflow tests the pinned release on the fleet's host before the pin merges.
- **What stays here:** `ci/runner-fleet/fleet.psd1` (this repository's fleet), the wrapper scripts, the runner image `nano-server/nano-server-gh-runner/` with its job-started disk hook, the `Compose files` workflow, and the tests of those. The module's own tests, including the compose files' safety rules, belong to its repository, and the release carries no tests.
- **This supersedes in part** ADR 0015 (the compose files, the module and the scripts that start the fleet live in the module's repository, and the fleet is still one Compose project of a cache and runners), ADR 0021 (the start-time disk check is the module's; the job-started hook and the probe volume's contract stay here) and ADR 0022 (the module and its README, its schema and the compose files moved; this repository's `fleet.psd1` still reproduces the fleet exactly).

## Consequences

- A fix to the module is released there, then adopted here by moving the pin. Changes to the compose files no longer land in this repository's pull requests.
- The module's code, and so the code that runs as administrator on the host, is a checksum-verified release, not whatever a branch holds.
- The first run on a host, and a CI job on a fresh runner, downloads about a megabyte from GitHub. After that the install is reused.
- The Pester tests here (`ci/runner-fleet/Wrappers.Tests.ps1`) install the pinned release, so they need the network on a first run.
- A breaking change to the configuration schema is a new `SchemaVersion`, so moving the pin past it means changing `fleet.psd1` in the same pull request.
- The installer's reuse check trusts the unpacked files once the zip has been verified. A later change to the unpacked folder by the same user isn't detected; `-Force` installs again.
- Cut-over on the host is the owner's, between jobs: install, `Start-RunnerFleet -WhatIf` to see that nothing is recreated, then the real run. The compose files are unchanged from the in-repo copy, so `compose up` leaves the running containers as they are.

## Alternatives considered

- **Install from the PowerShell Gallery.** Convenient for outside owners, but nothing here would pin the bytes.
- **Keep the module here.** It has no licence, release process or security policy, and every change to the images' repository would be a change to code with administrator access.
- **A Git submodule or a subtree.** See above: workflow cost for every checkout, and no release boundary.
