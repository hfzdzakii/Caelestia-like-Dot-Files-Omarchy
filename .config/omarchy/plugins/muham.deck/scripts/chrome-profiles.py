#!/usr/bin/env python3
"""Map open Hyprland Chrome/Chromium windows to their active Chrome profile."""

import glob
import json
import os
import re
import struct
import subprocess
import sys

CHROME_CLASSES = {
    "google-chrome": "google-chrome",
    "google-chrome-beta": "google-chrome-beta",
    "google-chrome-unstable": "google-chrome-unstable",
    "chromium": "chromium",
    "chromium-browser": "chromium",
}

TITLE_SUFFIX_RE = re.compile(
    r"\s+-\s+(?:Google Chrome(?:\s+(?:Beta|Dev|Unstable))?|Chromium)$"
)
PWA_CLASS_RE = re.compile(r"^chrome-.+__-(.+)$", re.IGNORECASE)


def norm_addr(addr):
    s = str(addr or "").strip().lower()
    return s[2:] if s.startswith("0x") else s


def strip_browser_suffix(title):
    return TITLE_SUFFIX_RE.sub("", str(title or "").strip())


def load_profiles(config_dir):
    local_state_path = os.path.join(config_dir, "Local State")
    if not os.path.isfile(local_state_path):
        return {}
    try:
        with open(local_state_path, "r", encoding="utf-8") as f:
            ls = json.load(f)
    except Exception:
        return {}

    cache = ls.get("profile", {}).get("info_cache", {})
    profiles = {}
    for prof_dir, entry in cache.items():
        if not isinstance(entry, dict):
            continue
        prof_path = os.path.join(config_dir, prof_dir)
        pic_name = entry.get("gaia_picture_file_name") or "Google Profile Picture.png"
        pic_path = os.path.join(prof_path, pic_name)
        if not os.path.isfile(pic_path):
            fallback_pic = os.path.join(prof_path, "Google Profile Picture.png")
            pic_path = fallback_pic if os.path.isfile(fallback_pic) else ""
        display = (
            str(entry.get("gaia_name") or "").strip()
            or str(entry.get("name") or "").strip()
            or prof_dir
        )
        profiles[prof_dir] = {
            "profileDir": prof_dir,
            "profileName": display,
            "email": str(entry.get("user_name") or "").strip(),
            "avatarPath": pic_path,
            "activeTime": float(entry.get("active_time") or 0.0),
        }
    return profiles


def open_session_files_for_pids(config_dir, pids):
    """Find live Session_* files currently open in Chrome processes via /proc/<pid>/fd."""
    found = {}  # prof_dir -> list of paths
    prefix = os.path.realpath(config_dir) + os.sep
    for pid in pids:
        if not pid:
            continue
        fd_dir = f"/proc/{pid}/fd"
        try:
            entries = os.listdir(fd_dir)
        except Exception:
            continue
        for fd in entries:
            try:
                target = os.readlink(os.path.join(fd_dir, fd))
            except Exception:
                continue
            if not target.startswith(prefix):
                continue
            rel = target[len(prefix):]
            parts = rel.split(os.sep)
            if len(parts) == 3 and parts[1] == "Sessions" and parts[2].startswith("Session_"):
                found.setdefault(parts[0], set()).add(target)
    return {k: sorted(v, key=os.path.getmtime, reverse=True) for k, v in found.items()}


def parse_snss_windows(path):
    """Extract open windows and their active/tab titles from a Chrome SNSS Session_* file."""
    try:
        with open(path, "rb") as f:
            data = f.read()
    except Exception:
        return []

    if len(data) < 8 or data[:4] != b"SNSS":
        return []

    pos = 8
    tabs = {}
    win_tabs = {}
    tab_order = {}
    closed_wins = set()
    closed_tabs = set()
    win_types = {}

    n = len(data)
    while pos + 2 <= n:
        (size,) = struct.unpack_from("<H", data, pos)
        pos += 2
        if size == 0 or pos + size > n:
            break
        rec = data[pos : pos + size]
        pos += size
        cid = rec[0]
        p = rec[1:]

        if cid == 0 and len(p) >= 8:
            win_id, tab_id = struct.unpack_from("<ii", p, 0)
            tabs.setdefault(tab_id, {"win_id": win_id, "nav_idx": 0, "navs": {}})["win_id"] = win_id
            closed_tabs.discard(tab_id)
            closed_wins.discard(win_id)
        elif cid == 2 and len(p) >= 8:
            tab_id, idx = struct.unpack_from("<ii", p, 0)
            tab_order[tab_id] = idx
        elif cid == 5 and len(p) >= 4:
            (tab_id,) = struct.unpack_from("<i", p, 0)
            closed_tabs.add(tab_id)
        elif cid == 6 and len(p) >= 16:
            _psize, tab_id, nav_idx, url_len = struct.unpack_from("<iiii", p, 0)
            off = 16 + ((url_len + 3) & ~3)
            if url_len >= 0 and off + 4 <= len(p):
                (title_len,) = struct.unpack_from("<i", p, off)
                off += 4
                title_bytes = title_len * 2
                if title_len >= 0 and off + title_bytes <= len(p):
                    title = p[off : off + title_bytes].decode("utf-16le", errors="replace")
                    tabs.setdefault(tab_id, {"win_id": None, "nav_idx": 0, "navs": {}})["navs"][nav_idx] = title
        elif cid == 7 and len(p) >= 8:
            tab_id, idx = struct.unpack_from("<ii", p, 0)
            tabs.setdefault(tab_id, {"win_id": None, "nav_idx": 0, "navs": {}})["nav_idx"] = idx
        elif cid == 8 and len(p) >= 8:
            win_id, idx = struct.unpack_from("<ii", p, 0)
            win_tabs[win_id] = idx
        elif cid == 9 and len(p) >= 8:
            win_id, wtype = struct.unpack_from("<ii", p, 0)
            win_types[win_id] = wtype
        elif cid == 16 and len(p) >= 4:
            (win_id,) = struct.unpack_from("<i", p, 0)
            closed_wins.add(win_id)

    by_win = {}
    for tid, t in tabs.items():
        if tid in closed_tabs:
            continue
        wid = t["win_id"]
        if wid is None or wid in closed_wins:
            continue
        active_nav = t["navs"].get(t["nav_idx"], "")
        by_win.setdefault(wid, []).append((tab_order.get(tid, 0), tid, active_nav))

    windows = []
    try:
        mtime = os.path.getmtime(path)
    except Exception:
        mtime = 0.0

    for wid, tlist in by_win.items():
        tlist.sort()
        sel = win_tabs.get(wid, 0)
        active_title = tlist[sel][2] if 0 <= sel < len(tlist) else (tlist[0][2] if tlist else "")
        windows.append({
            "win_id": wid,
            "type": win_types.get(wid, 0),
            "active_title": active_title.strip(),
            "tab_titles": {item[2].strip() for item in tlist if item[2].strip()},
            "mtime": mtime,
        })
    return windows


def resolve_pwa_profile(cls, profiles):
    m = PWA_CLASS_RE.match(cls)
    if not m:
        return None
    suffix = m.group(1)
    if suffix in profiles:
        return profiles[suffix]
    for pdir, pdata in profiles.items():
        if pdir.replace(" ", "_") == suffix:
            return pdata
    return None


def main():
    try:
        raw = subprocess.check_output(["hyprctl", "clients", "-j"], text=True)
        clients = json.loads(raw)
    except Exception:
        print("{}")
        return

    config_root = os.path.expanduser("~/.config")
    # Group Chrome clients by config directory (google-chrome, chromium, etc.)
    by_config = {}
    for c in clients:
        cls = str(c.get("class") or c.get("initialClass") or "").strip()
        cls_l = cls.lower()
        cfg_name = CHROME_CLASSES.get(cls_l)
        if not cfg_name and PWA_CLASS_RE.match(cls):
            cfg_name = "google-chrome"
            if not os.path.isdir(os.path.join(config_root, cfg_name)) and os.path.isdir(
                os.path.join(config_root, "chromium")
            ):
                cfg_name = "chromium"
        if cfg_name:
            by_config.setdefault(cfg_name, []).append(c)

    result = {}
    for cfg_name, group_clients in by_config.items():
        config_dir = os.path.join(config_root, cfg_name)
        profiles = load_profiles(config_dir)
        if not profiles:
            continue

        pids = {c.get("pid") for c in group_clients if c.get("pid")}
        session_map = open_session_files_for_pids(config_dir, pids)

        # Fallback if /proc/<pid>/fd is empty: pick newest Session_* per profile
        if not session_map:
            for pdir in profiles:
                sdir = os.path.join(config_dir, pdir, "Sessions")
                files = sorted(
                    glob.glob(os.path.join(sdir, "Session_*")),
                    key=os.path.getmtime,
                    reverse=True,
                )
                if files:
                    session_map[pdir] = files[:1]

        # Build candidate SNSS windows per profile
        snss_windows = []  # list of (prof_dir, win_dict)
        for pdir, files in session_map.items():
            if pdir not in profiles:
                continue
            for fpath in files[:1]:
                for w in parse_snss_windows(fpath):
                    snss_windows.append((pdir, w))

        browser_clients = []
        for c in group_clients:
            addr = norm_addr(c.get("address"))
            if not addr:
                continue
            cls = str(c.get("class") or c.get("initialClass") or "").strip()
            pwa_prof = resolve_pwa_profile(cls, profiles)
            if pwa_prof:
                result[addr] = {
                    "profileDir": pwa_prof["profileDir"],
                    "profileName": pwa_prof["profileName"],
                    "email": pwa_prof["email"],
                    "avatarPath": pwa_prof["avatarPath"],
                }
            else:
                browser_clients.append(c)

        # Score and greedily assign browser windows to SNSS windows (1-to-1 first)
        pairs = []
        for c in browser_clients:
            addr = norm_addr(c.get("address"))
            clean = strip_browser_suffix(c.get("title") or "")
            clean_init = strip_browser_suffix(c.get("initialTitle") or "")
            for idx, (pdir, w) in enumerate(snss_windows):
                at = w["active_title"]
                score = 0
                if clean and at == clean:
                    score = 100
                elif clean == "New Tab" and at in ("", "New Tab", "chrome://newtab/"):
                    score = 80
                elif clean and len(clean) >= 6 and at and (clean in at or at in clean):
                    score = 60
                elif clean_init and at == clean_init:
                    score = 50
                elif clean and clean in w["tab_titles"]:
                    score = 40
                if score > 0:
                    prof = profiles[pdir]
                    pairs.append((score, prof["activeTime"], w["mtime"], addr, idx, pdir))

        pairs.sort(key=lambda x: (x[0], x[1], x[2]), reverse=True)
        assigned_addrs = set()
        used_snss = set()
        for score, _atime, _mtime, addr, idx, pdir in pairs:
            if addr in assigned_addrs or idx in used_snss:
                continue
            assigned_addrs.add(addr)
            used_snss.add(idx)
            prof = profiles[pdir]
            result[addr] = {
                "profileDir": prof["profileDir"],
                "profileName": prof["profileName"],
                "email": prof["email"],
                "avatarPath": prof["avatarPath"],
            }

        # Fallback pass if two Hyprland windows matched the same SNSS entry
        for score, _atime, _mtime, addr, idx, pdir in pairs:
            if addr in assigned_addrs:
                continue
            assigned_addrs.add(addr)
            prof = profiles[pdir]
            result[addr] = {
                "profileDir": prof["profileDir"],
                "profileName": prof["profileName"],
                "email": prof["email"],
                "avatarPath": prof["avatarPath"],
            }

    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
