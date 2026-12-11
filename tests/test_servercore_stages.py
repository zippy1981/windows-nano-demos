"""A Server Core stage in a Nano Server image must say why it is needed (ADR 0017).

Build and fetch stages default to zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts, which has pwsh, curl,
bsdtar and jq. Server Core is a 5.6 GB pull, so a stage may use it only to harvest system DLLs or executables, run
an MSI or installer, or do something proven not to work on Nano Server. The comment block directly above its FROM
must contain "Server Core needed:" and the reason.
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest
from repo_conventions import REPO_ROOT

MARKER = "Server Core needed:"
SERVERCORE_FROM = re.compile(r"^FROM\s+(?:--\S+\s+)*mcr\.microsoft\.com/windows/servercore\b", re.IGNORECASE)
DOCKERFILES = sorted((REPO_ROOT / "nano-server").glob("*/Dockerfile"))


def unjustified_stages(text: str) -> list[int]:
    """Line numbers of Server Core FROM lines with no marker in the comment block directly above."""
    lines = text.splitlines()
    bad: list[int] = []
    for i, line in enumerate(lines):
        if not SERVERCORE_FROM.match(line.strip()):
            continue
        block: list[str] = []
        j = i - 1
        while j >= 0 and lines[j].lstrip().startswith("#"):
            block.append(lines[j])
            j -= 1
        if not any(MARKER in c for c in block):
            bad.append(i + 1)
    return bad


def test_dockerfiles_exist() -> None:
    assert DOCKERFILES, "no nano-server Dockerfiles found"


@pytest.mark.parametrize("path", DOCKERFILES, ids=lambda p: p.parent.name)
def test_servercore_stage_is_justified(path: Path) -> None:
    bad = unjustified_stages(path.read_text(encoding="utf-8"))
    assert not bad, (
        f"{path.relative_to(REPO_ROOT).as_posix()} line(s) {bad}: a Server Core stage in a nano-server image needs a "
        f"'{MARKER} <reason>' comment directly above its FROM. For downloads, hashes and unzipping use "
        "FROM zippy1981/nanoserver-base:ltsc${WINDOWS_VERSION}-pwshlts instead (ADR 0017)."
    )


@pytest.mark.parametrize(
    ("text", "expected"),
    [
        ("FROM mcr.microsoft.com/windows/servercore:ltsc${WINDOWS_VERSION}-amd64 AS fetch\n", [1]),
        ("# just a fetch\nFROM mcr.microsoft.com/windows/servercore:ltsc2025 AS fetch\n", [2]),
        ("# Server Core needed: odbc32.dll\nFROM mcr.microsoft.com/windows/servercore:ltsc2025 AS fetch\n", []),
        ("# Server Core needed: x\n\nFROM mcr.microsoft.com/windows/servercore:ltsc2025\n", [3]),
        ("FROM zippy1981/nanoserver-base:ltsc2025-pwshlts AS fetch\n", []),
    ],
)
def test_detector(text: str, expected: list[int]) -> None:
    assert unjustified_stages(text) == expected
