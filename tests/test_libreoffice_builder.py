"""The LibreOffice builder (tools/libreoffice-builder) and its patches fit together.

The build itself takes hours, so these check the mistakes that would only show up late in it.
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

import pytest
from repo_conventions import REPO_ROOT

BUILDER = REPO_ROOT / "tools" / "libreoffice-builder"
PATCHES = sorted((REPO_ROOT / "docs" / "libreoffice" / "patches").glob("*.patch"))
DOCKERFILE = (BUILDER / "Dockerfile").read_text(encoding="utf-8")
SHIMS = sorted(p.name for p in (BUILDER / "shims").iterdir())
LINUX_FILES = sorted(p for p in BUILDER.rglob("*") if p.is_file())


def test_patches_are_numbered_without_gaps() -> None:
    assert [p.name[:4] for p in PATCHES] == [f"{n:04}" for n in range(1, len(PATCHES) + 1)]


@pytest.mark.parametrize("path", LINUX_FILES, ids=lambda p: p.relative_to(BUILDER).as_posix())
def test_files_have_linux_line_endings(path: Path) -> None:
    assert b"\r" not in path.read_bytes(), "a carriage return breaks the script inside the Linux image"


@pytest.mark.parametrize("target", sorted(set(re.findall(r"ln -s (\S+) \S+\.(?:exe|EXE)\b", DOCKERFILE))))
def test_shim_links_point_at_a_shim(target: str) -> None:
    assert target in SHIMS


@pytest.mark.parametrize("source", re.findall(r"^COPY (?:--\S+ )?(\S+) ", DOCKERFILE, re.MULTILINE))
def test_copied_files_exist(source: str) -> None:
    assert (BUILDER / source).exists()


def test_vfs_overlay_lists_folders_and_files(tmp_path: Path) -> None:
    headers = tmp_path / "um"
    (headers / "sub").mkdir(parents=True)
    (headers / "Windows.h").touch()
    (headers / "sub" / "a.h").touch()
    out = tmp_path / "vfs.yaml"
    subprocess.run([sys.executable, BUILDER / "vfs_overlay.py", out, headers], check=True)

    overlay = json.loads(out.read_text(encoding="utf-8"))
    assert overlay["case-sensitive"] == "false"
    root = overlay["roots"][0]
    assert root["name"] == str(headers)
    assert [(e["type"], e["name"]) for e in root["contents"]] == [("file", "Windows.h"), ("directory", "sub")]
    assert root["contents"][1]["contents"][0]["name"] == "a.h"
