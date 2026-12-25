"""Tests for scripts/pe_imports.py, on small PE files built here."""

from __future__ import annotations

import json
import struct
from pathlib import Path

import pe_imports as pi
import pytest

BASE = 0x400000
RVA = 0x1000
RAW = 0x400


def build_pe(
    normal: dict[str, list[str | int]] | None = None,
    delayed: dict[str, list[str | int]] | None = None,
    *,
    is_64: bool = True,
    delay_uses_rva: bool = True,
    use_lookup: bool = True,
) -> bytes:
    """A PE image with one section that holds the given import tables. Integers are imports by ordinal."""
    body = bytearray()
    entry_size, layout, flag = (8, "<Q", 1 << 63) if is_64 else (4, "<I", 1 << 31)

    def put(chunk: bytes) -> int:
        body.extend(b"\0" * (-len(body) % 8))
        at = RVA + len(body)
        body.extend(chunk)
        return at

    def table(functions: list[str | int]) -> int:
        entries = [flag | f if isinstance(f, int) else put(b"\0\0" + f.encode() + b"\0") for f in functions]
        return put(b"".join(struct.pack(layout, e) for e in entries) + b"\0" * entry_size)

    directories = [(0, 0)] * 16
    if normal:
        rows = b""
        for dll, functions in normal.items():
            names = table(functions)
            rows += struct.pack("<5I", names if use_lookup else 0, 0, 0, put(dll.encode() + b"\0"), names)
        directories[pi.IMPORT_DIRECTORY] = (put(rows + b"\0" * 20), len(rows) + 20)
    if delayed:
        shift = 0 if delay_uses_rva else BASE
        rows = b""
        for dll, functions in delayed.items():
            names = table(functions) + shift
            rows += struct.pack("<8I", int(delay_uses_rva), put(dll.encode() + b"\0") + shift, 0, 0, names, 0, 0, 0)
        directories[pi.DELAY_IMPORT_DIRECTORY] = (put(rows + b"\0" * 32), len(rows) + 32)

    head = 112 if is_64 else 96
    optional = bytearray(head)
    struct.pack_into("<H", optional, 0, 0x20B if is_64 else 0x10B)
    struct.pack_into("<Q" if is_64 else "<I", optional, 24 if is_64 else 28, BASE)
    struct.pack_into("<I", optional, head - 4, 16)
    optional += b"".join(struct.pack("<II", *d) for d in directories)
    dos = b"MZ" + b"\0" * 0x3A + struct.pack("<I", 0x40)
    coff = b"PE\0\0" + struct.pack("<HHIIIHH", 0x8664 if is_64 else 0x14C, 1, 0, 0, 0, len(optional), 0)
    section = struct.pack("<8sIIII16x", b".rdata", len(body), RVA, len(body), RAW)
    return (dos + coff + bytes(optional) + section).ljust(RAW, b"\0") + bytes(body)


@pytest.mark.parametrize("is_64", [True, False], ids=["x64", "x86"])
class TestImports:
    def test_names_and_ordinals(self, is_64: bool) -> None:
        image = pi.parse(build_pe({"USER32.dll": ["MessageBoxW", 7]}, is_64=is_64))
        assert pi.imports(image) == [("user32.dll", False, ["MessageBoxW", "#7"])]

    def test_falls_back_to_the_address_table(self, is_64: bool) -> None:
        image = pi.parse(build_pe({"a.dll": ["f"]}, is_64=is_64, use_lookup=False))
        assert pi.imports(image) == [("a.dll", False, ["f"])]

    def test_delay_imports(self, is_64: bool) -> None:
        image = pi.parse(build_pe({"a.dll": ["f"]}, {"msi.dll": ["g"]}, is_64=is_64))
        assert pi.imports(image) == [("a.dll", False, ["f"]), ("msi.dll", True, ["g"])]


def test_delay_imports_with_virtual_addresses() -> None:
    image = pi.parse(build_pe(delayed={"msi.dll": ["g"]}, is_64=False, delay_uses_rva=False))
    assert pi.imports(image) == [("msi.dll", True, ["g"])]


def test_no_imports() -> None:
    assert pi.imports(pi.parse(build_pe())) == []


def damaged(at: int, value: bytes) -> bytes:
    data = bytearray(build_pe())
    data[at : at + len(value)] = value
    return bytes(data)


@pytest.mark.parametrize(
    ("data", "message"),
    [
        (b"ZZ", "no MZ header"),
        (damaged(0x40, b"NE"), "no PE header"),
        (damaged(0x58, b"\x07\x01"), "unknown optional header"),
        (b"MZ", "unpack_from"),
    ],
    ids=["not-mz", "not-pe", "rom-image", "truncated"],
)
def test_rejects_other_files(data: bytes, message: str) -> None:
    with pytest.raises(pi.NotPE, match=message):
        pi.parse(data)


def test_address_outside_every_section() -> None:
    with pytest.raises(pi.NotPE, match="outside every section"):
        pi.parse(build_pe()).offset(0x999999)


def test_missing_directory_entry_is_empty() -> None:
    assert pi.Image(b"", "x64", True, 0, []).directory(pi.DELAY_IMPORT_DIRECTORY) == 0


@pytest.fixture
def program(tmp_path: Path) -> Path:
    folder = tmp_path / "program"
    (folder / "sub").mkdir(parents=True)
    (folder / "app.bin").write_bytes(build_pe({"own.dll": ["a"], "GDI32.dll": ["b"]}))
    (folder / "sub" / "Own.dll").write_bytes(build_pe(delayed={"msi.dll": ["c"]}))
    (folder / "readme.txt").write_text("text")
    (folder / "old.com").write_bytes(b"MZ")
    (folder / "helper32.exe").write_bytes(build_pe({"user32.dll": ["d"]}, is_64=False))
    return folder


EXPECTED = [
    {"file": "app.bin", "dll": "gdi32.dll", "delay": False, "functions": ["b"]},
    {"file": "sub/Own.dll", "dll": "msi.dll", "delay": True, "functions": ["c"]},
]


def test_scan_leaves_out_the_programs_own_dlls(program: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert pi.scan(program) == EXPECTED
    errors = capsys.readouterr().err
    assert "skipped old.com" in errors
    assert "skipped helper32.exe: built for x86" in errors


def test_scan_for_another_machine(program: Path) -> None:
    assert [row["file"] for row in pi.scan(program, "x86")] == ["helper32.exe"]


def test_main_prints_json(program: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert pi.main([str(program)]) == 0
    assert json.loads(capsys.readouterr().out) == EXPECTED


def test_main_writes_a_file(program: Path, tmp_path: Path) -> None:
    out = tmp_path / "imports.json"
    assert pi.main([str(program), "-o", str(out)]) == 0
    assert json.loads(out.read_text(encoding="utf-8")) == EXPECTED


def test_main_needs_a_folder(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    assert pi.main([str(tmp_path / "missing")]) == 2
    assert "is not a folder" in capsys.readouterr().err
