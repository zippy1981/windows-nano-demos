# 0025. Scan the source, the binaries and the images

- Status: Proposed
- Date: 2026-12-11
- Deciders: zippy1981
- Related: [0003](0003-self-hosted-nanoserver-runners-using-host-docker-daemon-via-named-pipe.md), [0006](0006-publish-to-docker-hub-only-from-main-via-scheduled-workflow.md), [0009](0009-all-image-builds-use-one-reusable-workflow.md), [0011](0011-repository-conventions-are-enforced-by-tests-in-ci.md), [SECURITY.md](../../SECURITY.md)
- Amends [0011](0011-repository-conventions-are-enforced-by-tests-in-ci.md): actions owned by GitHub are pinned to a commit like every other action.
- Mirrors [ADR 0014 of zippy1981/windows-nano-baseimages](https://github.com/zippy1981/windows-nano-baseimages/blob/main/docs/adr/0014-scan-source-binaries-and-images.md).

## Context

This repo publishes about 30 Windows container images to Docker Hub (`zippy1981/windows-nano-*`) that people run, built on self-hosted runners that drive the host's Docker daemon (0003). Its workflows hold a Docker Hub token. Before this decision nothing scanned the source, the binaries the Dockerfiles download or the published images. The sister repo, windows-nano-baseimages, adopted three scans in December 2026 after an audit; this repo has the same exposure.

An audit of the workflows with zizmor 1.33.1 (2026-12-11) found:

- 12 actions referenced by a movable tag (`actions/checkout@v7` and `actions/setup-node@v4`)
- `${{ }}` expressions expanded straight into the `run:` scripts of the shared `build-windows-image.yml` (the image name, the build context, the Windows version and the commit), in the job that holds the Docker Hub token
- checkouts that left the token in `.git/config`
- workflows without a `permissions:` block, so the repository's default token permissions applied
- a `workflow_run` trigger (`os-badges.yml`)
- an unpinned `npm install -g markdownlint-cli` in the markdown check

## Decision

We will scan three things, with tools that run in pinned containers or as SHA-pinned actions, on GitHub-hosted runners only, and report to GitHub code scanning as SARIF. SARIF is uploaded only when the run isn't from a fork, because a fork's token can't write security events.

1. **The source** (`scan-source.yml`, `codeql.yml`, `scorecard.yml`), on every pull request, on `main` and weekly. There are no path filters, so these can be required checks.
   - zizmor audits the workflows. A finding fails the check.
   - CodeQL analyses the `actions` and `python` languages with the `security-extended` queries.
   - gitleaks searches the whole history for secrets. A finding fails the check. `.gitleaks.toml` allowlists test fixtures one rule and one path at a time, with a reason.
   - Dependency review fails a pull request that adds an action with a known vulnerability.
   - OpenSSF Scorecard rates the repo's practices and publishes the score.
2. **The binaries** the Dockerfiles download at pinned versions (`scan-binaries.yml`), on every pull request, on `main`, weekly and by hand, with no path filters.
   - `scripts/binary_pins.py` reads each tool's version from the pins `scripts/check_versions.py` already finds (so a bump in a Dockerfile changes what is scanned), downloads the file, verifies the SHA-256 where the Dockerfile pins one, and unpacks it from the file, never through a pipe into `tar`. It reports the hash of a download the Dockerfile doesn't pin, so a pin can be added.
   - `scripts/Test-PeHardening.ps1` reads the PE headers of every `.exe` and `.dll` and reports ASLR (with relocations), 64-bit ASLR and DEP. These are third-party files, so it only reports.
   - Syft writes a CycloneDX SBOM, with the tool's NVD CPE added where its files carry no package metadata, and Grype scans it (`scripts/scan-sbom.sh`, `.grype.yaml`). Findings go to code scanning, anchored at the tool's version pin in its Dockerfile.
   - **On pull requests the scan only reports.** A new check should be seen to work before it blocks. On `main`, on the weekly run and by hand, a vulnerability with a fix, high or critical, fails the tool's check.
   - **Covered first:** Go, PHP, Node.js, Pandoc and micro. The rest of the pinned downloads follow in a separate issue: MySQL, Caddy and its plugins, MinGit, 7-Zip, Helix, nano, llvm-mingw, Rust and rustup, OpenSSH, Far, the PowerShell modules, the Docker CLI and the Actions runner, and the Go image's older release lines.
3. **The published images** (`scan-images.yml`), weekly, by hand, and after each image refresh that publishes (`image-refresh.yml` calls it for the images it rebuilt).
   - `scripts/scan_images.py` lists the images and tags from the caller workflows, through `refresh_matrix.py`'s discovery: every variant and Windows version, under the moving tag the refresh publishes. A new image is scanned with no edit.
   - Syft catalogues each tag straight from Docker Hub, and the SBOM is split by layer at the image's base (the `base.name` and `base.digest` labels the publish step writes: `zippy1981/nanoserver-base` or Microsoft's Server Core). What the layers after the base contain is what the image adds, and Grype scans that: a vulnerability with a fix, high or critical, fails the check and goes to code scanning, anchored at the Dockerfile's final `FROM`. The base's SBOM is kept as an artifact but not scanned here; Windows' own files match advisories Microsoft may have backported, and the tools in nanoserver-base are scanned by windows-nano-baseimages.
   - The scan warns when the image's base has moved since it was built.
   - **On a pull request the scan only informs,** and says so in its summary: it reads the tags already published, not what the pull request builds. It runs only when the scan itself changes, and covers ltsc2025 only.

Alongside the scans, the workflows are hardened, and tests keep them that way:

- **Every action is pinned to a full commit SHA with its version in a comment** (`uses: actions/checkout@<sha> # v7.0.1`), GitHub's own actions included. `tests/test_workflows.py` fails on any `uses:` that isn't. Dependabot updates the SHA and the comment together, after a seven-day cooldown.
- **`permissions:` are least privilege.** Every workflow sets `contents: read` or `{}` at the top, and a job widens it only where it needs to.
- **Checkouts set `persist-credentials: false`**, except the one job that pushes (`os-badges.yml`), which says why next to the checkout.
- **No `${{ }}` expression is expanded into a `run:` script.** The shared workflow passes its inputs and matrix leg through `env:`, and reads the commit and repository from the runner's `GITHUB_*` variables.
- **Security workflows never run on the self-hosted runners.** They read only source, public registries and published images, so the self-hosted host stays out of reach of anything a scanner downloads. Some run their scanner as a Linux container with `docker run` on the hosted runner, so the convention tests list them in `HOSTED_SCANNER_WORKFLOWS`: they are exempt from "jobs that run docker use the self-hosted runner", and a test fails if any of them uses a self-hosted label.
- **The markdown check installs markdownlint-cli from a lockfile** (`tools/markdownlint/package-lock.json`, `npm ci --ignore-scripts`) instead of `npm install -g`. Dependabot watches the lockfile and `uv.lock`.
- **`workflow_run` stays in `os-badges.yml`,** with a `zizmor: ignore[dangerous-triggers]` and the reasons: it is the only way to learn the image workflows' results on `main`, the job runs only for this repo's own non-pull-request runs, and it checks out `main`, never the triggering run's code.

## Consequences

- A new workflow with an unpinned action, or a script that interpolates `${{ }}`, fails a check.
- Pinning to SHAs makes every action update a pull request. Dependabot opens them, and the same required checks run on them.
- With every action pinned, the repository setting that requires SHA pinning can be turned on (owner action).
- A new advisory against a pinned tool shows up in code scanning within a week, and blocks the next change on `main`; on a pull request it is only reported until the check has proven itself.
- Uploading SARIF needs code scanning enabled, and dependency review needs the dependency graph. Until the owner enables them those steps fail.
- Trivy is left out on purpose: its actions and images were compromised in March 2026.

## Alternatives considered

- **Trivy** for source and images: see above. Grype and Syft cover the same ground here.
- **Running the scanners on the self-hosted runners**: the host's Docker daemon is effectively admin on the host (0003), and scanners download and parse untrusted data. Hosted runners keep that away from it.
- **Leaving GitHub's own actions on version tags (0011's rule)**: a tag can move even for `actions/*`. One rule for every action is simpler to test and to explain.
