# Retrospective: moving the runner fleet into a module and out to kothar-hq

How the fleet's PowerShell went from loose scripts in `ci/runner-fleet/` to the `RunnerFleet` module, released from [kothar-hq/windows-runner-fleet](https://github.com/kothar-hq/windows-runner-fleet) and run here as a pinned, checksum-verified release. The plan is [runner-fleet-module-to-kothar-hq.md](../../plans/runner-fleet-module-to-kothar-hq.md), and the decision is [ADR 0023](../adr/0023-the-runner-fleet-module-lives-in-kothar-hq-windows-runner-fleet.md).

Times are UTC; the owner is in New York (UTC-5). Elapsed time:

- From the request to the module stack being ready: about 2 hours.
- From the request to release 0.3.0: about 34 hours.
- From the request to the host running the release: about 36 hours.

About 5.7 hours of that went on a detour that started with a host test and ran through the base images' new security scans. Another 21 hours were an agent stopped by a usage limit, and the owner's decisions not yet made.

## Timeline

### Before: the fleet and the security audit

| When | What |
| --- | --- |
| 2026-11-06 | The fleet moved under Docker Compose (#64, ADR 0015); runners for other repositories (#70). |
| 2026-11-11 | #94 opened: several runners in a container, and more settings. It stayed open for a month. |
| 2026-12-08 13:07–13:42 | A security audit of windows-nano-baseimages opened its scanning PRs (#29–#33): source scanning, binary scanning, and Syft and Grype scans of the published images. |
| 2026-12-10 11:37 | The scanning stack merged (baseimages #31, #32, #33). **This is the security check.** From here, a base-image PR that touches the scanned files fails on any new advisory in what it ships. |

### Day 1 (2026-12-10): the module stack, then a stop

| When | What |
| --- | --- |
| 11:49 | The owner asked for a stack: a disk-size check for the fleet, then a `.psm1` module, then a generic module other owners can use, then a plan to move it to kothar-hq. |
| 12:51 | Stack #115 opened: #111 (disk check), #112 (module and Pester), #113 (per-owner `fleet.psd1`), #114 (migration plan). By 13:39, every check on all four was green. |
| 13:49 | An agent started the whole move: rebase the stack, extract the history, create the repository, and write the consumer PR. It created the repository **private**, because public visibility, the licence and the Gallery account were still the owner's decisions. |
| 14:17–14:26 | windows-runner-fleet #1 (hosted CI) and #2 (licence, security policy, ADRs) merged; #7 (release 0.3.0) opened. |
| 14:28 | The agent hit the 5-hour usage limit mid-task ("Now writing the installer…"). The work sat for 21 hours. |

### Day 2 (2026-12-11): the detour

| When | What |
| --- | --- |
| 11:29–12:33 | Work resumed. A coverage change on #112 was added, then removed as too complex. The plan was grilled: #91 and #94 were split along the module line. #117 carried the image half; the fleet half became windows-runner-fleet issues #10–#12. The manifest was cleaned up. |
| 12:42–12:47 | #111, #112 and #113 merged. The module was on `main`. |
| 12:56 | **The plan's Phase 0 host test for #117 failed.** Two runners in one container both took a job, then both jobs died within 6 seconds. PowerShell 7.7.1 crashes when a nested `pwsh` starts with `PSModulePath` set, and the runner's entrypoint sets it. A fresh runner image would have broken every self-hosted job. The plan said #117 merges only after this test. |
| 13:08–13:25 | 7.6.11 was found unaffected, and the bug was filed upstream ([PowerShell#28635](https://github.com/PowerShell/PowerShell/issues/28635)). The decision: tag the base images by PowerShell version (baseimages #40), build an LTS `-pwshlts` image (#41), and move the demos' PowerShell images to it (#118). |
| 14:48 | **#41 failed the new image scans.** The advisories had been published on 10 and 11 December. The hand-tagged 7.6.9 `-pwshlts` images shipped .NET 10.0.14, which was a real exposure. The 7.7.1 images were flagged for private copies of `System.Text.Json` and `Microsoft.Bcl.Cryptography` inside the bundled PSResourceGet; those were shown not to load at runtime. #40 was green only because the scans run on a PR only when it touches certain files. And the image scans read Docker Hub, so #41 couldn't pass until it had published. |
| 14:50–14:56 | #118 merged and #40 merged. #40's release had to be started by hand, because its files weren't in the build workflow's triggers. |
| 15:22 | **The host's 476 GB disk filled** under the base-image builds and publishes, with 300 dangling images. The owner ran `docker image prune` at 0 bytes free, and it kept running in the daemon after Ctrl+C. |
| 15:22–18:24 | Host recovery: monitoring the prune, restarting Docker, `hcsdiag` and `handle`, Defender exclusions for the Docker root, and deleting two tiers of images (14.6 GB free became 115 GB). An early claim of "300 GB of orphaned layers" was wrong: hard links had been counted many times over. It was corrected in #120. |
| 18:02 | #41 merged, with narrow, explained `.grype.yaml` ignores for the PSResourceGet copies. 7.6.11 ships .NET 10.0.16, which fixes the advisories, and every post-publish scan passed. |
| 18:07–18:18 | One more security fix on the way: baseimages #43 pinned `katex` to 0.18.11, an update Dependabot couldn't make. |
| 18:38 | **The migration resumed.** #114 (plan) and #117 (image half) merged, and the owner confirmed who holds the Gallery account. |

### Day 2, evening: the move itself

| When | What |
| --- | --- |
| 18:52–21:14 | windows-runner-fleet #8 (`Invoke-FleetMaintenance`) merged. Hardening that came out of the disk crisis merged in this repository: #121 (low-disk warning), #122 and baseimages #44 (sweep stale CI images before each job), and #120 (the host-storage-recovery skill). |
| 21:15 | The owner confirmed public visibility and the MIT licence. The full history was scanned for secrets before the switch. The gitleaks download was refused, so a git pattern scan was used instead. The repository went public at 21:18. |
| 21:25 | `main` protected (PRs, squash only), and `PSGALLERY_PUBLISH` set. |
| 21:29 | windows-runner-fleet #7 merged, and **v0.3.0** was released on GitHub and the PowerShell Gallery after the `release` environment's approval. |
| 21:51–23:26 | This repository switched to the pinned 0.3.0 release (#123). In parallel, windows-runner-fleet #13 (`Runner.PerContainer`, `Disk.WarnFreeGB`) and #14 (all Python replaced with PowerShell) merged. |
| 23:28–00:28 | **Host cut-over.** `-WhatIf` showed every runner would be recreated, not left alone as ADR 0023 expected: the registration token is in the compose environment (windows-runner-fleet#15). The runners moved to the Hub image (#124). Draining without `-IncludeFleet` cut off one running job, which was force-cancelled and re-run; the README was fixed (#125). |

### Day 3 (2026-12-12): first maintenance release

| When | What |
| --- | --- |
| 00:48–00:59 | `Invoke-FleetMaintenance` saw 1 dangling image where Docker had 236 (windows-runner-fleet#17); fixed in #18. |
| 01:03–01:10 | Release 0.4.0 (#19) failed in the release workflow: its tests needed `powershell-yaml`, which only `ci.yml` installed. #20 fixed it, and v0.4.0 was released. |
| 01:30 | #127 pins 0.4.0 here. The Compose files workflow can now try another release through the `RUNNERFLEET_VERSION` and `RUNNERFLEET_SHA256` repository variables. |

## How the security check delayed the move

The scans didn't fail anything in the module. The delay came through a chain:

1. The plan's Phase 0 required the two-runner host test before #117 merged, and the phase had to finish before the move continued. The move didn't need #117. The gate was there to settle #94 before the freeze.
2. The host test found a PowerShell 7.7.1 bug. Fixing it properly needed a base image on PowerShell's LTS line.
3. That base-image PR (#41) was the first to meet scans merged a day earlier, on advisories one or two days old. Some findings were real (.NET 10.0.14 in 7.6.9). Some were not (unloaded private copies). Telling them apart and scoping exceptions took time. So did a scan design that couldn't pass before publishing, and path filters that left #40 falsely green.
4. Rebuilding and publishing the base images filled the shared host's disk. Recovering the host took about three hours, and nothing could be built meanwhile.

From the failed host test (12:56) to the migration resuming (18:38) was 5 hours 42 minutes. Without the new scans, #41 would probably have merged in the first hour. The disk might still have filled, but later and with less churn.

The plan's own security gates cost little once the owner had decided: the secret scan took minutes, and so did the release approval and making the repository public. What cost time was waiting for those decisions. They had been asked for on day 1 and were answered on day 2 at 18:38 and 21:15.

## Lessons learned

1. **Keep gates off the critical path unless the move needs them.** Phase 0 tied the module move to #117's host test. Gate only the step that depends on it, and let the rest proceed.
2. **Land a new security check before a big change, or after it, not during.** The scans merged 12 minutes before the module request. Their first real findings arrived in the middle of the move. A new check should run report-only for a few days, so its first findings are triaged on their own schedule.
3. **A check must be able to pass on a PR, and run on every PR it judges.** Image scans that read Docker Hub can't pass before publishing. Path filters made #40 green while it shipped the same images #41 was failing on. Scan what the PR builds, and say when a scan was skipped.
4. **Exceptions should be narrow and explained, never a switch-off.** `.grype.yaml` ignores two files inside PSResourceGet, with the evidence that they don't load. The real exposure was fixed by moving to 7.6.11.
5. **Host tests catch what smoke tests don't.** The 7.7.1 bug only shows when a nested `pwsh` starts with `PSModulePath` set, which is exactly how the runner works. Smoke tests should run the image the way production uses it.
6. **A shared host needs headroom and automatic cleanup before a burst of builds.** The disk crisis led to the job-start sweep (#122), the low-disk warning (#121), the recovery skill (#120) and the maintenance fix (#18). Never start a prune at 0 bytes free, and judge space by `docker system df`, not by adding up layer folders, because hard links overcount.
7. **Ask for owner decisions first, and plan around the wait.** Creating the repository private was right. Asking for visibility, licence and Gallery ownership as the very first step of the plan would have saved most of a day.
8. **Split long agent tasks into resumable steps.** One agent doing the whole move hit the usage limit mid-step. The plan's checklist is what made resuming possible. Smaller tasks, at most about three agents at once, and a checkpoint commit per step are better.
9. **Check the plan's assumptions with `-WhatIf` before the cut-over.** ADR 0023 said `compose up` would leave the runners alone. It recreated all of them, because of the token (windows-runner-fleet#15). The README also lacked `-IncludeFleet`, and a job was lost.
10. **Every workflow that runs tests needs the same setup as CI.** The release workflow ran the tests without `powershell-yaml`, and PR CI never runs the release workflow. A release dry run on PRs that change either workflow would have caught it.
11. **Count what Docker counts.** `docker image ls` showed 1 dangling image where `--filter dangling=true` showed 236. Check a tool against Docker's own view before trusting it to clean up.
12. **Reserve ADR numbers in a stack.** Rebasing #14 onto #13 collided on PLT-0003. The rename to PLT-0004 missed three links, fixed in windows-runner-fleet#16.
13. **Pin security tools in CI, not ad hoc.** The plan's gitleaks scan depended on a download at the last moment, and that download was refused. A pinned secret-scanning job in the template would have run on every push.

## What's left

- **windows-runner-fleet#15:** the registration token recreates the runners on every start.
- **`Runner.DisableUpdate` and `Runner.Ephemeral`,** and issues #11 and #12.
- **#127:** pin 0.4.0, restart the fleet, and run the first real `Invoke-FleetMaintenance`.
