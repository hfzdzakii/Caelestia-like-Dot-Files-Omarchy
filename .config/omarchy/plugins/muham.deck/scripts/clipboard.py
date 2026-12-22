#!/usr/bin/env python3
"""Clipboard data layer for the muham.deck plugin (clipboard mode).

  clipboard.py list              print the display list as JSON
  clipboard.py delete <key>      remove one entry everywhere, print the new list
  clipboard.py pin <key>         toggle the pin of one entry, print the new list
  clipboard.py clear             remove every unpinned entry, print the new list
  clipboard.py paste <key>       copy the entry and press Shift+Insert
  clipboard.py --dry-run <cmd>   mutations still run, paste only prints its command

The Omarchy clipboard plugin (omarchy.clipboard) owns the wl-paste watchers and is
the only writer of clipboard-history.json. It keeps its history in memory, never
re-reads the file and has no delete/clear IPC, so this helper keeps an overlay:

  ~/.local/state/omarchy/deck-clipboard.json   (0600, atomic writes)
    pins    full copies of pinned entries, newest pin first
    hidden  keys of deleted/cleared entries, kept invisible even when the plugin
            writes its stale in-memory copy back into the history file
  ~/.local/state/omarchy/deck-clipboard/pins/  copies of pinned images, so that
                                               sweep.sh never removes them

Delete and clear also rewrite clipboard-history.json without the entries and unlink
their image files (same flock on clipboard-images/.lock as capture.sh).

Test switches: DECK_CLIPBOARD_DIR points everything (history, images, overlay, pins)
at another directory; DECK_CLIPBOARD_HISTORY points only the history file elsewhere.
Standard library only.
"""
import contextlib
import fcntl
import hashlib
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HOME = Path.home()
DEFAULT_STATE_DIR = HOME / ".local" / "state" / "omarchy"
STATE_DIR = Path(os.environ.get("DECK_CLIPBOARD_DIR") or DEFAULT_STATE_DIR)
HISTORY_PATH = Path(os.environ.get("DECK_CLIPBOARD_HISTORY") or STATE_DIR / "clipboard-history.json")
# Same location logic as Clipboard.qml: images follow XDG_STATE_HOME, the history file does not.
if os.environ.get("DECK_CLIPBOARD_DIR"):
    IMAGE_DIR = STATE_DIR / "clipboard-images"
else:
    IMAGE_DIR = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local" / "state") / "omarchy" / "clipboard-images"
OVERLAY_PATH = STATE_DIR / "deck-clipboard.json"
PINS_DIR = STATE_DIR / "deck-clipboard" / "pins"
DRYRUN_LOG = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp") / "muham-deck-clipboard-dryrun.log"

# Same prefix limit as ClipboardHistory.js `displayTextLimit`.
DISPLAY_TEXT_LIMIT = 8192
HIDDEN_LIMIT = 3000
HIDDEN_MAX_AGE = 90 * 24 * 3600
PASTE_DELAY = 0.15  # same as omarchy-clipboard-paste-text / -file

# The paste scripts read the real history file by index, so the index route is only
# valid while this helper reads that very same file.
USING_REAL_HISTORY = HISTORY_PATH == DEFAULT_STATE_DIR / "clipboard-history.json"


class DeckClipboardError(Exception):
    pass


# --------------------------------------------------------------------- entries


def normalize_entry(value):
    """Python port of ClipboardHistory.normalizeEntry."""
    if isinstance(value, str):
        return {"type": "text", "text": value} if value.strip() else None
    if not isinstance(value, dict):
        return None
    kind = str(value.get("type") or value.get("kind") or "")
    if kind == "text":
        text = value.get("text") or ""
        text = text if isinstance(text, str) else str(text)
        return {"type": "text", "text": text} if text.strip() else None
    if kind == "image":
        path = str(value.get("path") or "")
        if not path:
            return None
        entry = {"type": "image", "path": path, "mime": str(value.get("mime") or "image/png")}
        if value.get("capturedAt") is not None:
            entry["capturedAt"] = str(value["capturedAt"])
        inode = value.get("inode")
        if inode is not None and str(inode).isdigit():
            entry["inode"] = str(inode)
        gen = value.get("gen")
        if gen is not None and str(gen).isdigit():
            entry["gen"] = int(gen)
        return entry
    return None


def entry_key(entry):
    """Stable id of an entry: text by content hash, image by its content-hash file name."""
    if entry["type"] == "image":
        return "i:" + os.path.basename(entry["path"])
    return "t:" + hashlib.sha256(entry["text"].encode("utf-8", "surrogatepass")).hexdigest()


def capped_text(text):
    """Python port of ClipboardHistory.cappedEntry: cut on a line break."""
    if len(text) <= DISPLAY_TEXT_LIMIT:
        return text
    cut = text.rfind("\n", 0, DISPLAY_TEXT_LIMIT + 1)
    return text[: cut if cut > 0 else DISPLAY_TEXT_LIMIT]


# ----------------------------------------------------------------------- files


def dump_json(obj, indent=None):
    kwargs = {"indent": indent} if indent else {"separators": (",", ":")}
    text = json.dumps(obj, ensure_ascii=False, **kwargs)
    try:
        text.encode("utf-8")
    except UnicodeEncodeError:  # lone surrogates from a \ud800 escape
        text = json.dumps(obj, ensure_ascii=True, **kwargs)
    return text


def atomic_write(path, text):
    """Write 0600 to a temp file next to `path`, fsync, rename over it."""
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix="." + path.name + ".", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except BaseException:
        with contextlib.suppress(OSError):
            os.unlink(tmp)
        raise


def read_history(strict):
    """Raw history array (newest first). A missing file is empty; a corrupt one is
    an error when `strict` (never overwrite what cannot be read), else empty."""
    try:
        with open(HISTORY_PATH, "r", encoding="utf-8") as handle:
            data = json.load(handle)
    except FileNotFoundError:
        return []
    except (OSError, ValueError) as err:
        if strict:
            raise DeckClipboardError(f"cannot read {HISTORY_PATH}: {err}")
        sys.stderr.write(f"clipboard.py: cannot read {HISTORY_PATH}: {err}\n")
        return []
    if not isinstance(data, list):
        if strict:
            raise DeckClipboardError(f"{HISTORY_PATH} is not a JSON array")
        return []
    return data


def write_history(raw):
    atomic_write(HISTORY_PATH, dump_json(raw, indent=2) + "\n")


def read_overlay():
    overlay = {"pins": [], "hidden": {}}
    try:
        with open(OVERLAY_PATH, "r", encoding="utf-8") as handle:
            data = json.load(handle)
    except FileNotFoundError:
        return overlay
    except (OSError, ValueError) as err:
        sys.stderr.write(f"clipboard.py: ignoring unreadable overlay {OVERLAY_PATH}: {err}\n")
        return overlay
    if not isinstance(data, dict):
        return overlay
    for pin in data.get("pins") if isinstance(data.get("pins"), list) else []:
        entry = normalize_entry(pin) if isinstance(pin, dict) else None
        if not entry:
            continue
        entry["key"] = str(pin.get("key") or entry_key(entry))
        entry["pinnedAt"] = pin.get("pinnedAt") if isinstance(pin.get("pinnedAt"), (int, float)) else 0
        if isinstance(pin.get("origPath"), str):
            entry["origPath"] = pin["origPath"]
        overlay["pins"].append(entry)
    hidden = data.get("hidden")
    if isinstance(hidden, dict):
        for key, meta in hidden.items():
            meta = meta if isinstance(meta, dict) else {}
            gen = meta.get("gen")
            overlay["hidden"][str(key)] = {
                "at": meta.get("at") if isinstance(meta.get("at"), (int, float)) else 0,
                "gen": gen if isinstance(gen, int) and not isinstance(gen, bool) else None,
            }
    return overlay


def write_overlay(overlay):
    hidden = overlay["hidden"]
    now = time.time()
    for key in [k for k, v in hidden.items() if v["at"] and now - v["at"] > HIDDEN_MAX_AGE]:
        del hidden[key]
    if len(hidden) > HIDDEN_LIMIT:
        for key, _ in sorted(hidden.items(), key=lambda kv: kv[1]["at"])[: len(hidden) - HIDDEN_LIMIT]:
            del hidden[key]
    atomic_write(OVERLAY_PATH, dump_json({"version": 1, "pins": overlay["pins"], "hidden": hidden}, indent=2) + "\n")


@contextlib.contextmanager
def image_lock():
    """Serialise with capture.sh, which takes flock on the same file around every
    image write."""
    os.makedirs(IMAGE_DIR, mode=0o700, exist_ok=True)
    fd = os.open(IMAGE_DIR / ".lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def remove_image_files(removed, remaining_paths):
    """Unlink the image files of removed entries that nothing references any more.
    Like Clipboard.qml pruneRemovedImages the recorded inode must still match, so a
    freshly re-captured copy of the same image is never deleted."""
    prefix = str(IMAGE_DIR).rstrip("/") + "/"
    done = set()
    for entry in removed:
        if entry["type"] != "image":
            continue
        path = entry["path"]
        if path in done or path in remaining_paths:
            continue
        done.add(path)
        name = path[len(prefix):] if path.startswith(prefix) else ""
        if not name or "/" in name or name in (".", ".."):
            continue
        inode = entry.get("inode")
        if not inode:
            continue  # legacy entry: sweep.sh collects it on the next shell start
        try:
            st = os.lstat(path)
            if os.path.islink(path) or not os.path.isfile(path) or str(st.st_ino) != inode:
                continue
            os.unlink(path)
        except OSError:
            pass


def remove_pin_file(pin):
    """Delete the private copy of a pinned image (only ever inside PINS_DIR)."""
    if pin["type"] != "image":
        return
    path = Path(pin["path"])
    if path.parent == PINS_DIR:
        with contextlib.suppress(OSError):
            path.unlink()


# ------------------------------------------------------------------- list/rows


def revive_hidden(raw, overlay):
    """Un-hide entries that were really copied again. A stale write-back by the
    plugin leaves them at their old, lower position; a fresh copy is at index 0 (and
    an image also carries a higher `gen`). Returns True when the overlay changed."""
    changed = False
    for index, item in enumerate(raw):
        entry = normalize_entry(item)
        if not entry:
            continue
        key = entry_key(entry)
        meta = overlay["hidden"].get(key)
        if meta is None:
            continue
        gen = entry.get("gen")
        if meta["gen"] is not None and gen is not None:
            fresh = gen > meta["gen"]
        else:
            fresh = index == 0
        if fresh:
            del overlay["hidden"][key]
            changed = True
    return changed


def build_rows(raw, overlay):
    pins = overlay["pins"]
    hidden = overlay["hidden"]
    pin_keys = {pin["key"] for pin in pins}
    history = {}
    for item in raw:
        entry = normalize_entry(item)
        if entry:
            history.setdefault(entry_key(entry), entry)

    def row_of(entry, key, pinned):
        row = {"key": key, "pinned": pinned, "type": entry["type"]}
        if entry["type"] == "text":
            row["text"] = capped_text(entry["text"])
            row["length"] = len(entry["text"])
            row["lines"] = entry["text"].count("\n") + 1
        else:
            row["path"] = entry["path"]
            row["mime"] = entry.get("mime", "image/png")
            if entry.get("capturedAt"):
                row["capturedAt"] = entry["capturedAt"]
            if entry.get("gen") is not None:
                row["gen"] = entry["gen"]
        return row

    # Pinned entries sit on the left, ordered from oldest-pinned (far left) to newest-pinned.
    ordered_pins = sorted(reversed(pins), key=lambda p: float(p.get("pinnedAt") or 0))
    rows = []
    for pin in ordered_pins:
        merged = dict(pin)
        live = history.get(pin["key"])
        if live and live["type"] == "image" and live.get("capturedAt"):
            merged["capturedAt"] = live["capturedAt"]
        rows.append(row_of(merged, pin["key"], True))
    seen = set(pin_keys)
    for item in raw:
        entry = normalize_entry(item)
        if not entry:
            continue
        key = entry_key(entry)
        if key in seen or key in hidden:
            continue
        seen.add(key)
        rows.append(row_of(entry, key, False))
    return rows


def print_list():
    raw = read_history(strict=False)
    overlay = read_overlay()
    if revive_hidden(raw, overlay):
        with image_lock():
            fresh = read_overlay()
            if revive_hidden(read_history(strict=False), fresh):
                write_overlay(fresh)
        overlay = fresh
    rows = build_rows(raw, overlay)
    # ASCII-only on stdout: independent of the locale the shell starts us with.
    sys.stdout.write(json.dumps({"entries": rows, "pinned": len(overlay["pins"]), "hidden": len(overlay["hidden"])},
                                ensure_ascii=True, separators=(",", ":")) + "\n")


# ------------------------------------------------------------------- mutations


def hide(overlay, entry):
    overlay["hidden"][entry_key(entry)] = {"at": int(time.time()), "gen": entry.get("gen")}


def cmd_delete(key):
    with image_lock():
        raw = read_history(strict=True)
        overlay = read_overlay()
        found = False

        for pin in [p for p in overlay["pins"] if p["key"] == key]:
            found = True
            overlay["pins"].remove(pin)
            remove_pin_file(pin)
            hide(overlay, pin)

        kept, removed = [], []
        for item in raw:
            entry = normalize_entry(item)
            if entry and entry_key(entry) == key:
                removed.append(entry)
            else:
                kept.append(item)
        for entry in removed:
            found = True
            hide(overlay, entry)

        if not found:
            sys.stderr.write(f"clipboard.py: delete: no entry with key {key}\n")
            return
        write_overlay(overlay)
        if removed:
            write_history(kept)
            remaining = {e["path"] for e in map(normalize_entry, kept) if e and e["type"] == "image"}
            remove_image_files(removed, remaining)


def cmd_pin(key):
    with image_lock():
        raw = read_history(strict=True)
        overlay = read_overlay()

        existing = [p for p in overlay["pins"] if p["key"] == key]
        if existing:
            for pin in existing:
                overlay["pins"].remove(pin)
                remove_pin_file(pin)
            write_overlay(overlay)
            return

        source = None
        for item in raw:
            entry = normalize_entry(item)
            if entry and entry_key(entry) == key:
                source = entry
                break
        if source is None:
            raise DeckClipboardError(f"pin: no entry with key {key}")

        pin = dict(source)
        pin["key"] = key
        pin["pinnedAt"] = time.time()
        if source["type"] == "image":
            src = Path(source["path"])
            if src.is_symlink() or not src.is_file():
                raise DeckClipboardError(f"pin: image file is gone: {src}")
            PINS_DIR.mkdir(parents=True, exist_ok=True, mode=0o700)
            dest = PINS_DIR / src.name
            if not dest.is_file():
                fd, tmp = tempfile.mkstemp(prefix=".pin.", suffix=".tmp", dir=str(PINS_DIR))
                os.close(fd)
                try:
                    shutil.copyfile(src, tmp)
                    os.chmod(tmp, 0o600)
                    os.replace(tmp, dest)
                except BaseException:
                    with contextlib.suppress(OSError):
                        os.unlink(tmp)
                    raise
            pin["origPath"] = source["path"]
            pin["path"] = str(dest)
        overlay["pins"].insert(0, pin)
        overlay["hidden"].pop(key, None)
        write_overlay(overlay)


def cmd_clear():
    with image_lock():
        raw = read_history(strict=True)
        overlay = read_overlay()
        pin_keys = {p["key"] for p in overlay["pins"]}

        kept, removed = [], []
        for item in raw:
            entry = normalize_entry(item)
            if entry and entry_key(entry) in pin_keys:
                kept.append(item)
            elif entry:
                removed.append(entry)
        for entry in removed:
            hide(overlay, entry)

        write_overlay(overlay)
        if len(kept) != len(raw):
            write_history(kept)
            remaining = {e["path"] for e in map(normalize_entry, kept) if e and e["type"] == "image"}
            remove_image_files(removed, remaining)


# ----------------------------------------------------------------------- paste


def omarchy_bin(name):
    base = os.environ.get("OMARCHY_PATH")
    if base and os.access(os.path.join(base, "bin", name), os.X_OK):
        return os.path.join(base, "bin", name)
    return shutil.which(name) or os.path.join("/usr/share/omarchy/bin", name)


def plan_paste(key):
    """Resolve what to run for `key` against the file as it is NOW: the history
    index of the entry (matched by key, never trusted from an earlier list)."""
    raw = read_history(strict=False)
    overlay = read_overlay()
    pin = next((p for p in overlay["pins"] if p["key"] == key), None)

    for index, item in enumerate(raw):
        entry = normalize_entry(item)
        if not entry or entry_key(entry) != key:
            continue
        if entry["type"] == "image":
            path = entry["path"]
            if not os.access(path, os.R_OK) and pin and os.access(pin["path"], os.R_OK):
                path = pin["path"]
            return {"argv": [omarchy_bin("omarchy-clipboard-paste-file"), entry.get("mime", "image/png"), path]}
        if USING_REAL_HISTORY and isinstance(item, dict) and item.get("type") == "text":
            return {"argv": [omarchy_bin("omarchy-clipboard-paste-text"), "--shift-insert", "--history-index", str(index)]}
        return {"text": entry["text"]}

    if pin:
        if pin["type"] == "image":
            return {"argv": [omarchy_bin("omarchy-clipboard-paste-file"), pin.get("mime", "image/png"), pin["path"]]}
        return {"text": pin["text"]}
    raise DeckClipboardError(f"paste: no entry with key {key} (it was deleted)")


def cmd_paste(key, dry_run):
    plan = plan_paste(key)
    if "argv" in plan:
        line = shlex.join(plan["argv"])
    else:
        line = f"wl-copy <{len(plan['text'])} chars on stdin>; sleep {PASTE_DELAY}; wtype -M shift -k Insert -m shift"
    if dry_run:
        sys.stdout.write(line + "\n")
        try:
            with open(DRYRUN_LOG, "a", encoding="utf-8") as log:
                log.write(f"{int(time.time())} {line}\n")
        except OSError as err:
            sys.stderr.write(f"clipboard.py: cannot append to {DRYRUN_LOG}: {err}\n")
        return 0

    if "argv" in plan:
        return subprocess.run(plan["argv"], stdin=subprocess.DEVNULL).returncode

    # Entry that is not (or no longer reachable by index) in the history file: same
    # steps as omarchy-clipboard-paste-text, with the text on stdin instead of argv.
    copy = subprocess.run(["wl-copy"], input=plan["text"].encode("utf-8", "surrogatepass"),
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if copy.returncode != 0:
        raise DeckClipboardError("wl-copy failed")
    time.sleep(PASTE_DELAY)
    subprocess.run(["wtype", "-M", "shift", "-k", "Insert", "-m", "shift"],
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return 0


# ------------------------------------------------------------------------ main

USAGE = "usage: clipboard.py [--dry-run] list | delete <key> | pin <key> | clear | paste <key>\n"


def main(argv):
    args = list(argv)
    dry_run = False
    if "--dry-run" in args:
        dry_run = True
        args.remove("--dry-run")
    if not args:
        sys.stderr.write(USAGE)
        return 2
    command, rest = args[0], args[1:]
    try:
        if command == "list" and not rest:
            pass
        elif command == "delete" and len(rest) == 1:
            cmd_delete(rest[0])
        elif command == "pin" and len(rest) == 1:
            cmd_pin(rest[0])
        elif command == "clear" and not rest:
            cmd_clear()
        elif command == "paste" and len(rest) == 1:
            return cmd_paste(rest[0], dry_run)
        else:
            sys.stderr.write(USAGE)
            return 2
        print_list()
    except DeckClipboardError as err:
        sys.stderr.write(f"clipboard.py: {err}\n")
        return 1
    except OSError as err:
        sys.stderr.write(f"clipboard.py: {command}: {err}\n")
        return 1
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except BrokenPipeError:
        sys.exit(0)
