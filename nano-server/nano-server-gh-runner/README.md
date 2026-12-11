# GitHub Actions runner on Windows nano server

A self-hosted [GitHub Actions runner](https://github.com/actions/runner) in a nano server container, built on [`zippy1981/nanoserver-base`](https://github.com/zippy1981/windows-nano-baseimages/tree/main/images/nanoserver-base)'s `-pwsh` tag (ADR 0017). It has PowerShell 7 from the base (the smoke test requires 7.4 or later), with a `powershell.exe` copy for the runner, plus MinGit and the docker CLI. There is no docker daemon in the image. Jobs build and run containers on the host's daemon through its named pipe.

This repo's workflows run on it with `runs-on: [self-hosted, windows, docker]`.

## Building

```cmd
build.cmd
```

## Running

The host's docker pipe can only be mounted into a process-isolated container, so the image's Windows version has to be compatible with the host. `ltsc2025`, the default, and `ltsc2022` both work on Windows 11 build 26100 and later. `ltsc2022` also works on Windows Server 2022. `ltsc2019` doesn't support process isolation on newer hosts.

`run-runner.ps1` gets a registration token with the `gh` CLI and starts the container:

```pwsh
./run-runner.ps1 -Repo zippy1981/windows-nano-demos
```

The equivalent `docker run` is:

```pwsh
docker run -d --name runner --restart unless-stopped --isolation=process `
    -v '\\.\pipe\docker_engine:\\.\pipe\docker_engine' `
    -e RUNNER_URL=https://github.com/zippy1981/windows-nano-demos `
    -e RUNNER_TOKEN=<registration token> `
    windows-nano-gh-runner:2025
```

Optional environment variables:

| Variable | Default | What it does |
| --- | --- | --- |
| `RUNNER_NAME` | the container's host name | Registration name |
| `RUNNER_LABELS` | `nanoserver,docker` | Extra labels. GitHub adds `self-hosted`, `Windows` and `X64` itself. |
| `RUNNER_COUNT` | `1` | Runners in this container, 1 to 16. See [Several runners in one container](#several-runners-in-one-container). |
| `RUNNER_GROUP` | none | Organization runner group to join. Empty or unset means the default group. |
| `RUNNER_WORKDIR` | `_work` | Work folder, relative to each runner's folder |
| `RUNNER_EPHEMERAL` | off | `1`: each runner takes one job, then unregisters. The container exits when all are done, so whatever starts it has to supply a fresh token each time. Don't combine it with `--restart`. |
| `RUNNER_DISABLE_UPDATE` | off | `1`: the runner doesn't update itself. GitHub stops sending jobs to a runner about 30 days after a newer one is released, so rebuild the image before then. |
| `RUNNER_NO_DEFAULT_LABELS` | off | `1`: don't add `self-hosted`, `Windows` and `X64` |
| `FLEET_MIN_FREE_GB` | `20` | The least free space, in GB, on the host's Docker data-root drive a job may start with. `0` turns the check off. See [Disk-space check](#disk-space-check). |
| `FLEET_WARN_FREE_GB` | `40` | Below this much free space, in GB, a job still runs but gets a `Low disk space` warning annotation. `0` turns the warning off. A value at or below `FLEET_MIN_FREE_GB` leaves no warning band. See [Disk-space check](#disk-space-check). |

The runner registers on first start. The registration stays in the container, so `docker restart` reuses it without a new token. `docker rm` loses it. Run `run-runner.ps1` again to register a fresh one (`--replace` reuses the same name).

`start.ps1 -Mode Plan` prints the runners and `config.cmd` options the environment asks for, as JSON, without a token and without changing anything.

## Disk-space check

The image sets `ACTIONS_RUNNER_HOOK_JOB_STARTED` to `job-started.ps1`, so the runner runs it before every job ([ADR 0021](../../docs/adr/0021-runners-check-free-disk-space-before-every-job.md)). It fails the job with an `::error` annotation when the host's Docker data-root drive has less than `FLEET_MIN_FREE_GB` free. It never deletes anything.

Before that point it warns. With less than `FLEET_WARN_FREE_GB` free (default 40) but at least `FLEET_MIN_FREE_GB`, the job runs and gets a `::warning title=Low disk space` annotation that says how much is free and where jobs start failing, so the disk gets attention before jobs fail:

| Free space | Output | Exit |
| --- | --- | --- |
| At least `FLEET_WARN_FREE_GB` | `Disk check: ...` line | 0 |
| Below `FLEET_WARN_FREE_GB`, at least `FLEET_MIN_FREE_GB` | `::warning title=Low disk space::...` | 0 |
| Below `FLEET_MIN_FREE_GB` | `::error title=Not enough disk space::...` only | 1 |

`FLEET_WARN_FREE_GB=0` turns the warning off, and a warning level at or below the minimum leaves only the error. A value that isn't a number fails the job with `::error title=Bad FLEET_WARN_FREE_GB`, like a bad `FLEET_MIN_FREE_GB`. The fleet's compose files don't pass `FLEET_WARN_FREE_GB` on yet, so a fleet runner uses the default 40 unless its environment sets it.

The container's own `C:` is a 127 GB sandbox and says nothing about the host, so the hook reads the free space of a named volume mounted at `C:\fleet-disk-probe` (`FLEET_DISK_PROBE` changes the path). Named volumes live under Docker's data root on the host. The [runner fleet](../../ci/runner-fleet/README.md)'s compose files mount one. With plain `docker run`, add `-v fleet-disk-probe:C:\fleet-disk-probe:ro`. Without it the hook only warns.

## Several runners in one container

A GitHub Actions runner takes one job at a time. A container takes several jobs at once by running several runners, with `RUNNER_COUNT`, or `run-runner.ps1 -Count`:

```pwsh
./run-runner.ps1 -Name "$env:COMPUTERNAME-multi" -Count 3
```

- The first runner registers as `RUNNER_NAME`, and the others as `RUNNER_NAME-2`, `RUNNER_NAME-3` and so on. One registration token registers all of them.
- Each runner has its own folder (`C:\actions-runner-1`, `C:\actions-runner-2` …) with its own registration, `_work` and `_diag`. Its `bin` and `externals` are junctions to `C:\actions-runner`, which is 246 MB and then runs nothing itself, so a runner costs no disk space.
- Each runner updates itself on its own. The runner's updater downloads the new version into the runner's folder and points the junction at it, so the shared folder never changes under a running job.
- A runner that exits is started again after a few seconds. The other runners keep their jobs.
- All the runners write to the one container log.

What to weigh up:

- **It saves little memory.** An idle runner container uses about 45 MB. The gain is fewer containers to start, name and watch.
- **The jobs share a container.** They share `C:\`, the user profile and the temp folder, so a job can see and break another job's files. Separate containers keep those apart. Either way, every job shares the host's docker daemon.
- **Stopping the container stops every runner in it,** including any job one of them is running. The runner fleet doesn't start several runners per container yet; draining all of a container's runners comes with that setting (`Runner.PerContainer`, planned in [#91](https://github.com/zippy1981/windows-nano-demos/issues/91)). Until then, use `RUNNER_COUNT` only with `run-runner.ps1` or your own `docker run`, and wait for the runners to go idle before you stop the container.
- **Lowering `RUNNER_COUNT` leaves registrations behind.** Remove the extra runners under the repository's **Settings → Actions → Runners**.

## Security

Access to the docker pipe is equivalent to administrator access on the host. Any workflow that runs on this runner can take over the machine. The workflows in this repo skip pull requests from forks. Keep "Require approval for all outside collaborators" turned on in the repository's Actions settings.

## Limitations

- `actions/setup-*` actions work, because PowerShell is present for their archive extraction.
- Job containers (`container:` in a workflow) and service containers aren't supported on Windows runners. Call `docker` from steps instead.
- The job workspace is inside the runner container, so `docker run -v <workspace>:...` paths don't exist on the host. Bake files into images, or use `docker cp`.
