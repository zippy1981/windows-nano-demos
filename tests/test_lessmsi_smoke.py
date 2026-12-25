"""The lessmsi smoke test reads other images' versions from their Dockerfiles. It runs only on Windows CI, so check here
that every pin it asks for is still there."""

from __future__ import annotations

import re

import pytest
from repo_conventions import REPO_ROOT

SMOKE_TEST = REPO_ROOT / "server-core" / "server-core-lessmsi" / "smoke-test.ps1"
PINS = re.findall(r"Get-Pin '([^']+)' '([^']+)'", SMOKE_TEST.read_text(encoding="utf-8"))


def test_the_smoke_test_reads_pins() -> None:
    assert len(PINS) >= 8


@pytest.mark.parametrize(("folder", "name"), PINS, ids=[name for _, name in PINS])
def test_the_pin_is_in_its_dockerfile(folder: str, name: str) -> None:
    lines = (REPO_ROOT / folder / "Dockerfile").read_text(encoding="utf-8").splitlines()
    literal = re.compile(rf"\b{name}=[^\s\"'\\$]+")
    assert any(literal.search(line) for line in lines if not line.lstrip().startswith("#"))
