#!/usr/bin/env python3
"""Writes index.json, the list the soundboard's "Get Plugins" page reads.

Run it after every change in plugins/ and commit the result: the soundboard refuses a plugin
whose SHA-256 doesn't match the index. `--check` only reports whether index.json is current.
"""
import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def const(src, name, default=None):
    m = re.search(rf"^const {name}\s*=\s*(.+?);\s*(?://.*)?$", src, re.M)
    if not m:
        if default is None:
            raise ValueError(f"no `const {name}`")
        return default
    return json.loads(m[1])  # plain strings and lists of strings are valid JSON


def entry(path):
    if not re.fullmatch(r"[a-z0-9_]{1,40}", path.stem):
        raise ValueError("file names may only use a-z, 0-9 and _ (at most 40)")
    data = path.read_bytes()
    src = data.decode("utf-8")
    e = {
        "id": path.stem,
        "name": const(src, "NAME"),
        "description": const(src, "DESCRIPTION"),
        "version": const(src, "VERSION"),
        "authors": const(src, "AUTHORS"),
        "permissions": const(src, "PERMISSIONS", []),
        "size": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
    }
    if not e["authors"]:
        raise ValueError("AUTHORS is empty")
    return e


def main():
    entries = []
    for p in sorted((ROOT / "plugins").glob("*.rhai")):
        try:
            entries.append(entry(p))
        except ValueError as err:
            sys.exit(f"{p.name}: {err}")
    text = json.dumps({"format": 1, "plugins": entries}, indent=2, ensure_ascii=False) + "\n"
    out = ROOT / "index.json"
    if "--check" in sys.argv[1:]:
        if not out.exists() or out.read_text("utf-8") != text:
            sys.exit("index.json is out of date: run python3 make_index.py")
        print("index.json is current")
        return
    out.write_text(text, "utf-8")
    print(f"index.json: {len(entries)} plugin(s)")


if __name__ == "__main__":
    main()
