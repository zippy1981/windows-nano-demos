# Runner fleet

The five self-hosted GitHub Actions runners and the [artifact cache](https://github.com/kothar-hq/windows-runner-fleet-images/tree/main/images/artifact-cache), as one Docker Compose project on their own nat network ([ADR 0015](../../docs/adr/0015-runner-fleet-and-artifact-cache-run-under-docker-compose.md), [plan](../../plans/runner-fleet-compose.md)).

The logic is in the `RunnerFleet` PowerShell module, which lives in [kothar-hq/windows-runner-fleet](https://github.com/kothar-hq/windows-runner-fleet) (MIT) and which anyone can use for their own Windows runners: its README is the getting-started guide and has the configuration schema ([ADR 0023](../../docs/adr/0023-the-runner-fleet-module-lives-in-kothar-hq-windows-runner-fleet.md)). This repository runs a pinned release of it. [`Install-RunnerFleet.ps1`](Install-RunnerFleet.ps1) holds the version and the SHA-256 of the release zip, downloads it to a file, checks the hash (deleting a download that differs), unpacks it under `%LOCALAPPDATA%\RunnerFleet\<version>` and returns the module's path. It reuses a verified install, and `-Force` installs again. The module runs as administrator with the Docker pipe, so a pinned hash matters more than convenience.

This repository's settings are in [`fleet.psd1`](fleet.psd1), which reproduces the fleet exactly as the scripts ran it before the module, and declares `SchemaVersion = 1`. The scripts below are thin wrappers that install the pinned module, then load `fleet.psd1` by default, so their paths, parameters and the workflows that call them keep working. To use the functions directly:

```pwsh
Import-Module (./ci/runner-fleet/Install-RunnerFleet.ps1)
Get-FleetConfig -Path ./ci/runner-fleet/fleet.psd1
Start-RunnerFleet -ConfigPath ./ci/runner-fleet/fleet.psd1 -WhatIf
```

| Function | Wrapper script |
| --- | --- |
| `Get-FleetConfig`, `Test-FleetConfig` | none |
| `Install-Compose` | `Install-Compose.ps1` |
| `Start-RunnerFleet` | `Start-RunnerFleet.ps1` |
| `Start-RepoRunner` (alias `Start-RepoRunners`) | `Start-RepoRunners.ps1` |
| `Stop-ActionRunner` (alias `Stop-ActionRunners`) | `Stop-ActionRunners.ps1` |
| `Set-RunnerCount` | `Set-RunnerCount.ps1` |
| `Test-FleetDiskSpace` | `Test-FleetDiskSpace.ps1` |
| `Test-FleetCompose` | `test-compose.ps1` |

The module also has `Invoke-FleetMaintenance` (0.3.0 and later), which removes dangling images when no runner is busy. It has no wrapper here: run it from the module, with `-WhatIf` first, and read its README.

The module's own tests, and the Compose files' safety rules, run in its repository. Here, `Install-RunnerFleet.Tests.ps1` (good hash, bad hash deleted, reuse, a failed download) and `Wrappers.Tests.ps1` (every wrapper takes the module function's parameters, and `fleet.psd1` is valid for the pinned release) run in the PowerShell lint workflow through `scripts/Invoke-RepoPester.ps1`.

## Moving the pin

1. Read the release notes of the new version at [kothar-hq/windows-runner-fleet](https://github.com/kothar-hq/windows-runner-fleet/releases). `version-check` (`uv run python scripts/check_versions.py --only RUNNERFLEET_VERSION`) reports a newer release.
2. Download `RunnerFleet-<version>.zip` and `SHA256SUMS`, and compare the zip's SHA-256 with the line in `SHA256SUMS`.
3. Change `$Version` and `$Sha256` in `Install-RunnerFleet.ps1` together, and `fleet.psd1` when the release changes the schema (`SchemaVersion`).
4. The `Compose files` workflow tests the new release on the fleet's host before the pull request can merge.
5. After it merges, restart the fleet on the host as in [Restarting the fleet](#restarting-the-fleet).

To try a release in CI before moving the pin, set the repository variables `RUNNERFLEET_VERSION` and `RUNNERFLEET_SHA256` (the release's `SHA256SUMS` entry) under **Settings → Secrets and variables → Actions → Variables**. The `Compose files` workflow passes them to `Install-RunnerFleet.ps1` as `-Version` and `-Sha256`, so it installs that release instead of the pin, with a warning in the log. The workflow refuses one without the other, and the installer still checks the hash. Delete both variables when you're done; the pin in the script is what the host and every other run use. On the host, pass the same two parameters: `./ci/runner-fleet/Install-RunnerFleet.ps1 -Version <x.y.z> -Sha256 <hash>`.

| File | What it does |
| --- | --- |
| `fleet.psd1` | This repository's fleet: owner, names, images, network, cache, paths and the disk minimum |
| `Install-RunnerFleet.ps1` | Installs the pinned `RunnerFleet` release and checks its SHA-256 |
| `Wrappers.Tests.ps1`, `Install-RunnerFleet.Tests.ps1` | Pester tests of the wrappers, `fleet.psd1` and the installer |
| `Install-Compose.ps1` | Downloads the pinned `docker-compose.exe` and checks its SHA-256. Neither the host nor the runner image has Compose. |
| `Stop-ActionRunners.ps1` | Waits for each hand-started runner to go idle, then stops its container |
| `Start-RunnerFleet.ps1` | Checks free disk space, gets a registration token and runs `compose up --wait` |
| `Test-FleetDiskSpace.ps1` | Measures the free space on Docker's data-root drive against the fleet's minimum |
| `test-compose.ps1` | The `Compose files` workflow's test |

The compose files (`compose.yaml` for the cache and `runner1` … `runner5` on network `windows-nano-ci`, `compose.ci.yaml`, `compose.runners.yaml`, `compose.nocache.yaml`) ship inside the module, in its `compose/` folder, and are tested in its repository.

## Disk space

The host's C: drive filled up twice on 2026-12-10, and builds and runners failed with "not enough space" and HNS errors. Two checks now guard against it ([ADR 0021](../../docs/adr/0021-runners-check-free-disk-space-before-every-job.md)). Neither ever prunes or deletes anything.

- **Before every job.** The runner image's job-started hook (`images/gh-runner/job-started.ps1` in [kothar-hq/windows-runner-fleet-images](https://github.com/kothar-hq/windows-runner-fleet-images)) fails the job before its first step when the host has less than `FLEET_MIN_FREE_GB` free (default 20). The annotation says how much is free:

  ```text
  Error: Only 10.6 GB is free on the runner host's Docker data-root drive, below the minimum of 20 GB (FLEET_MIN_FREE_GB). ...
  ```

- **Before starting runners.** `Start-RunnerFleet.ps1`, `Start-RepoRunners.ps1` and `Set-RunnerCount.ps1` (when it starts runners) refuse to start below `-MinFreeGB`. `-SkipDiskCheck` starts them anyway, and the hook still checks each job.

| Setting | Default | How to change it |
| --- | --- | --- |
| Minimum free space | 20 GB | `-MinFreeGB` on the start scripts, or `FLEET_MIN_FREE_GB` in the environment. The start scripts pass it to the runners. |
| Turn the job check off | on | `FLEET_MIN_FREE_GB=0` |

**How a runner sees the host's free space.** A runner container's own `C:` is its sandbox, a 127 GB virtual disk, so it shows about 127 GB free whatever the host has. `docker info` and `docker system df` don't report free space at all. A named volume, though, is a folder under Docker's data root on the host, so its mount point shows the host drive's real free space. The compose files mount an empty volume, `disk-probe`, read-only at `C:\fleet-disk-probe`, and the hook reads that. A runner started without it, for example by `run-runner.ps1`, warns and runs the job.

To check by hand on the host:

```pwsh
./ci/runner-fleet/Test-FleetDiskSpace.ps1
```

When it is low, free space by removing your own leftovers with `scripts/Remove-DockerArtifacts.ps1 -Prefix <p>`, or ask the owner. Never `docker ... prune` on this shared host.

## Network

| Setting | Default | Variable |
| --- | --- | --- |
| Network | `windows-nano-ci`, nat | `FLEET_NETWORK` |
| Subnet | `172.31.250.0/24`, gateway `.1` | `FLEET_SUBNET`, `FLEET_GATEWAY` |
| Cache | `172.31.250.10`, alias `artifact-cache` | `CACHE_IP` |

The cache's address is fixed, so it survives restarts. On the default `nat` network, a restarted container gets a new IP. Runners get `ARTIFACT_CACHE_IP` and `ARTIFACT_CACHE_NETWORK` in their environment, which jobs inherit. `build-windows-image.yml` uses them to build every Dockerfile that declares `ARG CACHE_IP` on the cache's network, so its downloads go through the cache ([how](https://github.com/kothar-hq/windows-runner-fleet-images/tree/main/images/artifact-cache)).

The CI test uses `172.31.251.0/24` and a `ci-compose-<run id>` project, so it never touches the fleet. Make sure neither subnet overlaps a VPN or Hyper-V switch on the host.

## Runners

- The image is `docker.io/zippy1981/windows-nano-gh-runner:2022`, the one [kothar-hq/windows-runner-fleet-images](https://github.com/kothar-hq/windows-runner-fleet-images) publishes from `main` (`Runner.Image` in `fleet.psd1`, `-RunnerImage` to change for one run). Pull it before starting or updating the fleet: `Start-RunnerFleet.ps1` doesn't pull, and refuses to start without the image. Process isolation and the docker pipe are as before.
- Registration names stay `<COMPUTERNAME>-nano` and `-nano2` … `-nano5`. The runners register with `--replace`, so GitHub keeps the same five.
- Compose names the containers `windows-nano-ci-runner1-1` and so on, so they never clash with the old `DEARING-HP-Z-nano*` containers.
- Each runner starts only after the cache is healthy. A runner that is recreated, for example after an image change, registers again with the token `Start-RunnerFleet.ps1` supplies. Run that script, not raw `compose up`.

## Runners for other repositories

A runner on a personal account serves exactly one repository, so the fleet's five runners only take `windows-nano-demos` jobs. To give another repository its own runners on the same host, network and cache, start them from `compose.runners.yaml` with `Start-RepoRunners.ps1`:

```powershell
./ci/runner-fleet/Start-RepoRunners.ps1 -Repo zippy1981/windows-nano-baseimages   # 2 runners: <COMPUTERNAME>-base1, -base2
```

- Each repository gets its own compose project, named after the repository (`windows-nano-baseimages`), so `compose down` on one never touches another or the fleet.
- The runners join the fleet's `windows-nano-ci` network and get the same `ARTIFACT_CACHE_IP` and `ARTIFACT_CACHE_NETWORK`. The fleet must be running first; the script checks for the network.
- They don't wait for the cache's health, because the cache belongs to another project. `restart: unless-stopped` brings them back after a reboot either way.
- `-Count` (1–5, default 2), `-NamePrefix`, `-RunnerImage` and `-WhatIf` work as in `Start-RunnerFleet.ps1`.
- To remove them for good: `& (./ci/runner-fleet/Install-Compose.ps1) -p windows-nano-baseimages down`. Then remove the runners under the repository's **Settings → Actions → Runners**. To stop them for a while, see the next section.

## kothar-hq's organization runners

[`kothar-hq.psd1`](kothar-hq.psd1) runs two more runners on this host, `<COMPUTERNAME>-kothar1` and `-kothar2`, registered to the **kothar-hq organization**, not a repository. Every kothar-hq repository can use them, [kothar-hq/windows-runner-fleet-images](https://github.com/kothar-hq/windows-runner-fleet-images) first. They carry the label `kothar-windows`, which only workflows meant for this host name.

- **Separate from the fleet:** its own compose project (`windows-nano-kothar`) and network (`172.31.252.0/24`), and no artifact cache. It shares the fleet's `Prefix`, so `Stop-ActionRunners.ps1 -IncludeFleet` drains it with everything else.
- **Default runner group:** GitHub Free organizations have no other runner groups. The organization's **Default** group must allow public repositories.
- **Before starting it, the organization must require approval for workflow runs from all outside collaborators** (Settings, Actions, General, *Approval for running fork pull request workflows from contributors*). Otherwise a fork pull request to any public kothar-hq repository could change a workflow to run on this host. windows-runner-fleet-images' SEC-0001 records the model.
- **`gh` must be logged in as a kothar-hq administrator,** so the module can fetch an organization registration token.

```pwsh
docker pull docker.io/zippy1981/windows-nano-gh-runner:2022
./ci/runner-fleet/Start-RunnerFleet.ps1 -ConfigPath ./ci/runner-fleet/kothar-hq.psd1 -WhatIf   # two runners, windows-nano-kothar
./ci/runner-fleet/Start-RunnerFleet.ps1 -ConfigPath ./ci/runner-fleet/kothar-hq.psd1
gh api orgs/kothar-hq/actions/runners --jq '.runners[] | "\(.name) \(.status)"'
```

Restart it with the fleet, as in [Restarting the fleet](#restarting-the-fleet), passing the same `-ConfigPath` to `Start-RunnerFleet.ps1`. Stop only these two with `Set-RunnerCount.ps1 -Project windows-nano-kothar -Count 0`.

## Fewer runners for a while

`Set-RunnerCount.ps1` keeps `runner1` to `runner<Count>` running in every runner project (the fleet and each repository's runners) and stops the rest. It never touches the artifact cache.

```powershell
./ci/runner-fleet/Set-RunnerCount.ps1 -Count 1 -WhatIf   # see what it would do
./ci/runner-fleet/Set-RunnerCount.ps1 -Count 1           # one runner per repository
./ci/runner-fleet/Set-RunnerCount.ps1 -Count 5           # back to full size
```

- **Stopping waits for jobs.** Runners above `-Count` are stopped through `Stop-ActionRunners.ps1 -Container`, which waits until GitHub reports each runner idle in the repository it serves. `-DrainMinutes` (default 60) and `-Force` work the same way as there.
- **Starting needs no token.** Stopped runners are still registered with GitHub. They show as offline while stopped, and `docker start` brings them back.
- **Stopped stays stopped,** through Docker and host restarts (`restart: unless-stopped`). The exception is running `Start-RunnerFleet.ps1` or `Start-RepoRunners.ps1`, which starts every runner it manages.
- **`-Project windows-nano-ci`** scales only the fleet, and **`-Project windows-nano-baseimages`** only that repository's runners.
- **It can't create runners.** A runner the project never created needs a registration token. The script says which start script to run with which `-Count`.

## Cutover

Run these on the host, in an elevated PowerShell 7 that has `gh` logged in. Never run them from a workflow: a job would stop its own runner.

### Restarting the fleet

Moving the pin, changing `fleet.psd1` (a new `Runner.Image`, for example), and moving from the in-repo copy of the module to the pinned release (ADR 0023) all end with `Start-RunnerFleet.ps1`. **It recreates every runner, every time.** The registration token is part of each runner's configuration, and every start mints a new one ([kothar-hq/windows-runner-fleet#15](https://github.com/kothar-hq/windows-runner-fleet/issues/15)). It also doesn't wait for running jobs, so drain the fleet first:

```pwsh
docker pull docker.io/zippy1981/windows-nano-gh-runner:2022   # Start-RunnerFleet never pulls
./ci/runner-fleet/Install-RunnerFleet.ps1 -Verbose
./ci/runner-fleet/Stop-ActionRunners.ps1 -IncludeFleet -WhatIf   # lists the five fleet runners
./ci/runner-fleet/Stop-ActionRunners.ps1 -IncludeFleet           # waits for their jobs, then stops them
./ci/runner-fleet/Start-RunnerFleet.ps1 -WhatIf                  # the same five runners, project and network
./ci/runner-fleet/Start-RunnerFleet.ps1
```

Without `-IncludeFleet`, `Stop-ActionRunners.ps1` only drains hand-started runners, and reports "No runner containers are running" for a fleet that is running. On 2026-12-11 that let the cut-over to v0.3.0 stop a running job.

After a restart, the old runners' sessions block the new ones for a minute or two (`A session for this runner already exists ... Retrying until reconnected`). Wait until all five show online in GitHub (`gh api repos/zippy1981/windows-nano-demos/actions/runners`). If a job was cut off anyway, its run stays "in progress" until `gh api -X POST repos/<repo>/actions/runs/<id>/force-cancel` ends it; then re-run it.

The steps below are for the original cut-over from hand-started runners.

1. **Have the images.** Both are published from kothar-hq/windows-runner-fleet-images, so pull them: `docker pull docker.io/zippy1981/windows-nano-gh-runner:2022` and `docker pull docker.io/zippy1981/windows-nano-artifact-cache:2025`.
2. **Check what will stop:**

   ```pwsh
   ./ci/runner-fleet/Stop-ActionRunners.ps1 -WhatIf
   ```

3. **Drain and stop the old runners.** Each container is stopped once GitHub reports its runner idle. The default wait is 60 minutes, `-DrainMinutes` changes it, and `-Force` stops busy ones. The containers are kept for rollback.

   ```pwsh
   ./ci/runner-fleet/Stop-ActionRunners.ps1
   ```

4. **Start the fleet:**

   ```pwsh
   ./ci/runner-fleet/Start-RunnerFleet.ps1
   ```

5. **Check it:**
   - all five runners show online in Settings → Actions → Runners;
   - `docker ps` shows `windows-nano-ci-*` and the cache `(healthy)`;
   - re-run any workflow, and it passes.

### Rollback

Stop the fleet, and register the old containers again (`run-runner.ps1` is in [kothar-hq/windows-runner-fleet-images](https://github.com/kothar-hq/windows-runner-fleet-images), `images/gh-runner/`):

```pwsh
& (./ci/runner-fleet/Install-Compose.ps1) -p windows-nano-ci down
1..5 | ForEach-Object { $n = if ($_ -eq 1) { "$env:COMPUTERNAME-nano" } else { "$env:COMPUTERNAME-nano$_" }; ./images/gh-runner/run-runner.ps1 -Name $n -Image windows-nano-gh-runner:2022 }
```

A plain `docker start` of the old containers isn't enough. The fleet's `--replace` registration invalidated their credentials.

## Testing

The `Compose files` workflow (`.github/workflows/compose.yml`) runs `test-compose.ps1` on every change here or to the cache image. It does this:

1. Validates `compose.yaml` alone, with `compose.nocache.yaml` and with `compose.ci.yaml`, and `compose.runners.yaml`.
2. Builds the cache image.
3. Downloads an artifact through the cache twice (MISS, then HIT), restarts the cache, and checks that its address didn't change and the artifact is still a HIT.
4. Runs `runner1`'s connectivity check (docker pipe, cache by address and by name, GitHub, the disk probe).
5. Removes everything.

Before it starts, it removes any earlier `ci-compose-*` project whose network still holds the test subnet, which a cancelled run leaves behind. The workflow names each project after the run and its attempt, and its last step runs `test-compose.ps1 -CleanupOnly` with `if: always()`, so a cancelled job cleans up too. Cleanup never touches a name without the `ci-compose-` prefix, and never prunes.

The workflow installs the pinned module first, so a bad hash fails the job before anything starts. The release carries no tests: the module's own CI (Pester, the compose files' safety rules, `compose config` and the same end-to-end test) runs in its repository, and this workflow is the real-host test of each pin.

`tests/test_compose.py` checks what stays in this repository without docker: that `fleet.psd1` declares its schema and reproduces the fleet as it was, that the installer pins a version and a 64-digit SHA-256 and downloads to a file, that the wrappers install the pinned module, and the `Compose files` workflow's ordering, one-at-a-time run and cancellation cleanup.
