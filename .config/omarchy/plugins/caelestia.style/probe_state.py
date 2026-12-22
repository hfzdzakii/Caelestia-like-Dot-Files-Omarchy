#!/usr/bin/env python3
"""One-shot state probe for caelestia.style (Wallpaper & Style Studio)."""

import json
import os
import re
import subprocess
import sys


def read_text(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            return fh.read().strip()
    except OSError:
        return ""


def pretty_theme_name(slug):
    if not slug:
        return "Omarchy"
    parts = [p for p in re.split(r"[-_\s]+", slug) if p]
    return " ".join(p.capitalize() for p in parts)


def main():
    home = os.path.expanduser("~")
    state_cur = os.path.join(home, ".local", "state", "omarchy", "current")
    shell_json_path = os.path.join(home, ".config", "omarchy", "shell.json")
    dyn_colors_path = os.path.join(home, ".config", "omarchy", "themes", "caelestia-dynamic", "colors.toml")

    # 1. Active theme
    theme_slug = read_text(os.path.join(state_cur, "theme.name"))
    theme_name = pretty_theme_name(theme_slug)

    # 2. Active wallpaper
    bg_link = os.path.join(state_cur, "background")
    wallpaper_path = ""
    if os.path.exists(bg_link):
        wallpaper_path = os.path.realpath(bg_link)
        if not os.path.isfile(wallpaper_path):
            wallpaper_path = bg_link
    wallpaper_name = ""
    if wallpaper_path:
        base = os.path.basename(wallpaper_path)
        wallpaper_name = os.path.splitext(base)[0][:48]

    # 3. Last Material You scheme from caelestia-dynamic/colors.toml header
    scheme = "tonal-spot"
    colors_head = read_text(dyn_colors_path)[:600]
    match = re.search(r"#\s*Scheme:\s*scheme-([a-z-]+)", colors_head)
    if match:
        scheme = match.group(1)

    # 4. Bar position, bar background, and enabled Caelestia modules from shell.json
    bar_position = "top"
    bar_background = "glassy"
    frame_enabled = False
    ambient_clock_enabled = False

    try:
        with open(shell_json_path, "r", encoding="utf-8") as fh:
            cfg = json.load(fh)
        if isinstance(cfg, dict):
            bar_cfg = cfg.get("bar", {})
            if isinstance(bar_cfg, dict):
                pos = str(bar_cfg.get("position", "top")).lower()
                if pos in ("top", "left", "bottom", "right"):
                    bar_position = pos
                bg = str(bar_cfg.get("background", "glassy")).lower()
                if bg in ("glassy", "opaque", "none"):
                    bar_background = bg

            disabled = set(str(x) for x in cfg.get("disabledPlugins", []) if isinstance(x, str))
            enabled_ids = set()
            for entry in cfg.get("plugins", []):
                if isinstance(entry, str):
                    enabled_ids.add(entry)
                elif isinstance(entry, dict) and isinstance(entry.get("id"), str):
                    enabled_ids.add(entry["id"])

            frame_enabled = ("caelestia.frame" in enabled_ids) and ("caelestia.frame" not in disabled)
            ambient_clock_enabled = ("caelestia.ambient-clock" in enabled_ids) and ("caelestia.ambient-clock" not in disabled)
    except (OSError, ValueError):
        pass

    # 5. Hyprland animations & blur state (no-animations flag is inverted)
    animations_enabled = True
    try:
        res = subprocess.run(
            ["omarchy-hyprland-toggle-enabled", "no-animations"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=2,
            check=False,
        )
        animations_enabled = (res.returncode != 0)
    except (OSError, subprocess.SubprocessError):
        animations_enabled = True

    result = {
        "themeSlug": theme_slug,
        "themeName": theme_name,
        "wallpaperPath": wallpaper_path,
        "wallpaperName": wallpaper_name,
        "scheme": scheme,
        "barPosition": bar_position,
        "barBackground": bar_background,
        "frameEnabled": frame_enabled,
        "ambientClockEnabled": ambient_clock_enabled,
        "animationsEnabled": animations_enabled,
    }
    sys.stdout.write(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
