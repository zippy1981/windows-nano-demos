"""Download the tools the Dockerfiles pin, for scanning (.github/workflows/scan-binaries.yml, ADR 0025).

The pins come from scripts/check_versions.py (`find_pins`, the same ones it compares with upstream), so a version bump
in a Dockerfile changes what is scanned with no second edit. This module adds only what check_versions doesn't know: the
URL each Dockerfile downloads from, and the NVD name of the tool.

    uv run python scripts/binary_pins.py matrix                       # the workflow's matrix, as JSON
    uv run python scripts/binary_pins.py fetch go --out RUNNER_TEMP/tools   # download, verify, unpack; prints JSON

The download goes to a file and is unpacked from the file (never piped into tar: tests/test_no_tar_from_pipe.py). Where
a Dockerfile pins the file's SHA-256, a mismatch fails here. Where it doesn't, the hash is reported so the pin can be added.

Not every pinned tool is covered yet; see TOOLS, and the follow-up issue linked from ADR 0025.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import sys
import time
import urllib.error
import urllib.request
import zipfile
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import check_versions

REPO_ROOT = check_versions.REPO_ROOT


@dataclass(frozen=True)
class Tool:
    """A tool whose pin is scanned.

    dockerfile and pin name the `<NAME>_VERSION=` line that chooses the version. url may use {version} (the pin's value
    up to `version_split`), {version_full} (all of it) and {SOME_VERSION} for another value read from the same Dockerfile.
    cpe is the NVD name with {version}, or empty when Syft finds the tool's own packages in the files.
    """

    name: str
    dockerfile: str
    pin: str
    url: str
    file: str
    cpe: str = ""
    sha256_pin: str = ""
    # PHP_VERSION=8.5.12-1: the part after the dash is the build number, not part of the version NVD knows
    version_split: str = ""
    # Files and folders inside the archive that the Dockerfile deletes after unpacking, so the scan sees what the image
    # ships. {version} is filled in, and a name may be a glob.
    removed: tuple[str, ...] = ()


TOOLS: dict[str, Tool] = {
    tool.name: tool
    for tool in (
        Tool(
            "go",
            "nano-server/nano-server-go/Dockerfile",
            "GO_VERSION",
            "https://go.dev/dl/go{version}.windows-amd64.zip",
            "go.zip",
            cpe="cpe:2.3:a:golang:go:{version}:*:*:*:*:*:*:*",
        ),
        Tool(
            "php",
            "nano-server/nano-server-php/Dockerfile",
            "PHP_VERSION",
            "https://windows.php.net/downloads/releases/archives/php-{version_full}-nts-Win32-vs{PHP_VS_VERSION}-x64.zip",
            "php.zip",
            cpe="cpe:2.3:a:php:php:{version}:*:*:*:*:*:*:*",
            version_split="-",
            # PHP bundles libpq 16.15, which has known vulnerabilities; the image never enables pgsql (#145)
            removed=("libpq.dll", "ext/php_pgsql.dll", "ext/php_pdo_pgsql.dll"),
        ),
        Tool(
            "node",
            "nano-server/nano-server-php/Dockerfile",
            "NODE_VERSION",
            "https://nodejs.org/dist/v{version}/node-v{version}-win-x64.zip",
            "node.zip",
            cpe="cpe:2.3:a:nodejs:node.js:{version}:*:*:*:*:*:*:*",
        ),
        Tool(
            "pandoc",
            "nano-server/nano-server-pandoc/Dockerfile",
            "PANDOC_VERSION",
            "https://github.com/jgm/pandoc/releases/download/{version}/pandoc-{version}-windows-x86_64.zip",
            "pandoc.zip",
            cpe="cpe:2.3:a:pandoc:pandoc:{version}:*:*:*:*:*:*:*",
            sha256_pin="PANDOC_SHA256",
        ),
        Tool(
            "mysql",
            "nano-server/nano-server-mysql/Dockerfile",
            "MYSQL_VERSION",
            "https://cdn.mysql.com/Downloads/MySQL-8.4/mysql-{version}-winx64.zip",
            "mysql.zip",
            cpe="cpe:2.3:a:oracle:mysql:{version}:*:*:*:*:*:*:*",
        ),
        Tool(
            "mingit",
            "nano-server/nano-server-go/Dockerfile",
            "MINGIT_VERSION",
            "https://github.com/git-for-windows/git/releases/download/v{MINGIT_RELEASE}/MinGit-{MINGIT_BUILD}-64-bit.zip",
            "mingit.zip",
            cpe="cpe:2.3:a:git-scm:git:{version}:*:*:*:*:*:*:*",
        ),
        Tool(
            "llvm-mingw",
            "nano-server/nano-server-go/Dockerfile",
            "LLVM_MINGW_VERSION",
            "https://github.com/mstorsjo/llvm-mingw/releases/download/{version}/llvm-mingw-{version}-ucrt-x86_64.zip",
            "llvm-mingw.zip",
            # Python is there for lldb. The Go image deletes it, and the antiword image only builds with llvm-mingw.
            removed=(
                "llvm-mingw-{version}-ucrt-x86_64/python",
                "llvm-mingw-{version}-ucrt-x86_64/bin/libpython*",
            ),
        ),
        Tool(
            "helix",
            "nano-server/nano-server-editors/Dockerfile",
            "HELIX_VERSION",
            "https://github.com/helix-editor/helix/releases/download/{version}/helix-{version}-x86_64-windows.zip",
            "helix.zip",
            sha256_pin="HELIX_SHA256",
        ),
        Tool(
            "openssh",
            "nano-server/nano-server-ssh/Dockerfile",
            "OPENSSH_VERSION",
            "https://github.com/PowerShell/Win32-OpenSSH/releases/download/{version_full}/OpenSSH-Win64.zip",
            "openssh.zip",
            # 10.4.0.0p1-Preview: the release tag keeps "-Preview"; the scanned version drops it
            version_split="-",
        ),
    )
}


@dataclass
class Resolved:
    """One tool with its pin read from the Dockerfile."""

    tool: str
    version: str
    url: str
    file: str
    cpe: str
    dockerfile: str
    line: int
    sha256_pin: str


def read_value(dockerfile: Path, name: str) -> tuple[str, int]:
    """The value and line of `NAME=value` in an ENV or ARG line, skipping comments."""
    pattern = re.compile(rf"\b{re.escape(name)}=(?P<value>\"[^\"]*\"|[^\s\"\\]+)")
    for number, line in enumerate(dockerfile.read_text(encoding="utf-8").splitlines(), start=1):
        if line.lstrip().startswith("#"):
            continue
        if match := pattern.search(line):
            return match["value"].strip("\"'"), number
    raise LookupError(f"{name} is not set in {dockerfile.name}")


def resolve(name: str, root: Path = REPO_ROOT) -> Resolved:
    """Read the tool's version from the pins check_versions finds, and fill in its URL, NVD name and anchor line."""
    tool = TOOLS[name]
    pins = [p for p in check_versions.find_pins(root) if p.dockerfile == tool.dockerfile and p.name == tool.pin]
    if len(pins) != 1:
        raise LookupError(f"{tool.pin} is not pinned in {tool.dockerfile} (check_versions.find_pins found {len(pins)})")
    full = pins[0].current
    version = full.split(tool.version_split)[0] if tool.version_split else full
    if not re.fullmatch(r"[\w.]+(-[\w.]+)?", full):
        raise ValueError(f"{tool.pin} in {tool.dockerfile} is {full!r}, which isn't a plain version")
    dockerfile = root / tool.dockerfile
    values = {"version": version, "version_full": full}
    for placeholder in re.findall(r"\{([A-Z][A-Z0-9_]*)\}", tool.url):
        values[placeholder] = read_value(dockerfile, placeholder)[0]
    sha256 = ""
    if tool.sha256_pin:
        sha256 = read_value(dockerfile, tool.sha256_pin)[0].lower()
        if not re.fullmatch(r"[0-9a-f]{64}", sha256):
            raise ValueError(f"{tool.sha256_pin} in {tool.dockerfile} is not a SHA-256")
    return Resolved(
        tool=name,
        version=version,
        url=tool.url.format(**values),
        file=tool.file,
        cpe=tool.cpe.format(version=version) if tool.cpe else "",
        dockerfile=tool.dockerfile,
        line=read_value(dockerfile, tool.pin)[1],
        sha256_pin=sha256,
    )


def matrix() -> dict[str, list[dict[str, str]]]:
    """The workflow's matrix: one leg per tool."""
    return {"include": [{"tool": name} for name in TOOLS]}


Opener = Callable[[str], Any]


def open_url(url: str) -> Any:
    request = urllib.request.Request(url, headers={"User-Agent": "windows-nano-demos-scan"})
    return urllib.request.urlopen(request, timeout=120)


def download(url: str, destination: Path, *, attempts: int = 3, opener: Opener | None = None, sleep=time.sleep) -> str:
    """Download to a file (never a pipe) and return its SHA-256, retrying transient failures."""
    opener = opener or open_url
    for attempt in range(1, attempts + 1):
        digest = hashlib.sha256()
        try:
            with opener(url) as response, destination.open("wb") as out:
                while chunk := response.read(1 << 20):
                    digest.update(chunk)
                    out.write(chunk)
            return digest.hexdigest()
        except (urllib.error.URLError, OSError, TimeoutError):
            if attempt == attempts:
                raise
            sleep(5 * attempt)
    raise AssertionError("unreachable")  # pragma: no cover


def unpack(archive: Path, destination: Path) -> list[Path]:
    """Unpack a zip from its file. zipfile refuses absolute and `..` member names. Returns the .exe and .dll files."""
    with zipfile.ZipFile(archive) as zf:
        zf.extractall(destination)
    binaries = [p for p in destination.rglob("*") if p.is_file() and p.suffix.lower() in {".exe", ".dll"}]
    if not binaries:
        raise ValueError(f"{archive.name} contained no .exe or .dll")
    for binary in binaries:
        # A zip method the unpacker can't decode could leave empty files behind instead of failing
        with binary.open("rb") as handle:
            if handle.read(2) != b"MZ":
                raise ValueError(f"{binary} is not a Windows executable; was it unpacked correctly?")
    return binaries


def fetch(name: str, out: Path, root: Path = REPO_ROOT, **download_args) -> dict[str, object]:
    """Download, verify and unpack one tool into out/<name>/. Returns what the workflow needs to scan it."""
    resolved = resolve(name, root)
    folder = out / name
    if folder.exists():
        shutil.rmtree(folder)
    files = folder / "files"
    files.mkdir(parents=True)
    archive = folder / resolved.file
    sha256 = download(resolved.url, archive, **download_args)
    if resolved.sha256_pin and sha256 != resolved.sha256_pin:
        archive.unlink()
        raise ValueError(
            f"SHA-256 mismatch for {resolved.url}: {resolved.dockerfile} pins {resolved.sha256_pin}, got {sha256}"
        )
    unpack(archive, files)
    for pattern in TOOLS[name].removed:
        path = pattern.format(version=resolved.version)
        targets = list(files.glob(path))
        if not targets:
            raise ValueError(f"{resolved.url} has no {path}, which {resolved.dockerfile} deletes; update `removed`")
        for target in targets:
            if target.is_dir():
                shutil.rmtree(target)
            else:
                target.unlink()
    return {
        "tool": name,
        "version": resolved.version,
        "url": resolved.url,
        "sha256": sha256,
        "sha256_verified": bool(resolved.sha256_pin),
        "path": str(files),
        "dockerfile": resolved.dockerfile,
        "line": resolved.line,
        "cpe": resolved.cpe,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("matrix", help="print the workflow's matrix as JSON")
    fetcher = commands.add_parser("fetch", help="download, verify and unpack a tool, and print what to scan as JSON")
    fetcher.add_argument("tool", choices=sorted(TOOLS))
    fetcher.add_argument("--out", type=Path, required=True, help="the folder to put <tool>/ in")
    args = parser.parse_args(argv)
    if args.command == "matrix":
        print(json.dumps(matrix(), separators=(",", ":")))
        return 0
    try:
        print(json.dumps(fetch(args.tool, args.out), indent=2))
    except (ValueError, LookupError, OSError, zipfile.BadZipFile) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
