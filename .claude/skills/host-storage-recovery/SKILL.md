---
name: host-storage-recovery
description: Recover the shared Windows container host after its disk filled up or Docker's layer store got wedged - hcsshim ActivateLayer or ImportLayer errors, "failed to detach VHD", a docker prune that says it is already running, or a container that won't start because its layer is in use. Covers what to check read-only, how to get elevated commands run, restarting the docker service safely, recreating only the artifact cache, and what space is reclaimable. Use when CI fails with those errors, when the C drive is nearly full, or before restarting Docker on this host.
---

# Host storage recovery

The Docker daemon is shared by the five windows-nano-demos runners, the two windows-nano-baseimages runners and the artifact cache (CLAUDE.md, "Shared host safety"). When C: fills up, Windows' container storage (`windowsfilter`, under `C:\ProgramData\docker`) can be left with layers that are half-written, still attached, or locked. Builds then fail in ways that look random. Recover in this order, and stop as soon as builds pass again.

## 1. Recognise it

| Symptom | Meaning |
| --- | --- |
| `hcsshim::ActivateLayer failed ... Incorrect function (0x1)` or `... being used by another process (0x20)` | A layer is locked or half-written |
| `hcsshim::ImportLayer failed ... cannot find the path specified (0x3)` | A cached build layer was deleted underneath the build, often by a prune running during builds |
| `failed to detach VHD ... The device is not ready` and `rename ...-removing: Access is denied` | A container's disk is still attached after a failed stop |
| `hcs::System::Start ... exited unexpectedly (0xc0370106)` | The container died at start, usually from no disk space |
| `docker image prune` says a prune is already running | A prune started earlier is still running in the daemon. Ctrl+C only stops the client. |

## 2. Look, read-only

```pwsh
(Get-PSDrive C).Free / 1GB                                              # free space on Docker's drive
docker info --format '{{.DockerRootDir}} {{.ContainersRunning}}/{{.Containers}} images={{.Images}}'
(docker images -q -f dangling=true | Measure-Object).Count               # what a prune would remove
docker ps -a --no-trunc --format '{{.ID}} {{.Names}} [{{.Status}}]'      # full IDs, to compare with hcsdiag
foreach ($r in 'zippy1981/windows-nano-demos', 'zippy1981/windows-nano-baseimages') {
    gh api "repos/$r/actions/runners" --jq '.runners[] | "\(.name) \(.status) busy=\(.busy)"' }
```

A stuck prune shows as a dangling count that doesn't fall while builds keep adding to it. Don't start another prune, and never prune yourself: this repo doesn't allow it on the shared daemon.

## 3. Get elevated commands run

The session is not elevated. `Restart-Service docker`, `hcsdiag`, `vssadmin`, `Get-ComputerRestorePoint`, and `handle.exe` on other users' handles all need administrator rights. Unelevated `handle.exe` prints "No matching handles found" even for files that are open, so that output proves nothing. The user's `!` prefix runs bash, so wrap the command in `pwsh` and `Start-Process -Verb RunAs`, which shows a UAC prompt on the desktop:

```bash
! pwsh -NoProfile -Command "Start-Process pwsh -Verb RunAs -Wait -ArgumentList '-NoProfile','-Command','Restart-Service docker -Force'"
```

For diagnostics whose output you need back, use a script that writes a report file, have the user run it the same way, and then read the file. For storage, `scripts/Get-DockerStorageReport.ps1` is that script (section 6).

The UAC prompt can open behind other windows, and it fails as "The operation was canceled by the user" if it's declined or not answered. If that keeps happening, have the user open an administrator terminal themselves and run the script there.

## 4. Restart the docker service, only between jobs

1. Check that no runner is busy (the `gh api .../runners` loop above). Cancel your own runs on the self-hosted runners first, with `gh run cancel <id>`.
2. Have the user run the elevated `Restart-Service docker -Force` above.
3. The daemon takes a minute or more to answer `docker info`, because it checks thousands of layers. While it starts, `docker images` returns nothing, so don't read that as "the images are gone".
4. Every runner and the cache use `restart: unless-stopped`, so they come back by themselves. A runner can log `A session for this runner already exists` once and then reconnect. Wait for all seven to show online in GitHub before re-running jobs.

Restarting `dockerd` doesn't reset the Windows container service (HCS), so a container whose layer is locked can still fail to start afterwards.

**Check for a second `dockerd`.** On 2026-12-11, 20 minutes after a restart, an old daemon was still running beside the new one. It held 15 layer folders open, which made the artifact cache fail with "ActivateLayer ... being used by another process". The service's daemon is `C:\docker\dockerd.exe`, whose parent is `services.exe`. List the running copies with:

```pwsh
Get-CimInstance Win32_Process -Filter "name='dockerd.exe'" | Select-Object ProcessId, ParentProcessId, CreationDate
```

An extra one normally exits by itself. The report in section 6 shows which process holds which layer folders. Ask the user before killing anything.

## 5. A container that still won't start

- **Leftover compute systems:** have the user run `hcsdiag list` elevated, and compare the 64-character IDs with `docker ps -a --no-trunc`. An ID Docker shows as stopped, or doesn't know, is an orphan: `hcsdiag kill <id>`. Leave GUID-named entries alone, such as Hyper-V container templates and WSL's VM.
- **The artifact cache:** its data is in bind mounts (`C:\ProgramData\windows-nano-demos\artifact-cache\cache` and `caddy-data`), so its container layer is disposable. Recreate that one service alone, with the pinned RunnerFleet release (ADR 0023) and this repository's `fleet.psd1` from `origin/main`, checked out in a temporary worktree, never with raw `compose up` for the whole project, which would also recreate the runners:

  ```pwsh
  Import-Module (& '<worktree>/ci/runner-fleet/Install-RunnerFleet.ps1') -Force
  & (Get-Module RunnerFleet) {
      $config = Get-FleetConfig -Path '<worktree>/ci/runner-fleet/fleet.psd1'
      $compose = Install-Compose -Destination $config.ComposeDirectory
      $environment = Get-FleetComposeEnvironment $config
      $environment.RUNNER_TOKEN = 'unused'     # the runner services need it to parse; --no-deps never starts them
      $saved = Push-FleetEnvironment -Environment $environment
      try { & $compose @(Get-ComposeArgument $config) up -d --no-deps --force-recreate --wait artifact-cache }
      finally { Pop-FleetEnvironment -Saved $saved }
  }
  ```

  Check first with `config artifact-cache` in place of `up ...`: the image, IP (`172.31.250.10`) and bind mounts must match the old container. If the image tag the config names is gone, tag the image the old container ran by its ID (`docker inspect <container> --format '{{.Image}}'`).
- **Still locked after all that:** a reboot clears every lock at once. Do it between jobs, and the user decides when.

## 6. Then find the space

Have the user run `scripts/Get-DockerStorageReport.ps1` elevated (section 3). It only reads, and it writes `docker-storage-report.txt` and `orphaned-layers.csv`. It reports:

- free space;
- every running `dockerd`;
- which processes hold layer folders open;
- the size of each folder under the Docker root (an over-count, see below);
- **orphaned layers**: the real test of whether Docker has lost track of anything;
- Volume Shadow Copy storage;
- Defender exclusions.

What it found on this host on 2026-12-11, so you know what to look for:

- **Don't read the gap between folder size and `docker system df` as lost space.** Summing file sizes under `windowsfilter` gave 442 GB against `docker system df`'s 141.6 GB, which looked like about 300 GB of orphaned layers. It wasn't. Windows container layers share files through hard links, so a file-size sum counts the same data many times. The orphan check then found only 7 orphaned folders, 0.2 GB. The real space was in tracked images: removing the dangling images and old experiments with `docker rmi` took free space from 14.6 GB to 115 GB, and the layer folders from 3,874 to 931. Judge reclaimable space by free space and `docker system df`, and judge orphans by the orphan check, never by folder sums.
- **Orphaned folders, when there are some,** are left by builds and removals that failed or were cut short. No prune touches them, because Docker doesn't know they exist. Removing them needs Docker stopped, all runners offline and administrator rights, so the user decides, and only when they're big enough to matter. Never remove a folder the report marks `Recent`.
- **Volume Shadow Copy was not involved.** `vssadmin list shadowstorage` reported no items. The Application log showed some program's snapshot attempts failing with "access denied" every few minutes. That's noise, not disk use. Check before blaming shadow copies.
- **Defender excluded nothing under the Docker root.** Scanning every layer write slows builds and can lock layer files for a moment. Excluding `C:\ProgramData\docker` and the process `C:\docker\dockerd.exe` (the path from `sc qc docker`; it isn't under Program Files) is the user's decision.

Then, for what Docker itself tracks, again as reports for the user, who decides what to delete:

- `docker system df`, and the largest tagged images (`docker images --format '{{.Size}} {{.Repository}}:{{.Tag}}'`). Their sizes overlap, because images share base layers, so deleting several frees less than their sizes add up to.
- Leftover CI images (`*:ci-*`) from cancelled runs, and stopped containers from old experiments (`docker ps -a --filter status=exited`). Remove only your own with the `safe-docker-cleanup` skill. Remove anything else only when the user lists it. Use `docker rmi` per image, never a prune, and wait until no runner is busy: deleting images during a build breaks the build's cached layers.

## Related

- `container-host-check` skill: the general host health check.
- `ci-triage` skill: points here for these errors.
- `windows-host-doctor` agent.
