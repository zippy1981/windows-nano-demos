---
name: safe-docker-cleanup
description: Remove leftover Docker containers and images from experiments on this repo's shared host without touching CI, the runners or other sessions' work. Use after any local experiment or spike, or when asked to clean up images.
---

# Safe Docker cleanup

The Docker daemon on this host is shared by five self-hosted runner containers, every agent, and the user's other sessions. Broad cleanup commands destroy other people's work and the build cache, so **never run `docker system prune`, `docker image prune`, `docker container prune`, `docker builder prune` or `docker rmi` on images you didn't create.**

## While experimenting

Name everything you create with one unique prefix, for example `cgo-exp-`, `mysql-spike` or `<task>-test-`, using `--name` for containers and `-t` for images. That makes cleanup exact.

## Cleaning up

```pwsh
./scripts/Remove-DockerArtifacts.ps1 -Prefix cgo-exp- -WhatIf    # list what would go
./scripts/Remove-DockerArtifacts.ps1 -Prefix cgo-exp-            # remove containers, then untag images
./scripts/Remove-DockerArtifacts.ps1 -Prefix cgo-exp- -IncludeParents   # also free their layers
```

- **Default:** images are untagged with `docker rmi --no-prune`, which keeps their parent layers. Those layers may be the build cache that CI relies on: removing an image *with* its parents is what made CI rebuild from scratch.
- **`-IncludeParents`:** use it only for images built from bases nothing else uses, such as a throwaway experiment.
- **Refusals:** the script refuses prefixes shorter than 4 characters and any prefix that overlaps the runners (`DEARING-HP-Z-nano*`), the runner and cache images, `zippy1981/` or `mcr.microsoft.com`.

## The stale CI sweep

Cancelled or killed CI jobs never reach their Cleanup step, so every self-hosted job begins with:

```pwsh
./scripts/Remove-DockerArtifacts.ps1 -TagLike 'windows-*:ci-*', 'go-smoke-*:*' -OlderThanHours 12 -WhatIf
```

It untags images that match a pattern and are older than the limit (the newer of created and last-tagged, because a cached rebuild keeps its old creation time). It skips `zippy1981/*`, `mcr.microsoft.com/*`, the runner image, any image a container (even a stopped one) was created from, and the artifact cache unless the tag starts with `ci-`. It never uses `-f`. Run it with `-WhatIf` first by hand; the limit is at least 1 hour.

## Things to leave alone

- Containers named `DEARING-HP-Z-nano*` (the runners) and `windows-nano-artifact-cache`
- Base images from `mcr.microsoft.com/windows/*`
- Images another session is building: check `docker ps` for build containers before cleaning
