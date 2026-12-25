"""Write a clang VFS overlay that makes the MSVC and SDK header folders case-insensitive.

usage: vfs_overlay.py <output> <folder>...
"""

import json
import os
import sys


def node(folder: str, name: str) -> dict:
    contents = [
        node(e.path, e.name)
        if e.is_dir()
        else {"type": "file", "name": e.name, "external-contents": os.path.realpath(e.path)}
        for e in sorted(os.scandir(folder), key=lambda e: e.name)
    ]
    return {"type": "directory", "name": name, "contents": contents}


overlay = {
    "version": 0,
    "case-sensitive": "false",
    "use-external-names": "false",
    "roots": [node(folder, folder) for folder in sys.argv[2:]],
}
with open(sys.argv[1], "w", encoding="utf-8") as output:
    json.dump(overlay, output)
