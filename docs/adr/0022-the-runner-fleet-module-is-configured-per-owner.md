# 0022. The runner fleet module is configured per owner

- Status: Accepted
- Amended by: [0023](0023-the-runner-fleet-module-lives-in-kothar-hq-windows-runner-fleet.md), as to where the module lives
- Superseded in part by [0023](0023-the-runner-fleet-module-lives-in-kothar-hq-windows-runner-fleet.md): the module, its README, its schema and the compose files moved to kothar-hq/windows-runner-fleet.
- Date: 2026-12-10
- Related: [0003](0003-self-hosted-nanoserver-runners-using-host-docker-daemon-via-named-pipe.md), [0015](0015-runner-fleet-and-artifact-cache-run-under-docker-compose.md), [0021](0021-runners-check-free-disk-space-before-every-job.md), [module README](https://github.com/kothar-hq/windows-runner-fleet/blob/main/README.md)

## Context

The runner fleet's scripts became the `RunnerFleet` PowerShell module. Other owners who need private, self-hosted Windows container builds could use it, but it assumed this repository everywhere: the owner and repository, the `<COMPUTERNAME>-nano` names, the labels, the runner and cache images, the subnet, the cache folder, the Compose download folder, the Docker pipe and the host's name. Compose files had them as defaults too.

## Decision

- **A PowerShell data file (`.psd1`) configures the fleet.** `Import-PowerShellDataFile` reads it, so it needs no extra module, takes comments, and can't run code. Its schema is fixed: an unknown key is an error, so a typo can't silently leave a default in place.
- **Precedence, lowest first:** the module's generic defaults, the file (`-ConfigPath` or `RUNNER_FLEET_CONFIG`), environment variables (the names the Compose files already used, such as `FLEET_SUBNET`), then function parameters. `Get-FleetConfig` reports every problem at once.
- **Repository or organization runners.** `GitHub.Scope` is `Repo` or `Org`. Organization runners can join a runner group, which the runner image passes to `config.cmd --runnergroup`.
- **Tokens are only ever supplied at run time:** from `gh`, or `-RegistrationToken` as a `SecureString`. The module sets the token, and every other Compose variable, for the one Compose call that needs it and restores the environment afterwards. A configuration key that looks like a secret is rejected.
- **The Compose files have no owner in them.** Owner-specific variables are required (`${VAR:?}`), so a raw `compose up` fails instead of guessing. They moved into the module (`compose/`), so the module is self-contained.
- **`Prefix` bounds what the module touches.** Every project it starts, scales or stops starts with it. A compose container outside it is never stopped, even when named.
- **This repository keeps working exactly as before.** `ci/runner-fleet/fleet.psd1` reproduces the fleet, and the wrapper scripts load it by default. The rendered Compose configuration is identical apart from an empty `RUNNER_GROUP`. `tests/test_compose.py` pins each value.

## Consequences

- The module can move to its own repository with its tests, and windows-nano-demos keeps only `fleet.psd1` and the wrappers.
- A raw `docker compose up` of the fleet's files now fails on the missing variables. Start the fleet with the module, as the README already said.
- An environment variable left set in a shell, such as `RUNNER_IMAGE`, now overrides the file. `Get-FleetConfig` shows the effective settings.
- The Compose files still have five runner services, so a fleet has at most five runners.

## Alternatives considered

- **JSON or YAML.** JSON has no comments. YAML needs a third-party module in PowerShell.
- **Parameters only.** Every call would repeat a dozen settings, and the wrappers would hard-code them again.
- **Generating the Compose file.** It would lift the five-runner limit, but the file would no longer be reviewable or testable as it stands.
