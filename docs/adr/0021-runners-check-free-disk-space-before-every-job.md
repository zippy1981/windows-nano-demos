# 0021. Runners check free disk space before every job

- Status: Accepted
- Amended by: [0023](0023-the-runner-fleet-module-lives-in-kothar-hq-windows-runner-fleet.md), as to the start-time disk check
- Superseded in part by [0023](0023-the-runner-fleet-module-lives-in-kothar-hq-windows-runner-fleet.md): the start-time disk check moved into the module in kothar-hq/windows-runner-fleet.
- Date: 2026-12-10
- Related: [0003](0003-self-hosted-nanoserver-runners-using-host-docker-daemon-via-named-pipe.md), [0015](0015-runner-fleet-and-artifact-cache-run-under-docker-compose.md), [fleet README](../../ci/runner-fleet/README.md)

## Context

On 2026-12-10 the runner host's C: drive filled up twice, down to 0.02 GB free. Docker keeps its data root (`C:\ProgramData\docker`) there: images, build cache, containers and volumes. Builds and runners failed with "not enough space" and HNS errors, and a full disk can also break the daemon itself.

The runners are nanoserver containers that drive the host's daemon over its named pipe (ADR 0003). What a runner can measure from inside its container, tested on the host that day while it had 10.6 GB free:

| Source | What it reported |
| --- | --- |
| The container's own `C:` (`[IO.DriveInfo]`, `dir`) | 126.8 GB free of 126.9 GB: the container's sandbox virtual disk, under both process and Hyper-V isolation. It says nothing about the host. |
| `docker info` | `DockerRootDir`, but no free space |
| `docker system df` | What images, containers, volumes and build cache use, but not what is free |
| A named volume mounted in the container | 10.8 GB free: the host drive's free space, under both isolations, read-only too |

A named volume is a folder under `DockerRootDir\volumes`, so `GetDiskFreeSpaceEx` on its mount point reports the free space of the drive Docker writes to.

## Decision

- **The runners mount a named volume, `disk-probe`, read-only at `C:\fleet-disk-probe`.** It holds nothing. It is only a window on the host drive's free space. `compose.yaml` and `compose.runners.yaml` both mount it. It isn't a bind mount, so the runners still see no host folder.
- **The runner image runs a job-started hook before every job.** `job-started.ps1` is set as `ACTIONS_RUNNER_HOOK_JOB_STARTED` in the image. It reads the free space through the probe and, below `FLEET_MIN_FREE_GB` (default 20 GB), fails the job before its first step with an `::error` annotation that says how much is free.
  - `FLEET_MIN_FREE_GB=0` turns it off.
  - A value that isn't a number fails the job, so a typo can't silently turn the check off.
  - A runner without the probe, for example one started by hand with `run-runner.ps1`, gets a warning and runs the job.
- **The fleet scripts refuse to start runners on a low disk.** `Start-RunnerFleet.ps1`, `Start-RepoRunners.ps1` and `Set-RunnerCount.ps1` (when it starts runners) call `Test-FleetDiskSpace.ps1`, which measures the drive of `docker info`'s `DockerRootDir` on the host. `-SkipDiskCheck` overrides it. `-MinFreeGB` sets the minimum, and the start scripts pass it on to the runners as `FLEET_MIN_FREE_GB`.
- **The checks only read.** They never prune or delete anything. Freeing space on the shared host stays a human decision, or a job for the image clean-up the Patch Tuesday plan describes.

## Consequences

- When the host is low on space, every job on the fleet fails fast with the same clear message, instead of failing halfway through a build with an HNS error. Queued jobs fail too, one after another, until space is freed. Re-running them is the recovery.
- The minimum is one number for the whole host. A small job that would fit is still stopped. Lower `FLEET_MIN_FREE_GB` and restart the fleet to change it.
- The hook needs the rebuilt runner image and recreated runner containers. Until `Start-RunnerFleet.ps1` recreates them, the old runners have neither the hook nor the probe.
- The check adds about a second to the start of each job: PowerShell compiles the `GetDiskFreeSpaceEx` call.
- A compose healthcheck isn't used. Docker doesn't take an unhealthy container out of service, so it would only add noise, and the hook already stops the jobs.

## Amendment, 2026-12-11: a warning level before the minimum

On 2026-12-11 the host's disk went to 0 bytes. The first sign anyone saw was failing jobs, because the hook only spoke at the minimum. The hook now also has a warning level, `FLEET_WARN_FREE_GB` (default 40, `-WarnFreeGB`), parsed and validated like `FLEET_MIN_FREE_GB`.

- Free space below the warning level but at least the minimum: the hook emits `::warning title=Low disk space` and the job runs (exit 0).
- Below the minimum: the `::error` and exit 1 are unchanged, and the warning isn't emitted as well.
- `FLEET_WARN_FREE_GB=0` turns the warning off. A level at or below the minimum leaves no warning band, only the error. A value that isn't a number fails the job with `::error title=Bad FLEET_WARN_FREE_GB`.
- `FLEET_MIN_FREE_GB=0` still turns the whole check off.
- The fleet scripts and compose files don't pass `FLEET_WARN_FREE_GB` on yet, so fleet runners use the default until they do.

The warning only helps if someone reads job annotations. It is a nudge, not an alert.

## Alternatives considered

- **Measure the container's own `C:`.** It is the sandbox, not the host, as the table shows.
- **Run a probe container from the hook with the volume mounted.** It works without changing the runners, but adds a container start to every job.
- **Bind-mount a host folder into the runners.** It would work, but the runners deliberately have no host folders (CLAUDE.md, `tests/test_compose.py`).
- **Prune automatically when space is low.** The daemon is shared with other sessions and runners, and a prune can remove what they need. CLAUDE.md forbids it.
