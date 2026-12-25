"""List what the PE files (.exe, .dll, .bin, ...) in a folder import from outside that folder, as JSON.

Nano Server lacks many system DLLs and functions, and a missing load-time import stops a program before it runs.
Feed the output to scripts/Test-NanoImport.ps1, which asks a Nano Server container to resolve each one.

    uv run python scripts/pe_imports.py <folder> [-o imports.json]
"""

from __future__ import annotations

import argparse
import json
import struct
import sys
from dataclasses import dataclass, field
from pathlib import Path

IMPORT_DIRECTORY = 1
DELAY_IMPORT_DIRECTORY = 13
MACHINES = {0x14C: "x86", 0x8664: "x64", 0xAA64: "arm64"}


class NotPE(ValueError):
    """The bytes aren't a 32-bit or 64-bit PE image."""


@dataclass
class Image:
    """The parts of a PE image needed to walk its import tables."""

    data: bytes
    machine: str
    is_64: bool
    image_base: int
    directories: list[tuple[int, int]]
    sections: list[tuple[int, int, int]] = field(default_factory=list)  # (virtual address, size, file offset)

    def offset(self, rva: int) -> int:
        for address, size, raw in self.sections:
            if address <= rva < address + size:
                return rva - address + raw
        raise NotPE(f"RVA {rva:#x} is outside every section")

    def text(self, rva: int) -> str:
        start = self.offset(rva)
        return self.data[start : self.data.index(b"\0", start)].decode("ascii", "replace")

    def directory(self, index: int) -> int:
        return self.directories[index][0] if index < len(self.directories) else 0


def parse(data: bytes) -> Image:
    try:
        if data[:2] != b"MZ":
            raise NotPE("no MZ header")
        pe = struct.unpack_from("<I", data, 0x3C)[0]
        if data[pe : pe + 4] != b"PE\0\0":
            raise NotPE("no PE header")
        machine, section_count, optional_size = struct.unpack_from("<HH12xH", data, pe + 4)
        optional = pe + 24
        magic = struct.unpack_from("<H", data, optional)[0]
        if magic not in (0x10B, 0x20B):
            raise NotPE(f"unknown optional header {magic:#x}")
        is_64 = magic == 0x20B
        image_base = struct.unpack_from("<Q" if is_64 else "<I", data, optional + (24 if is_64 else 28))[0]
        count_at = optional + (108 if is_64 else 92)
        count = struct.unpack_from("<I", data, count_at)[0]
        directories = [struct.unpack_from("<II", data, count_at + 4 + 8 * i) for i in range(count)]
        sections = []
        for i in range(section_count):
            virtual_size, address, raw_size, raw = struct.unpack_from(
                "<IIII", data, optional + optional_size + 40 * i + 8
            )
            sections.append((address, max(virtual_size, raw_size), raw))
    except struct.error as error:
        raise NotPE(str(error)) from error
    return Image(data, MACHINES.get(machine, hex(machine)), is_64, image_base, directories, sections)


def _functions(image: Image, table: int) -> list[str]:
    """The names in an import name table; imports by ordinal are written `#<ordinal>`."""
    size, layout, by_ordinal = (8, "<Q", 1 << 63) if image.is_64 else (4, "<I", 1 << 31)
    names = []
    at = image.offset(table)
    while entry := struct.unpack_from(layout, image.data, at)[0]:
        names.append(f"#{entry & 0xFFFF}" if entry & by_ordinal else image.text((entry & 0x7FFFFFFF) + 2))
        at += size
    return names


def imports(image: Image) -> list[tuple[str, bool, list[str]]]:
    """(DLL name in lower case, whether it's delay-loaded, functions) for every DLL the image imports."""
    found = []
    if start := image.directory(IMPORT_DIRECTORY):
        at = image.offset(start)
        while True:
            lookup, _, _, name, address = struct.unpack_from("<5I", image.data, at)
            if not name:
                break
            found.append((image.text(name).lower(), False, _functions(image, lookup or address)))
            at += 20
    if start := image.directory(DELAY_IMPORT_DIRECTORY):
        at = image.offset(start)
        while True:
            attributes, name, _, _, lookup = struct.unpack_from("<5I", image.data, at)
            if not name:
                break
            # Bit 0 clear means an old linker wrote virtual addresses, not RVAs
            base = 0 if attributes & 1 else image.image_base
            found.append((image.text(name - base).lower(), True, _functions(image, lookup - base)))
            at += 32
    return found


def scan(folder: Path, machine: str = "x64") -> list[dict]:
    """One row for each external DLL a file for this machine imports. The folder's own DLLs aren't external."""
    images = {}
    for path in sorted(p for p in folder.rglob("*") if p.is_file()):
        with path.open("rb") as stream:
            if stream.read(2) != b"MZ":
                continue
        try:
            image = parse(path.read_bytes())
            if image.machine != machine:
                raise NotPE(f"built for {image.machine}")
            images[path] = image
        except NotPE as error:
            print(f"skipped {path.relative_to(folder).as_posix()}: {error}", file=sys.stderr)
    own = {path.name.lower() for path in images}
    return [
        {"file": path.relative_to(folder).as_posix(), "dll": dll, "delay": delay, "functions": functions}
        for path, image in images.items()
        for dll, delay, functions in imports(image)
        if dll not in own
    ]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("folder", type=Path)
    parser.add_argument("-o", "--output", type=Path, help="write the JSON here instead of to standard output")
    parser.add_argument("--machine", default="x64", choices=MACHINES.values(), help="default: x64")
    options = parser.parse_args(argv)
    if not options.folder.is_dir():
        print(f"{options.folder} is not a folder", file=sys.stderr)
        return 2
    text = json.dumps(scan(options.folder, options.machine), indent=1) + "\n"
    if options.output:
        options.output.write_text(text, encoding="utf-8", newline="\n")
    else:
        print(text, end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
