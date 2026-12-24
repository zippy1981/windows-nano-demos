"""Image builds download through the artifact cache (kothar-hq/windows-runner-fleet-images, images/artifact-cache).

A Dockerfile opts in by declaring ARG CACHE_IP. On the runner fleet, build-windows-image.yml then builds it on the cache's
network with CACHE_IP set. The Dockerfile writes a .curlrc under CURL_HOME that trusts the cache's root CA and resolves
every host the cache serves to the cache, downloads as before, and removes the .curlrc after its last download.
Without CACHE_IP the same Dockerfile downloads directly.
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest
from repo_conventions import REPO_ROOT, WORKFLOWS_DIR, dockerfile_lines, image_context, image_dirs

HOSTS_FIXTURE = REPO_ROOT / "tests" / "fixtures" / "artifact-cache-hosts.txt"
BUILD_WORKFLOW = WORKFLOWS_DIR / "build-windows-image.yml"

CACHE_ARG = re.compile(r"^ARG\s+CACHE_IP\b")
RESOLVE_LOOP = re.compile(r"for %h in \(([^)]*)\) do @echo resolve")
HTTPS_HOST = re.compile(r"https://([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)")
CLEANUP = re.compile(r'^RUN if exist "%CURL_HOME%" rmdir /s /q "%CURL_HOME%"$')
# A RUN that calls curl with options, or the download helper that calls curl for the editors image (its curl runs with
# the same CURL_HOME). Not CURL_HOME or curl-cache.
DOWNLOAD = re.compile(r"^RUN\b.*(?:\bcurl(?:\.exe)?\s+-|Get-VerifiedZip\.ps1)", re.IGNORECASE)


def cache_hosts() -> set[str]:
    """The HTTPS sites the cache serves, from its Caddyfile."""
    return {
        line.strip()
        for line in HOSTS_FIXTURE.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.startswith("#")
    }


def stages(lines: list[str]) -> list[list[str]]:
    """The instructions of each build stage, from its FROM to the next."""
    starts = [i for i, line in enumerate(lines) if line.upper().startswith("FROM ")]
    return [lines[start:end] for start, end in zip(starts, [*starts[1:], len(lines)], strict=True)]


def cache_stage(image_dir: Path) -> tuple[list[str], bool]:
    """The stage that sets up the cache, and whether it is the final stage (the one that becomes the image)."""
    all_stages = stages(dockerfile_lines(image_dir))
    users = [i for i, stage in enumerate(all_stages) if any(RESOLVE_LOOP.search(line) for line in stage)]
    assert len(users) == 1, f"{image_context(image_dir)}/Dockerfile: set up the cache in exactly one stage"
    return all_stages[users[0]], users[0] == len(all_stages) - 1


CACHE_USERS = [d for d in image_dirs() if any(CACHE_ARG.match(line) for line in dockerfile_lines(d))]


def test_some_image_uses_the_cache() -> None:
    assert CACHE_USERS, "no Dockerfile declares ARG CACHE_IP, so no build uses the artifact cache"


def test_the_caddyfile_lists_hosts() -> None:
    assert {"github.com", "go.dev", "dl.google.com"} <= cache_hosts()


@pytest.mark.parametrize("image_dir", CACHE_USERS, ids=image_context)
class TestDockerfileUsesTheCache:
    def test_resolves_only_hosts_the_cache_serves(self, image_dir: Path) -> None:
        loops = [m for line in dockerfile_lines(image_dir) for m in RESOLVE_LOOP.finditer(line)]
        assert len(loops) == 1, f"{image_context(image_dir)}/Dockerfile: write the .curlrc resolve lines in one RUN"
        hosts = set(loops[0].group(1).split())
        unknown = hosts - cache_hosts()
        assert not unknown, (
            f"{image_context(image_dir)}/Dockerfile resolves hosts the cache doesn't serve: {sorted(unknown)}"
        )

    def test_curl_home_never_reaches_the_image(self, image_dir: Path) -> None:
        lines = dockerfile_lines(image_dir)
        assert any(re.match(r"^ARG\s+CURL_HOME=", line) for line in lines), "declare CURL_HOME as a build argument"
        assert not any(re.match(r"^ENV\b.*\bCURL_HOME\b", line) for line in lines), (
            f"{image_context(image_dir)}/Dockerfile: CURL_HOME must be an ARG, not ENV, so the image's curl ignores the cache"
        )

    def test_declares_cache_ip_in_the_stage_that_uses_it(self, image_dir: Path) -> None:
        # A build argument declared before FROM, or in another stage, isn't visible to this stage's RUN steps
        lines, _ = cache_stage(image_dir)
        setup = next(i for i, line in enumerate(lines) if RESOLVE_LOOP.search(line))
        assert any(CACHE_ARG.match(line) for line in lines[:setup]), (
            f"{image_context(image_dir)}/Dockerfile: declare ARG CACHE_IP in the stage that sets up the cache, before it"
        )

    def test_sets_up_the_cache_before_the_first_download(self, image_dir: Path) -> None:
        lines, _ = cache_stage(image_dir)
        setup = next(i for i, line in enumerate(lines) if RESOLVE_LOOP.search(line))
        downloads = [i for i, line in enumerate(lines) if DOWNLOAD.search(line) and i != setup]
        assert downloads, f"{image_context(image_dir)}/Dockerfile sets up the cache in a stage that downloads nothing"
        assert setup < downloads[0], f"{image_context(image_dir)}/Dockerfile downloads before it sets up the cache"

    def test_removes_the_cache_settings_before_the_image(self, image_dir: Path) -> None:
        lines, final = cache_stage(image_dir)
        if not final:
            pytest.skip("the cache is set up in a build stage, which never reaches the image")
        setup = next(i for i, line in enumerate(lines) if RESOLVE_LOOP.search(line))
        assert any(CLEANUP.match(line) for line in lines[setup:]), (
            f'{image_context(image_dir)}/Dockerfile: add RUN if exist "%CURL_HOME%" rmdir /s /q "%CURL_HOME%" '
            "after the last download through the cache"
        )

    def test_reaches_only_cached_hosts_while_the_cache_is_set_up(self, image_dir: Path) -> None:
        # With Schannel, the .curlrc's cacert replaces the Windows trust store, so while it is in place curl can only
        # verify the cache. An HTTPS host it doesn't resolve to the cache fails with "untrusted root" (curl 60).
        lines, _ = cache_stage(image_dir)
        setup = next(i for i, line in enumerate(lines) if RESOLVE_LOOP.search(line))
        resolved = set(RESOLVE_LOOP.search(lines[setup]).group(1).split())
        end = next((i for i, line in enumerate(lines) if i > setup and CLEANUP.match(line)), len(lines))
        reached = {
            host for line in lines[setup + 1 : end] if line.startswith("RUN") for host in HTTPS_HOST.findall(line)
        }
        missing = reached - resolved
        assert not missing, (
            f"{image_context(image_dir)}/Dockerfile fetches {sorted(missing)} over HTTPS while the cache's .curlrc is "
            "in place, but doesn't resolve them to the cache. Add them to the Caddyfile and the resolve list, or "
            "download them before the setup or after the cleanup."
        )


def test_the_build_passes_the_cache_only_to_dockerfiles_that_declare_it() -> None:
    text = BUILD_WORKFLOW.read_text(encoding="utf-8")
    assert "ARG\\s+CACHE_IP" in text, "build-windows-image.yml must check the Dockerfile declares ARG CACHE_IP"
    assert "--network', $env:ARTIFACT_CACHE_NETWORK" in text
    assert '"CACHE_IP=$env:ARTIFACT_CACHE_IP"' in text


def test_the_build_falls_back_to_direct_downloads() -> None:
    text = BUILD_WORKFLOW.read_text(encoding="utf-8")
    assert "/healthz" in text and "downloads directly" in text, (
        "build-windows-image.yml must check the cache answers, and build without it when it doesn't"
    )


def test_callers_cannot_set_cache_ip() -> None:
    assert "'WINDOWS_VERSION', 'BASE_IMAGE', 'CACHE_IP'" in BUILD_WORKFLOW.read_text(encoding="utf-8")
