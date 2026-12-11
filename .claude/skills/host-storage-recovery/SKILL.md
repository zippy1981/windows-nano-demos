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

For diagnostics whose output you need back, write them as a script in the scratchpad that writes a report file, have the user run it the same way, and then read the file.

## 4. Restart the docker service, only between jobs

1. Check that no runner is busy (the `gh api .../runners` loop above). Cancel your own runs on the self-hosted runners first, with `gh run cancel <id>`.
2. Have the user run the elevated `Restart-Service docker -Force` above.
3. The daemon takes a minute or more to answer `docker info`, because it checks thousands of layers. While it starts, `docker images` returns nothing, so don't read that as "the images are gone".
4. Every runner and the cache use `restart: unless-stopped`, so they come back by themselves. A runner can log `A session for this runner already exists` once and then reconnect. Wait for all seven to show online in GitHub before re-running jobs.

Restarting `dockerd` doesn't reset the Windows container service (HCS), so a container whose layer is locked can still fail to start afterwards.

## 5. A container that still won't start

- **Leftover compute systems:** have the user run `hcsdiag list` elevated, and compare the 64-character IDs with `docker ps -a --no-trunc`. An ID Docker shows as stopped, or doesn't know, is an orphan: `hcsdiag kill <id>`. Leave GUID-named entries alone, such as Hyper-V container templates and WSL's VM.
- **The artifact cache:** its data is in bind mounts (`C:\ProgramData\windows-nano-demos\artifact-cache\cache` and `caddy-data`), so its container layer is disposable. Recreate that one service alone, with the fleet module's config and helpers from `origin/main`, checked out in a temporary worktree, never with raw `compose up` for the whole project, which would also recreate the runners:

  ```pwsh
  Import-Module <worktree>/ci/runner-fleet/RunnerFleet -Force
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

These are reports for the user, who decides what to delete:

- `docker system df`, and the largest tagged images (`docker images --format '{{.Size}} {{.Repository}}:{{.Tag}}'`).
- Stopped containers from old experiments (`docker ps -a --filter status=exited`). Remove only your own, with the `safe-docker-cleanup` skill.
- **Volume Shadow Copy:** shadow storage on C: can grow by gigabytes while Docker rewrites layers. `vssadmin list shadowstorage` (elevated) shows its size, and the Application log (source `VSS`) shows what triggered snapshots. Capping it (`vssadmin resize shadowstorage`) deletes restore points, so that's the user's call.

## Related

- `container-host-check` skill: the general host health check.
- `ci-triage` skill: points here for these errors.
- `windows-host-doctor` agent.
