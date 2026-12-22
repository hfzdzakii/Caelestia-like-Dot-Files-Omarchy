#!/usr/bin/env python3
"""One-shot XDG .desktop application scanner for caelestia.launcher."""

import json
import os
import re
import shlex
import sys
from urllib.parse import quote

FIELD_CODE_RE = re.compile(r"^%[a-zA-Z]$")
MAX_APPS = 600
MAX_STR = 160


def clamp_str(value, limit=MAX_STR):
    text = (value or "").replace("\r", " ").replace("\n", " ").strip()
    return text[:limit]


def parse_exec_args(raw_exec):
    if not raw_exec:
        return []
    try:
        tokens = shlex.split(raw_exec)
    except ValueError:
        tokens = raw_exec.split()

    cleaned = []
    for tok in tokens:
        if FIELD_CODE_RE.match(tok):
            continue
        cleaned.append(tok.replace("%%", "%"))
    return cleaned[:24]


def build_user_icon_index(home):
    state_home = os.environ.get("XDG_STATE_HOME") or os.path.join(home, ".local", "state")
    data_home = os.environ.get("XDG_DATA_HOME") or os.path.join(home, ".local", "share")
    rev_path = os.path.join(state_home, "omarchy", "current", "icons.revision")
    revision = ""
    try:
        with open(rev_path, "r", encoding="utf-8", errors="replace") as fh:
            revision = fh.read().strip()
    except OSError:
        revision = ""

    index = {}
    apps_dir = os.path.join(data_home, "icons", "hicolor", "scalable", "apps")
    if os.path.isdir(apps_dir):
        try:
            for entry in os.listdir(apps_dir):
                if not entry.endswith((".svg", ".png")):
                    continue
                stem = entry[:-4]
                full = os.path.join(apps_dir, entry)
                if os.path.isfile(full):
                    url = "file://" + quote(full, safe="/")
                    if revision:
                        url += "?theme=" + quote(revision, safe="")
                    index[stem] = url
        except OSError:
            pass
    return index


def parse_desktop_file(path, desktop_id, user_icons):
    in_entry = False
    fields = {}

    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            for raw_line in fh:
                line = raw_line.strip()
                if not line or line.startswith("#"):
                    continue
                if line.startswith("[") and line.endswith("]"):
                    if line == "[Desktop Entry]":
                        in_entry = True
                    elif in_entry:
                        break
                    continue
                if not in_entry or "=" not in line:
                    continue
                key, val = line.split("=", 1)
                key = key.strip()
                if key not in fields:
                    fields[key] = val.strip()
    except OSError:
        return None

    if fields.get("Type", "") != "Application":
        return None
    if fields.get("NoDisplay", "").lower() == "true":
        return None
    if fields.get("Hidden", "").lower() == "true":
        return None

    name = clamp_str(fields.get("Name", ""))
    raw_exec = clamp_str(fields.get("Exec", ""), 320)
    if not name or not raw_exec:
        return None

    exec_args = parse_exec_args(raw_exec)
    if not exec_args:
        return None

    generic_name = clamp_str(fields.get("GenericName", ""))
    comment = clamp_str(fields.get("Comment", ""))
    icon = clamp_str(fields.get("Icon", ""), 200)
    if icon and "/" not in icon and icon in user_icons:
        icon = user_icons[icon]
    keywords = clamp_str(fields.get("Keywords", ""), 200)
    terminal = fields.get("Terminal", "").lower() == "true"

    return {
        "desktopId": clamp_str(desktop_id, 180),
        "name": name,
        "genericName": generic_name,
        "comment": comment,
        "icon": icon,
        "exec": raw_exec,
        "execArgs": exec_args,
        "terminal": terminal,
        "keywords": keywords,
    }


def main():
    home = os.path.expanduser("~")
    user_icons = build_user_icon_index(home)
    search_dirs = [
        os.path.join(home, ".local", "share", "applications"),
        "/usr/share/applications",
    ]

    seen_ids = set()
    apps = []

    for directory in search_dirs:
        if not os.path.isdir(directory):
            continue
        try:
            entries = sorted(os.listdir(directory))
        except OSError:
            continue

        for filename in entries:
            if not filename.endswith(".desktop"):
                continue
            desktop_id = filename[:-8]
            if not desktop_id or desktop_id in seen_ids:
                continue
            full_path = os.path.join(directory, filename)
            if not os.path.isfile(full_path):
                continue

            # Remember user override even if NoDisplay=true so system copy stays hidden
            seen_ids.add(desktop_id)
            parsed = parse_desktop_file(full_path, desktop_id, user_icons)
            if parsed is not None:
                apps.append(parsed)
                if len(apps) >= MAX_APPS:
                    break
        if len(apps) >= MAX_APPS:
            break

    apps.sort(key=lambda item: (item["name"].lower(), item["desktopId"].lower()))
    sys.stdout.write(json.dumps(apps, ensure_ascii=False))


if __name__ == "__main__":
    main()
