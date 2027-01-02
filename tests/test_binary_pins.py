"""Tests for scripts/binary_pins.py: which pinned tools the binary scan downloads. Offline: downloads are faked."""

from __future__ import annotations

import hashlib
import io
import json
import re
import urllib.error
import urllib.parse
import zipfile
from pathlib import Path
from typing import Self

import binary_pins as bp
import check_versions as cv
import pytest


def make_zip(files: dict[str, bytes]) -> bytes:
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as zf:
        for name, data in files.items():
            zf.writestr(name, data)
    return buffer.getvalue()


class Response(io.BytesIO):
    def __enter__(self) -> Self:
        return self

    def __exit__(self, *exc: object) -> None:
        self.close()


def opener_for(body: bytes):
    return lambda url: Response(body)


def write_dockerfile(root: Path, tool: bp.Tool, text: str) -> None:
    path = root / tool.dockerfile
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


@pytest.mark.parametrize("name", sorted(bp.TOOLS))
def test_every_tool_resolves_from_its_dockerfile(name: str) -> None:
    resolved = bp.resolve(name)
    tool = bp.TOOLS[name]
    assert resolved.dockerfile == tool.dockerfile
    assert resolved.url.startswith("https://"), "scanned downloads use HTTPS"
    assert "{" not in resolved.url, f"{name}'s URL has an unfilled placeholder: {resolved.url}"
    assert resolved.version in resolved.url
    line = (bp.REPO_ROOT / tool.dockerfile).read_text(encoding="utf-8").splitlines()[resolved.line - 1]
    assert f"{tool.pin}=" in line, "the anchor line is the pin's line"


@pytest.mark.parametrize("name", sorted(bp.TOOLS))
def test_the_scanned_download_comes_from_where_the_dockerfile_downloads(name: str) -> None:
    """The URLs are written twice (here and in the Dockerfile); if the Dockerfile moves, this scans the wrong file."""
    url = urllib.parse.urlparse(bp.resolve(name).url)
    # github.com/<owner>/<repo> for releases, otherwise the host
    origin = "/".join([url.netloc, *url.path.split("/")[1:3]]) if url.netloc == "github.com" else url.netloc
    dockerfile = (bp.REPO_ROOT / bp.TOOLS[name].dockerfile).read_text(encoding="utf-8")
    assert origin in dockerfile, f"{bp.TOOLS[name].dockerfile} doesn't download from {origin}"


@pytest.mark.parametrize("name", sorted(bp.TOOLS))
def test_every_tool_uses_a_pin_that_check_versions_knows(name: str) -> None:
    tool = bp.TOOLS[name]
    pins = {(p.dockerfile, p.name) for p in cv.find_pins()}
    assert (tool.dockerfile, tool.pin) in pins, f"{tool.pin} in {tool.dockerfile} is not a pin check_versions finds"
    assert tool.pin in cv.SOURCES


def test_php_scans_the_version_nvd_knows_but_downloads_the_full_one() -> None:
    resolved = bp.resolve("php")
    assert "-" not in resolved.version
    assert f"php-{resolved.version}-" in resolved.url
    assert resolved.cpe.startswith(f"cpe:2.3:a:php:php:{resolved.version}:")


def test_pinned_hash_is_read_lowercase() -> None:
    assert bp.resolve("pandoc").sha256_pin == bp.resolve("pandoc").sha256_pin.lower() != ""


def test_matrix_lists_every_tool() -> None:
    assert bp.matrix() == {"include": [{"tool": name} for name in bp.TOOLS]}


def test_resolve_fails_for_a_pin_check_versions_cannot_find(tmp_path: Path) -> None:
    write_dockerfile(tmp_path, bp.TOOLS["go"], "FROM scratch\n")
    with pytest.raises(LookupError, match="not pinned"):
        bp.resolve("go", tmp_path)


def test_resolve_rejects_a_version_that_is_not_plain(tmp_path: Path) -> None:
    write_dockerfile(tmp_path, bp.TOOLS["go"], "ENV GO_VERSION=1.0;calc\n")
    with pytest.raises(ValueError, match="plain version"):
        bp.resolve("go", tmp_path)


def test_resolve_rejects_a_pin_that_is_not_a_sha256(tmp_path: Path) -> None:
    write_dockerfile(tmp_path, bp.TOOLS["pandoc"], "ARG PANDOC_VERSION=3.14\nARG PANDOC_SHA256=nothex\n")
    with pytest.raises(ValueError, match="not a SHA-256"):
        bp.resolve("pandoc", tmp_path)


def test_read_value_skips_comments_and_names_the_missing_value(tmp_path: Path) -> None:
    dockerfile = tmp_path / "Dockerfile"
    dockerfile.write_text("# FOO_VERSION=1\nENV FOO_VERSION=2\n", encoding="utf-8")
    assert bp.read_value(dockerfile, "FOO_VERSION") == ("2", 2)
    with pytest.raises(LookupError, match="BAR_VERSION"):
        bp.read_value(dockerfile, "BAR_VERSION")


def test_download_returns_the_hash_of_what_it_wrote(tmp_path: Path) -> None:
    body = b"x" * 3_000_000
    target = tmp_path / "file.bin"
    assert bp.download("https://example.invalid/x", target, opener=opener_for(body)) == hashlib.sha256(body).hexdigest()
    assert target.read_bytes() == body


def test_download_retries_a_transient_failure_then_gives_up(tmp_path: Path) -> None:
    calls: list[str] = []

    def failing(url: str):
        calls.append(url)
        raise urllib.error.URLError("boom")

    with pytest.raises(urllib.error.URLError):
        bp.download("https://example.invalid/x", tmp_path / "f", attempts=3, opener=failing, sleep=lambda _: None)
    assert len(calls) == 3


def test_download_succeeds_after_a_retry(tmp_path: Path) -> None:
    attempts = iter([urllib.error.URLError("boom"), Response(b"ok")])

    def flaky(url: str):
        result = next(attempts)
        if isinstance(result, Exception):
            raise result
        return result

    assert bp.download("https://example.invalid/x", tmp_path / "f", opener=flaky, sleep=lambda _: None)


def test_open_url_sends_a_user_agent(monkeypatch: pytest.MonkeyPatch) -> None:
    seen = {}

    def fake_urlopen(request, timeout):
        seen["agent"] = request.get_header("User-agent")
        return Response(b"")

    monkeypatch.setattr(bp.urllib.request, "urlopen", fake_urlopen)
    bp.open_url("https://example.invalid/x").close()
    assert seen["agent"] == "windows-nano-demos-scan"


def test_unpack_returns_the_executables(tmp_path: Path) -> None:
    archive = tmp_path / "a.zip"
    archive.write_bytes(make_zip({"bin/tool.exe": b"MZ\x90", "lib/x.dll": b"MZ", "readme.txt": b"hi"}))
    found = bp.unpack(archive, tmp_path / "out")
    assert sorted(p.name for p in found) == ["tool.exe", "x.dll"]


def test_unpack_rejects_an_archive_without_executables(tmp_path: Path) -> None:
    archive = tmp_path / "a.zip"
    archive.write_bytes(make_zip({"readme.txt": b"hi"}))
    with pytest.raises(ValueError, match="no .exe or .dll"):
        bp.unpack(archive, tmp_path / "out")


def test_unpack_rejects_an_executable_that_is_not_a_pe(tmp_path: Path) -> None:
    archive = tmp_path / "a.zip"
    archive.write_bytes(make_zip({"tool.exe": b"\x00\x00empty"}))
    with pytest.raises(ValueError, match="not a Windows executable"):
        bp.unpack(archive, tmp_path / "out")


def fetch_setup(tmp_path: Path, sha256: str | None) -> tuple[Path, str, bytes]:
    """A repo whose Dockerfile pins pandoc with a hash (sha256 given), or go without one."""
    if sha256:
        write_dockerfile(tmp_path, bp.TOOLS["pandoc"], f"ARG PANDOC_VERSION=3.14\nARG PANDOC_SHA256={sha256}\n")
        return tmp_path, "pandoc", make_zip({"pandoc-3.14/pandoc.exe": b"MZ"})
    write_dockerfile(tmp_path, bp.TOOLS["go"], "ENV GO_VERSION=1.27.5\n")
    return tmp_path, "go", make_zip({"go.exe": b"MZ"})


def test_fetch_verifies_a_pinned_hash_and_unpacks(tmp_path: Path) -> None:
    body = make_zip({"pandoc-3.14/pandoc.exe": b"MZ"})
    root, name, body = fetch_setup(tmp_path / "repo", hashlib.sha256(body).hexdigest())
    result = bp.fetch(name, tmp_path / "out", root, opener=opener_for(body))
    assert result["sha256_verified"] is True
    assert result["line"] == 1
    assert (Path(str(result["path"])) / "pandoc-3.14" / "pandoc.exe").is_file()


def test_fetch_reports_the_hash_when_the_dockerfile_pins_none(tmp_path: Path) -> None:
    root, name, body = fetch_setup(tmp_path / "repo", None)
    result = bp.fetch(name, tmp_path / "out", root, opener=opener_for(body))
    assert result["sha256_verified"] is False
    assert result["sha256"] == hashlib.sha256(body).hexdigest()


def test_fetch_clears_an_earlier_download(tmp_path: Path) -> None:
    root, name, body = fetch_setup(tmp_path / "repo", None)
    (tmp_path / "out" / name).mkdir(parents=True)
    (tmp_path / "out" / name / "stale.txt").write_text("old", encoding="utf-8")
    bp.fetch(name, tmp_path / "out", root, opener=opener_for(body))
    assert not (tmp_path / "out" / name / "stale.txt").exists()


@pytest.mark.parametrize("name", sorted(n for n, t in bp.TOOLS.items() if t.removed))
def test_removed_files_are_the_ones_the_dockerfile_deletes(name: str) -> None:
    """The scan drops these files; if the Dockerfile stops deleting one, the scan would miss what the image ships."""
    tool = bp.TOOLS[name]
    lines = (bp.REPO_ROOT / tool.dockerfile).read_text(encoding="utf-8").splitlines()
    deletes = [line for line in lines if re.search(r"\b(del|rmdir) ", line) and not line.lstrip().startswith("#")]
    for path in tool.removed:
        # The Dockerfile deletes from inside the archive's versioned top folder, so its commands don't name that folder
        windows_path = re.sub(r"^[^/]*\{version\}[^/]*/", "", path).replace("/", "\\")
        whole_name = re.compile(rf"(?<![\w*]){re.escape(windows_path)}(?![\w*\\])")
        assert any(whole_name.search(line) for line in deletes), f"{tool.dockerfile} doesn't delete {windows_path}"


def php_fetch_setup(tmp_path: Path, files: dict[str, bytes]) -> tuple[Path, bytes]:
    root = tmp_path / "repo"
    write_dockerfile(root, bp.TOOLS["php"], "ENV PHP_VERSION=8.5.13 \\\n    PHP_VS_VERSION=17\n")
    return root, make_zip(files)


def test_fetch_drops_the_files_the_dockerfile_deletes(tmp_path: Path) -> None:
    root, body = php_fetch_setup(
        tmp_path,
        {"php.exe": b"MZ", "libpq.dll": b"MZ", "ext/php_pgsql.dll": b"MZ", "ext/php_pdo_pgsql.dll": b"MZ"},
    )
    result = bp.fetch("php", tmp_path / "out", root, opener=opener_for(body))
    files = Path(str(result["path"]))
    assert (files / "php.exe").is_file()
    assert not (files / "libpq.dll").exists()
    assert not (files / "ext" / "php_pgsql.dll").exists()


def test_fetch_drops_folders_and_globs_the_dockerfile_deletes(tmp_path: Path) -> None:
    root = tmp_path / "repo"
    write_dockerfile(root, bp.TOOLS["llvm-mingw"], "ARG LLVM_MINGW_VERSION=20261104\n")
    top = "llvm-mingw-20261104-ucrt-x86_64"
    kept, dropped = f"{top}/bin/clang.exe", f"{top}/bin/libpython3.14.dll"
    body = make_zip({kept: b"MZ", dropped: b"MZ", f"{top}/python/bin/python3.exe": b"MZ"})
    files = Path(str(bp.fetch("llvm-mingw", tmp_path / "out", root, opener=opener_for(body))["path"]))
    assert (files / kept).is_file()
    assert not (files / dropped).exists()
    assert not (files / top / "python").exists()


def test_fetch_fails_when_a_removed_file_is_missing(tmp_path: Path) -> None:
    root, body = php_fetch_setup(tmp_path, {"php.exe": b"MZ"})
    with pytest.raises(ValueError, match="has no libpq.dll"):
        bp.fetch("php", tmp_path / "out", root, opener=opener_for(body))


def test_fetch_fails_on_a_hash_mismatch_and_removes_the_download(tmp_path: Path) -> None:
    root, name, body = fetch_setup(tmp_path / "repo", "0" * 64)
    with pytest.raises(ValueError, match="SHA-256 mismatch"):
        bp.fetch(name, tmp_path / "out", root, opener=opener_for(body))
    assert not (tmp_path / "out" / "pandoc" / "pandoc.zip").exists()


def test_main_prints_the_matrix(capsys: pytest.CaptureFixture[str]) -> None:
    assert bp.main(["matrix"]) == 0
    assert json.loads(capsys.readouterr().out) == bp.matrix()


def test_main_fetch_prints_json(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setattr(bp, "fetch", lambda name, out: {"tool": name, "out": str(out)})
    assert bp.main(["fetch", "go", "--out", str(tmp_path)]) == 0
    assert json.loads(capsys.readouterr().out)["tool"] == "go"


@pytest.mark.parametrize(
    "error", [ValueError("bad"), LookupError("missing"), OSError("disk"), zipfile.BadZipFile("zip")]
)
def test_main_fetch_reports_failures_without_a_traceback(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, capsys: pytest.CaptureFixture[str], error: Exception
) -> None:
    def failing(name: str, out: Path) -> dict:
        raise error

    monkeypatch.setattr(bp, "fetch", failing)
    assert bp.main(["fetch", "go", "--out", str(tmp_path)]) == 1
    assert "error:" in capsys.readouterr().err
