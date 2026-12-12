---
name: ci-triage
description: Find out why a GitHub Actions run, PR or branch failed in this repo, cheaply. It prints only each failed job's failing step and error lines instead of whole logs. Use whenever a check is red, before reading any log, and when waiting for CI to finish.
---

# CI triage

Whole job logs are tens of thousands of tokens, almost all noise. Always start with the triage script:

```bash
uv run python scripts/ci_triage.py --pr 42           # every failed check on a pull request
uv run python scripts/ci_triage.py --run 42080211633 # one workflow run
uv run python scripts/ci_triage.py --branch main     # the latest failed run on a branch
```

For each failed job it prints the job, the step that failed, and the lines that look like errors, plus the last few lines, with timestamps and checkout noise removed. Exit code 1 means something failed; 0 means nothing did. A failed docker build is shown as its `Step N/M :` line and the exit code decoded (`-> exit 255 = 0xFF: ...`); the workflow also writes the same text as a `docker build failed (ltsc<ver>)` annotation. If the latest attempt of a run is in progress or passed, it triages the most recent earlier attempt that failed and says which.

Only if that isn't enough, read one job's failed-step log, and only its tail:

```bash
gh run view --job <job-id> --log-failed | tail -60
```

## Waiting for CI

Don't poll in a tight loop, and don't stream logs while waiting. Either:

- start the `ci-watcher` agent, which waits and reports only the outcome, or
- run one background command and wait for its notification:

  ```bash
  until [ "$(gh run view <run-id> --json status -q .status)" = completed ]; do sleep 120; done; uv run python scripts/ci_triage.py --run <run-id>
  ```

## Known failure patterns in this repo

| Symptom | Usual cause |
| --- | --- |
| `hcs ... timeout` or `context deadline exceeded` | Host under load, or a Hyper-V build without `--memory 4g`. Re-run the job once. |
| A job abandoned, or a gap of several hours | The host went into Modern Standby. See DEVELOPER.md and the host doctor agent. |
| `returned 401` from `registry-1.docker.io` | The Docker Hub repository has never been pushed. That's handled in `refresh_matrix.py`. |
| `error obtaining VCS status: exit status 128` | `go build` in a layer after the clone. Build with `-buildvcs=false`. |
| `0xC0000135` or `0xC0000139` | A missing DLL or entry point on nanoserver. See DEVELOPER.md. |
| `returned a non-zero code: 255`, no other message | The shell (pwsh or cmd) died silently in a `RUN`. Known cause: `Expand-Archive` on the ltsc2019 and ltsc2022 `-pwsh` bases. Extract with `tar` instead. |
| `0xC0000142` (-1073741502) | A DLL was found but failed to initialise on this Windows version. Check the dependency and the base image's version. |
| `ruff format --check` fails only in CI | The pull request merged with main brings in unformatted code. Run `uv run pre-commit run --all-files`. |
| `hcsshim::ActivateLayer` or `ImportLayer failed`, `failed to detach VHD`, `0xc0370106` | The host's disk filled up, or its layer store is wedged. Several jobs fail at once, at random steps. Don't re-run until the `host-storage-recovery` skill's checks pass. |
| `The shell cannot be started ... ModuleIntrinsics` (exit 70) in a `shell: pwsh` step | PowerShell 7.7 can't start a `pwsh` from inside another `pwsh` on Nano Server ltsc2019 and ltsc2022 ([PowerShell/PowerShell#28635](https://github.com/PowerShell/PowerShell/issues/28635)). The image needs PowerShell's LTS line (`-pwshlts`). A re-run won't help. |
| Image scans fail on a PR for packages the PR didn't change | The image scans read the tags already published on Docker Hub, not the PR's build. Check `main`'s scan before blaming the PR. |
