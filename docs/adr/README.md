# Architecture decision records

These records explain why this repo is built the way it is. Each one covers a single decision in MADR style: status, context, decision, consequences, and alternatives considered. To add one, use the `adr` agent or copy the layout of an existing record into the next number, and add it to this table. To change a decision, write a new record that supersedes or amends the old one; an accepted record is frozen. The shared check in `.github/workflows/adr-governance.yml` enforces this ([0026](0026-the-shared-adr-governance-action-checks-adrs.md)).

| Number | Title | Status | Date |
| --- | --- | --- | --- |
| 0001 | [Record architecture decisions](0001-record-architecture-decisions.md) | Accepted | 2026-11-04 |
| 0002 | [Build every image for ltsc2019, ltsc2022, and ltsc2025](0002-build-every-image-for-ltsc2019-ltsc2022-and-ltsc2025.md) | Accepted | 2026-11-04 |
| 0003 | [Self-hosted nanoserver runners using the host docker daemon via named pipe](0003-self-hosted-nanoserver-runners-using-host-docker-daemon-via-named-pipe.md) | Accepted | 2026-11-04 |
| 0004 | [Rebuild all images on base-image digest change](0004-rebuild-all-images-on-base-image-digest-change.md) | Accepted | 2026-11-04 |
| 0005 | [Tagging scheme for Windows images](0005-tagging-scheme-for-windows-images.md) | Accepted | 2026-11-04 |
| 0006 | [Publish to Docker Hub only from main via the image refresh workflow](0006-publish-to-docker-hub-only-from-main-via-scheduled-workflow.md) | Accepted | 2026-11-04 |
| 0007 | [Separate tool-version bumps from base-image refreshes](0007-separate-tool-version-bumps-from-base-image-refreshes.md) | Accepted | 2026-11-04 |
| 0008 | [Images take the Windows version as an argument, default to 2025, and build as a matrix](0008-images-take-windows-version-defaulting-to-2025-built-as-a-matrix.md) | Accepted | 2026-11-04 |
| 0009 | [All image builds use one reusable workflow](0009-all-image-builds-use-one-reusable-workflow.md) | Accepted | 2026-11-04 |
| 0010 | [Python tooling uses uv, with the Python version set by the `UV_PYTHON` environment variable](0010-python-tooling-uses-uv-with-the-python-version-from-uv-python.md) | Accepted | 2026-11-04 |
| 0011 | [Repository conventions are enforced by tests in CI](0011-repository-conventions-are-enforced-by-tests-in-ci.md) | Accepted | 2026-11-04 |
| 0012 | [Images live in a directory for their base image](0012-images-live-in-a-directory-for-their-base-image.md) | Accepted | 2026-11-05 |
| 0013 | [The Go image has a cgo variant using llvm-mingw](0013-the-go-image-has-a-cgo-variant-using-llvm-mingw.md) | Accepted | 2026-11-05 |
| 0014 | [Artifact cache with Caddy on ltsc2025](0014-artifact-cache-with-caddy-on-ltsc2025.md) | Superseded | 2026-11-06 |
| 0015 | [The runner fleet and the artifact cache run under Docker Compose](0015-runner-fleet-and-artifact-cache-run-under-docker-compose.md) | Accepted | 2026-11-06 |
| 0016 | [The ReactOS and Wine tool images share one fetch layout](0016-reactos-and-wine-tool-images-share-one-fetch-layout.md) | Proposed | 2026-11-08 |
| 0017 | [Nano Server images build on zippy1981/nanoserver-base](0017-nano-server-images-build-on-zippy1981-nanoserver-base.md) | Accepted | 2026-11-09 |
| 0018 | [Publishing nanoserver-base dispatches the image refresh](0018-nanoserver-base-publishes-dispatch-the-image-refresh.md) | Accepted | 2026-11-10 |
| 0019 | [A runner container can run several runners](0019-a-runner-container-can-run-several-runners.md) | Superseded | 2026-11-11 |
| 0020 | [Build isolation is a setting of the runner host](0020-build-isolation-is-a-setting-of-the-runner-host.md) | Accepted | 2026-11-11 |
| 0021 | [Runners check free disk space before every job](0021-runners-check-free-disk-space-before-every-job.md) | Accepted | 2026-12-10 |
| 0022 | [The runner fleet module is configured per owner](0022-the-runner-fleet-module-is-configured-per-owner.md) | Accepted | 2026-12-10 |
| 0023 | [The runner fleet module lives in kothar-hq/windows-runner-fleet and is consumed as a pinned release](0023-the-runner-fleet-module-lives-in-kothar-hq-windows-runner-fleet.md) | Accepted | 2026-12-11 |
| 0024 | [The runner image and the artifact cache are built in kothar-hq/windows-runner-fleet-images](0024-the-runner-image-and-the-artifact-cache-are-built-in-windows-runner-fleet-images.md) | Accepted | 2026-12-23 |
| 0025 | [Scan the source, the binaries and the images](0025-scan-source-binaries-and-images.md) | Accepted | 2026-12-11 |
| 0026 | [The shared adr-governance action checks the ADRs](0026-the-shared-adr-governance-action-checks-adrs.md) | Accepted | 2027-01-01 |
