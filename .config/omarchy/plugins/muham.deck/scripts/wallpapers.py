#!/usr/bin/env python3
"""Wallpaper catalogue + thumbnail generator for the muham.deck plugin.

  wallpapers.py list    print one JSON array of wallpaper entries (no thumbnail work)
  wallpapers.py thumbs  generate every missing thumbnail, one JSON line per finished thumb

Standard library only; thumbnails are made by vipsthumbnail (ImageMagick as fallback).
"""
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import threading
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HOME = Path.home()
CACHE_DIR = HOME / ".cache" / "muham-deck" / "thumbs"
STATE_DIR = HOME / ".local" / "state" / "omarchy" / "current"
DYNAMIC_THEME = "caelestia-dynamic"
DYNAMIC_SOURCE = HOME / ".config" / "omarchy" / "themes" / DYNAMIC_THEME / ".source-wallpaper"

USER_DIR = HOME / "Wallpapers"
THEME_ROOTS = [Path("/usr/share/omarchy/themes"), HOME / ".config" / "omarchy" / "themes"]
EXTS = {".jpg", ".jpeg", ".png", ".webp"}

THUMB_W, THUMB_H = 480, 270
WORKERS = 4

# Resolution-variant suffix at the end of a stem: -4k, _8k, -1080p, -3840x2160, @2x.
# A bare number ("wallpaper-2024", "night-5") is deliberately not a variant.
VARIANT_RE = re.compile(r"(?:[-_ ](\d{1,2}k|\d{3,4}p|\d{3,4}x\d{3,4})|@\d+x)$", re.IGNORECASE)
PREFERRED = ["4k", "", "6k", "2k", "8k"]  # "" = unsuffixed file


def split_variant(stem):
    m = VARIANT_RE.search(stem)
    if not m:
        return stem, ""
    return stem[: m.start()], m.group(0).lstrip("-_ ").lower()


def rank(variant):
    return PREFERRED.index(variant) if variant in PREFERRED else len(PREFERRED)


def natural_key(s):
    return [int(t) if t.isdigit() else t for t in re.split(r"(\d+)", s.lower())]


def humanize(base):
    name = re.sub(r"^\d+[-_ ]+", "", base)  # ordering prefix: "01-foo" -> "foo"
    name = re.sub(r"[-_]+", " ", name).strip() or base
    name = " ".join(w[:1].upper() + w[1:] for w in name.split())
    return name if len(name) <= 32 else name[:31].rstrip() + "…"


def image_files(root, recursive):
    if not root.is_dir():
        return
    if recursive:
        for dirpath, dirnames, filenames in os.walk(root, followlinks=True):
            dirnames.sort()
            for fn in sorted(filenames):
                if os.path.splitext(fn)[1].lower() in EXTS:
                    yield Path(dirpath) / fn
    else:
        for fn in sorted(os.listdir(root)):
            p = root / fn
            if os.path.splitext(fn)[1].lower() in EXTS and p.is_file():
                yield p


def sources():
    """Yield (group, subtitle, file) for every candidate image."""
    for p in image_files(USER_DIR, True):
        rel = p.parent.relative_to(USER_DIR)
        yield "wallpapers", "" if str(rel) == "." else str(rel), p
    seen = set()
    for root in THEME_ROOTS:
        if not root.is_dir():
            continue
        for theme in sorted(os.listdir(root)):
            if theme == DYNAMIC_THEME:  # holds a copy of the applied wallpaper, not a source
                continue
            for p in image_files(root / theme / "backgrounds", False):
                if (theme, p.name) in seen:
                    continue
                seen.add((theme, p.name))
                yield "theme:" + theme, theme, p


def make_id(path):
    return hashlib.sha1(str(path).encode()).hexdigest()


def family_of(path):
    base, _ = split_variant(path.stem)
    return str(path.parent), base.lower()


def build_entries():
    families = {}
    for group, subtitle, p in sources():
        base, variant = split_variant(p.stem)
        key = (group, str(p.parent), base.lower())
        fam = families.setdefault(key, {"group": group, "subtitle": subtitle, "base": base, "members": []})
        fam["members"].append((rank(variant), p.name.lower(), p))

    entries = []
    for fam in families.values():
        fam["members"].sort(key=lambda m: (m[0], m[1]))
        best = fam["members"][0][2]
        entries.append({
            "group": fam["group"],
            "subtitle": fam["subtitle"],
            "name": humanize(fam["base"]),
            "path": best,
            "members": {m[2] for m in fam["members"]},
            "sortkey": natural_key(best.name),
        })
    entries.sort(key=lambda e: (e["group"] != "wallpapers", e["group"], natural_key(str(e["path"].parent)), e["sortkey"]))
    return entries


def current_candidates():
    """Paths that may identify the applied wallpaper, best guess first."""
    cands = []
    try:
        theme = (STATE_DIR / "theme.name").read_text().strip()
    except OSError:
        theme = ""
    if theme == DYNAMIC_THEME:
        try:
            rec = DYNAMIC_SOURCE.read_text().strip()
            if rec:
                cands.append(Path(rec))
        except OSError:
            pass
    try:
        cands.append(Path(os.path.realpath(STATE_DIR / "background")))
    except OSError:
        pass
    return theme, cands


def find_active(entries):
    theme, cands = current_candidates()
    for cand in cands:
        fam = family_of(cand)
        for i, e in enumerate(entries):
            if cand in e["members"] or family_of(e["path"]) == fam:
                return i
    # Applied by a stock theme: its backgrounds are a copy, so match by name inside that theme.
    if theme and theme != DYNAMIC_THEME:
        for cand in cands:
            base = split_variant(cand.stem)[0].lower()
            for i, e in enumerate(entries):
                if e["group"] == "theme:" + theme and split_variant(e["path"].stem)[0].lower() == base:
                    return i
    return -1


def thumb_path(path):
    return CACHE_DIR / (make_id(path) + ".jpg")


def thumb_ready(src, thumb):
    try:
        st = thumb.stat()
        return st.st_size > 0 and st.st_mtime >= src.stat().st_mtime
    except OSError:
        return False


def cmd_list():
    entries = build_entries()
    active = find_active(entries)
    out = []
    for i, e in enumerate(entries):
        thumb = thumb_path(e["path"])
        out.append({
            "id": make_id(e["path"]),
            "name": e["name"],
            "subtitle": e["subtitle"],
            "path": str(e["path"]),
            "thumb": str(thumb),
            "thumbReady": thumb_ready(e["path"], thumb),
            "group": e["group"],
            "active": i == active,
        })
    json.dump(out, sys.stdout, separators=(",", ":"))
    sys.stdout.write("\n")


def render(src, tmp):
    """Cover-crop src to THUMB_WxTHUMB_H jpeg at tmp. Returns True on success."""
    nice = ["nice", "-n", "10"]
    attempts = []
    if shutil.which("vipsthumbnail"):
        attempts.append(nice + ["vipsthumbnail", str(src), "-s", f"{THUMB_W}x{THUMB_H}", "--smartcrop", "centre",
                                "-o", f"{tmp}[Q=82,strip]"])
    if shutil.which("magick"):
        attempts.append(nice + ["magick", str(src) + "[0]", "-thumbnail", f"{THUMB_W}x{THUMB_H}^", "-gravity", "center",
                                "-extent", f"{THUMB_W}x{THUMB_H}", "-quality", "82", "-strip", str(tmp)])
    for argv in attempts:
        try:
            r = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
        except (OSError, subprocess.SubprocessError):
            continue
        if r.returncode == 0 and tmp.exists() and tmp.stat().st_size > 0:
            return True
        tmp.unlink(missing_ok=True)
    return False


def cmd_thumbs():
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    todo = []
    for e in build_entries():
        thumb = thumb_path(e["path"])
        if not thumb_ready(e["path"], thumb):
            todo.append((e["path"], thumb))
    lock = threading.Lock()

    def work(item):
        src, thumb = item
        tmp = thumb.with_name(f".{thumb.stem}.{os.getpid()}.{threading.get_ident()}.tmp.jpg")
        try:
            if not render(src, tmp):
                return
            os.replace(tmp, thumb)
        finally:
            tmp.unlink(missing_ok=True)
        with lock:
            sys.stdout.write(json.dumps({"id": thumb.stem, "thumb": str(thumb)}) + "\n")
            sys.stdout.flush()

    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        list(pool.map(work, todo))


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("list", "thumbs"):
        sys.stderr.write("usage: wallpapers.py list|thumbs\n")
        return 2
    try:
        {"list": cmd_list, "thumbs": cmd_thumbs}[sys.argv[1]]()
    except BrokenPipeError:
        return 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
