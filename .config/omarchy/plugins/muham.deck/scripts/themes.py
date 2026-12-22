#!/usr/bin/env python3
"""Theme catalogue, thumbnail cache, and apply helper for the muham.deck plugin.

  themes.py list                 print one JSON array of available Omarchy themes
  themes.py thumbs               generate missing preview thumbnails, JSON lines
  themes.py [--dry-run] apply <slug>
                                 apply <slug> via omarchy-theme-set (or log dry-run)

Standard library only; thumbnails use vipsthumbnail (ImageMagick as fallback).
"""
import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

try:
    import tomllib
except ImportError:  # pragma: no cover
    tomllib = None

HOME = Path.home()
USER_THEMES_DIR = HOME / ".config" / "omarchy" / "themes"
STOCK_THEMES_DIR = Path(os.environ.get("OMARCHY_PATH") or "/usr/share/omarchy") / "themes"
CURRENT_THEME_NAME_PATH = HOME / ".local" / "state" / "omarchy" / "current" / "theme.name"
CACHE_DIR = HOME / ".cache" / "muham-deck" / "theme-thumbs"
DRYRUN_LOG = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp") / "muham-deck-theme-dryrun.log"

DYNAMIC_THEME = "caelestia-dynamic"
IMAGE_EXTS = (".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp")
PALETTE_KEYS = ("background", "lighter_background", "accent", "red", "green", "yellow", "blue", "magenta", "cyan")
HEX_COLOR_RE = re.compile(r"^#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?$")
THUMB_W, THUMB_H = 480, 270
WORKERS = 4


def omarchy_bin(name):
    base = os.environ.get("OMARCHY_PATH")
    if base and os.access(os.path.join(base, "bin", name), os.X_OK):
        return os.path.join(base, "bin", name)
    return shutil.which(name) or os.path.join("/usr/share/omarchy/bin", name)


def list_theme_folders():
    """Return sorted theme folder slugs matching `omarchy-theme-list --folders`."""
    cmd = omarchy_bin("omarchy-theme-list")
    try:
        res = subprocess.run([cmd, "--folders"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=10)
        if res.returncode == 0:
            folders = [line.strip() for line in res.stdout.splitlines() if line.strip()]
            if folders:
                return folders
    except (OSError, subprocess.SubprocessError):
        pass

    found = set()
    for root in (USER_THEMES_DIR, STOCK_THEMES_DIR):
        if not root.is_dir():
            continue
        for entry in root.iterdir():
            if entry.is_dir() or entry.is_symlink():
                found.add(entry.name)
    return sorted(found)


def humanize_slug(slug):
    return " ".join(part[:1].upper() + part[1:] for part in slug.split("-") if part)


def theme_dirs_for(slug):
    dirs = []
    for root in (USER_THEMES_DIR, STOCK_THEMES_DIR):
        p = root / slug
        if p.is_dir() or p.is_symlink():
            dirs.append(p)
    return dirs


def find_preview_image(slug):
    """Find preview.* first, then first background image (user overlay ahead of stock)."""
    dirs = theme_dirs_for(slug)
    for d in dirs:
        try:
            entries = sorted(d.iterdir(), key=lambda p: p.name.lower())
        except OSError:
            continue
        for p in entries:
            if p.is_file() and p.stem.lower() == "preview" and p.suffix.lower() in IMAGE_EXTS:
                return p
    for d in dirs:
        bg_dir = d / "backgrounds"
        if not bg_dir.is_dir():
            continue
        try:
            entries = sorted(bg_dir.iterdir(), key=lambda p: p.name.lower())
        except OSError:
            continue
        for p in entries:
            if p.is_file() and p.suffix.lower() in IMAGE_EXTS:
                return p
    return None


def parse_colors_toml(path):
    if not path.is_file():
        return {}
    raw = path.read_text(encoding="utf-8", errors="replace")
    if tomllib is not None:
        try:
            data = tomllib.loads(raw)
            if isinstance(data, dict):
                return data
        except Exception:
            pass
    out = {}
    for line in raw.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        out[k.strip()] = v.split("#", 1)[0].strip().strip("\"'")
    return out


def read_theme_palette(slug):
    """Merge stock then user colors.toml so overlay themes inherit missing keys."""
    merged = {}
    for root in (STOCK_THEMES_DIR, USER_THEMES_DIR):
        merged.update(parse_colors_toml(root / slug / "colors.toml"))
    mode = str(merged.get("mode") or "dark").lower()
    if mode not in ("dark", "light"):
        mode = "dark"
    swatches = []
    for key in PALETTE_KEYS:
        val = str(merged.get(key) or "").strip()
        if HEX_COLOR_RE.match(val):
            swatches.append(val)
    bg = str(merged.get("background") or "")
    accent = str(merged.get("accent") or "")
    fg = str(merged.get("foreground") or "")
    return {
        "mode": mode,
        "bg": bg if HEX_COLOR_RE.match(bg) else "#1e1e2e",
        "accent": accent if HEX_COLOR_RE.match(accent) else "#89b4fa",
        "fg": fg if HEX_COLOR_RE.match(fg) else "#cdd6f4",
        "swatches": swatches,
    }


def thumb_path_for(slug, src):
    key = hashlib.sha1(f"{slug}:{src}".encode()).hexdigest()
    return CACHE_DIR / f"{key}.jpg"


def thumb_ready(src, thumb):
    try:
        st = thumb.stat()
        return st.st_size > 0 and st.st_mtime >= src.stat().st_mtime
    except OSError:
        return False


def current_theme_slug():
    try:
        return CURRENT_THEME_NAME_PATH.read_text(encoding="utf-8").strip()
    except OSError:
        return ""


def build_entries():
    active_slug = current_theme_slug()
    entries = []
    for slug in list_theme_folders():
        preview = find_preview_image(slug)
        palette = read_theme_palette(slug)
        thumb = thumb_path_for(slug, preview) if preview else None
        ready = bool(preview and thumb and thumb_ready(preview, thumb))
        mode_label = "Light" if palette["mode"] == "light" else "Dark"
        subtitle = f"{mode_label} · dynamic" if slug == DYNAMIC_THEME else mode_label
        entries.append({
            "id": slug,
            "slug": slug,
            "name": humanize_slug(slug),
            "subtitle": subtitle,
            "mode": palette["mode"],
            "bg": palette["bg"],
            "accent": palette["accent"],
            "fg": palette["fg"],
            "swatches": palette["swatches"],
            "preview": str(preview) if preview else "",
            "thumb": str(thumb) if thumb else "",
            "thumbReady": ready,
            "active": slug == active_slug,
        })
    return entries


def cmd_list():
    json.dump(build_entries(), sys.stdout, separators=(",", ":"))
    sys.stdout.write("\n")


def render(src, tmp):
    nice = ["nice", "-n", "10"]
    attempts = []
    if shutil.which("vipsthumbnail"):
        attempts.append(nice + ["vipsthumbnail", str(src), "-s", f"{THUMB_W}x{THUMB_H}", "--smartcrop", "centre",
                                "-o", f"{tmp}[Q=84,strip]"])
    if shutil.which("magick"):
        attempts.append(nice + ["magick", str(src) + "[0]", "-thumbnail", f"{THUMB_W}x{THUMB_H}^", "-gravity", "center",
                                "-extent", f"{THUMB_W}x{THUMB_H}", "-quality", "84", "-strip", str(tmp)])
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
        if e["preview"] and e["thumb"] and not e["thumbReady"]:
            todo.append((e["id"], Path(e["preview"]), Path(e["thumb"])))
    lock = threading.Lock()

    def work(item):
        slug, src, thumb = item
        tmp = thumb.with_name(f".{thumb.stem}.{os.getpid()}.{threading.get_ident()}.tmp.jpg")
        try:
            if not render(src, tmp):
                return
            os.replace(tmp, thumb)
        finally:
            tmp.unlink(missing_ok=True)
        with lock:
            sys.stdout.write(json.dumps({"id": slug, "thumb": str(thumb)}) + "\n")
            sys.stdout.flush()

    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        list(pool.map(work, todo))


def cmd_apply(slug, dry_run):
    if not slug or "/" in slug or slug.startswith(".") or slug not in set(list_theme_folders()):
        sys.stderr.write(f"themes.py: unknown theme '{slug}'\n")
        return 1
    argv = [omarchy_bin("omarchy-theme-set"), slug]
    line = shlex.join(argv)
    if dry_run:
        sys.stdout.write(line + "\n")
        try:
            with open(DRYRUN_LOG, "a", encoding="utf-8") as log:
                log.write(f"{int(time.time())} {line}\n")
        except OSError as err:
            sys.stderr.write(f"themes.py: cannot append to {DRYRUN_LOG}: {err}\n")
        return 0
    return subprocess.run(argv, stdin=subprocess.DEVNULL).returncode


def main(argv):
    args = list(argv)
    dry_run = False
    if "--dry-run" in args:
        dry_run = True
        args.remove("--dry-run")
    if not args:
        sys.stderr.write("usage: themes.py [--dry-run] list | thumbs | apply <slug>\n")
        return 2
    cmd, rest = args[0], args[1:]
    try:
        if cmd == "list" and not rest:
            cmd_list()
            return 0
        if cmd == "thumbs" and not rest:
            cmd_thumbs()
            return 0
        if cmd == "apply" and len(rest) == 1:
            return cmd_apply(rest[0], dry_run)
        sys.stderr.write("usage: themes.py [--dry-run] list | thumbs | apply <slug>\n")
        return 2
    except BrokenPipeError:
        return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
