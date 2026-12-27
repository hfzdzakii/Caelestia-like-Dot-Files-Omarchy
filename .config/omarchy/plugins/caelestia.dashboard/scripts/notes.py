#!/usr/bin/env python3
"""Notes tab: plain Markdown files in one folder.

  notes.py list                [{"name", "modified", "preview"}], newest first
  notes.py new                 create an empty note, print its name
  notes.py rename OLD NEW      print the name it got (illegal characters go, clashes get a number)
  notes.py trash NAME          move to the desktop trash

NAME is the file name without ".md". The folder is $CAELESTIA_NOTES_DIR or ~/Documents/Notes.
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

FOLDER = Path(os.environ.get("CAELESTIA_NOTES_DIR") or Path.home() / "Documents/Notes")


def path_of(name):
    if not name or "/" in name or name.startswith("."):
        sys.exit(f"notes.py: bad name: {name!r}")
    return FOLDER / f"{name}.md"


def clean(name):
    """A file name that Obsidian and every filesystem accept."""
    name = re.sub(r'[\\/:*?"<>|#^\[\]\x00-\x1f]', " ", name)
    return re.sub(r"\s+", " ", name).strip(" .")[:80].strip() or "Untitled"


def free_name(wanted, keep=None):
    name, number = wanted, 2
    while name != keep and path_of(name).exists():
        name, number = f"{wanted} {number}", number + 1
    return name


def preview(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            for line in handle.read(2000).splitlines():
                text = re.sub(r"^[#>\-*\s]+|[*_`]", "", line).strip()
                if text:
                    return text[:120]
    except OSError:
        pass
    return ""


def listing():
    notes = []
    if FOLDER.is_dir():
        for path in FOLDER.glob("*.md"):
            if path.is_file() and not path.name.startswith("."):
                notes.append({"name": path.stem, "modified": int(path.stat().st_mtime * 1000), "preview": preview(path)})
    return sorted(notes, key=lambda note: -note["modified"])


def main(args):
    if args == ["list"]:
        print(json.dumps(listing()))
    elif args == ["new"]:
        FOLDER.mkdir(parents=True, exist_ok=True)
        name = free_name("Untitled")
        path_of(name).touch(exist_ok=False)
        print(name)
    elif len(args) == 3 and args[0] == "rename":
        old, name = args[1], free_name(clean(args[2]), keep=args[1])
        if name != old:
            path_of(old).rename(path_of(name))
        print(name)
    elif len(args) == 2 and args[0] == "trash":
        subprocess.run(["gio", "trash", "--", str(path_of(args[1]))], check=True)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
