# Security policy

## Reporting a vulnerability

Please report security problems privately, through GitHub's
[private vulnerability reporting](https://github.com/zippy1981/windows-nano-demos/security/advisories/new),
not in a public issue. That covers this repo's Dockerfiles, build scripts and workflows, and the
`zippy1981/windows-nano-*` images on Docker Hub.

A vulnerability in a tool an image ships unchanged (PHP, Go, Rust, MySQL, Pandoc, OpenSSH and the like, or
Windows itself) belongs with that project. Tell us too if the images need a new version.

## What is supported

Only the current tags of each published image get fixes: `ltsc2019`, `ltsc2022` and `ltsc2025`, as
[ADR 0005](docs/adr/0005-tagging-scheme-for-windows-images.md) describes them. Older tags aren't rebuilt.
The images are rebuilt and republished from `main` when their base image or their source changes
([ADR 0006](docs/adr/0006-publish-to-docker-hub-only-from-main-via-scheduled-workflow.md)).

## How this repo is scanned

[ADR 0025](docs/adr/0025-scan-source-binaries-and-images.md) describes the scans and what each one blocks.
In short:

- The source: CodeQL (workflows and Python) and zizmor audit the workflows, gitleaks searches the history
  for secrets, dependency review checks the actions a pull request adds, and OpenSSF Scorecard rates the
  repo's practices. Every action is pinned to a commit SHA.
- The binaries: the tools the Dockerfiles download at pinned versions (Go, PHP, Node.js, Pandoc and micro so far)
  are downloaded, checked for ASLR and DEP, catalogued with Syft and scanned with Grype on every pull request,
  on `main` and weekly. Pull requests only report; on `main` a fixable high-severity vulnerability fails.
- The images: every published tag (each image, variant and Windows version) is catalogued with Syft from
  Docker Hub, split at its base image, and the part the image adds is scanned with Grype, weekly and after
  each publish. A fixable high-severity vulnerability there fails the scan. The scan warns when an image's
  base is behind the current one.

Results are in the repo's code scanning alerts.
