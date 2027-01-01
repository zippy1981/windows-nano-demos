# 0024. The runner image and the artifact cache are built in kothar-hq/windows-runner-fleet-images

- Status: Accepted
- Date: 2026-12-23
- Deciders: zippy1981
- Related: [0003](0003-self-hosted-nanoserver-runners-using-host-docker-daemon-via-named-pipe.md), [0014](0014-artifact-cache-with-caddy-on-ltsc2025.md), [0015](0015-runner-fleet-and-artifact-cache-run-under-docker-compose.md), [0019](0019-a-runner-container-can-run-several-runners.md), [0023](0023-the-runner-fleet-module-lives-in-kothar-hq-windows-runner-fleet.md), [0025](0025-scan-source-binaries-and-images.md)
- Supersedes: [0014](0014-artifact-cache-with-caddy-on-ltsc2025.md) and [0019](0019-a-runner-container-can-run-several-runners.md), as to where their images are built. Their decisions stand in the new repository's records.

## Context

The fleet's runner image (`zippy1981/windows-nano-gh-runner`) and artifact cache (`zippy1981/windows-nano-artifact-cache`) lived here, built by this repository's workflows on the host's runners. The RunnerFleet module now lives in [kothar-hq/windows-runner-fleet](https://github.com/kothar-hq/windows-runner-fleet) (0023), and the fleet's images need the same ownership: their security scans, Docker Hub publishing and rebuilds on a new base belong with them.

## Decision

- **[kothar-hq/windows-runner-fleet-images]({NEW})** builds, tests, scans and publishes both images, under the same Docker Hub names and tags. Its records cover the image contracts (PLT-0001 to PLT-0003), publishing (OP-0002), rebuilds on a new base (OP-0003) and its security model (SEC-0001).
- **This repository only consumes them.** `ci/runner-fleet/fleet.psd1` names `docker.io/zippy1981/windows-nano-gh-runner:2022` and `docker.io/zippy1981/windows-nano-artifact-cache:2025`. The fleet pulls both images before it starts; it never builds them. The Compose files workflow pulls the cache image and passes it to `Test-FleetCompose`.
- The image folders and their caller workflows are removed from this repository (#154).

## Consequences

- A change to the runner's or the cache's contract is made in the new repository, and the module's README and `fleet.psd1` follow it there.
- The images' history is kept in the new repository (imported with `git filter-repo`), and so are the ADRs 0014 and 0019 that it imported (`docs/adr/history/`).
- Upgrading the fleet means pulling the new image and restarting it between jobs, as before, since `Start-RunnerFleet` never pulls.
- The cache's list of hosts, which the build tests in this repository check Dockerfiles against, is a fixture copied from the new repository's Caddyfile. Both change together.

## Alternatives considered

- **Keep the images here.** The fleet's security and publishing would stay tied to a repository of thirty demo images, and the new repository's shared rules (the org runners, SEC-0001) would not reach them.
- **Move the images without changing the fleet's configuration.** The fleet would still build them from folders that no longer exist, so the move has to change `fleet.psd1` and the compose workflow with it.
