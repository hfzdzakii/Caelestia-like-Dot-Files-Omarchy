#!/usr/bin/env python3
"""Data and actions for the System tab.

  system.py probe [cpu|mem]          one JSON object: fans, battery, disks, running apps
  system.py end PID:START...         ask these processes to quit (SIGTERM)
  system.py end --force PID:START... kill them (SIGKILL)

Processes with the same name in the same systemd scope count as one app, so a
browser is one row, not thirty. START is the process start time: a pid that has
been reused since the list was drawn is never signalled.
"""
import json
import os
import re
import signal
import subprocess
import sys
import time

MAX_APPS = 24
SAMPLE_SECONDS = 0.4
TICKS = os.sysconf("SC_CLK_TCK")
PAGE = os.sysconf("SC_PAGE_SIZE")
CORES = os.cpu_count() or 1
UID = os.getuid()

# Ending one of these takes the desktop session, its sound or its input down.
PROTECTED = re.compile(
    r"^(systemd.*|\(sd-pam\)|init|dbus.*|Hyprland|start-hyprland|hypr.*|uwsm.*|quickshell|qs|"
    r"omarchy-shell|Xwayland|xdg-.*|pipewire.*|wireplumber|gvfs.*|at-spi.*|gnome-keyring.*|"
    r"dconf-service|sddm.*|gdm.*|polkit.*|fcitx5.*)$")


def run(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=3).stdout or ""
    except (OSError, subprocess.SubprocessError):
        return ""


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError:
        return ""


def stat_of(pid):
    """(name, ppid, cpu ticks, start time), or None when the process is gone or a zombie."""
    raw = read(f"/proc/{pid}/stat")
    end = raw.rfind(")")
    if end < 0:
        return None
    fields = raw[end + 2:].split()
    if len(fields) < 20 or fields[0] == "Z":
        return None
    return raw[raw.find("(") + 1:end], int(fields[1]), int(fields[11]) + int(fields[12]), int(fields[19])


def own_pids():
    for entry in os.scandir("/proc"):
        if entry.name.isdigit():
            try:
                if entry.stat().st_uid == UID:
                    yield int(entry.name)
            except OSError:
                continue


def private_bytes(pid):
    """Resident memory without shared pages, so summing a browser does not count them 30 times."""
    parts = read(f"/proc/{pid}/statm").split()
    return max(0, int(parts[1]) - int(parts[2])) * PAGE if len(parts) > 2 else 0


def apps(sort_by):
    first = {pid: stat_of(pid) for pid in own_pids()}
    started = time.monotonic()
    time.sleep(SAMPLE_SECONDS)
    elapsed = time.monotonic() - started

    groups = {}
    for pid, before in first.items():
        now = stat_of(pid) if before and pid != os.getpid() else None
        if not now or now[3] != before[3]:
            continue
        scope = read(f"/proc/{pid}/cgroup").strip().rsplit("/", 1)[-1]
        group = groups.setdefault((now[0], scope), {"ticks": 0, "mem": 0, "members": {}})
        group["ticks"] += max(0, now[2] - before[2])
        group["mem"] += private_bytes(pid)
        group["members"][pid] = now

    out = []
    for (name, scope), group in groups.items():
        members = group["members"]
        # The top of the tree: ending it lets the app close its own children.
        roots = [pid for pid, info in members.items() if info[1] not in members]
        out.append({
            "key": f"{name}|{scope}",
            "name": name,
            "count": len(members),
            "cpu": round(100 * group["ticks"] / TICKS / elapsed / CORES, 1),
            "mem": group["mem"],
            "locked": bool(PROTECTED.match(name)),
            "roots": [f"{pid}:{members[pid][3]}" for pid in roots],
            "all": [f"{pid}:{info[3]}" for pid, info in members.items()],
        })
    order = ("mem", "cpu") if sort_by == "mem" else ("cpu", "mem")
    out.sort(key=lambda app: (-app[order[0]], -app[order[1]], app["name"]))
    return out[:MAX_APPS]


def disks():
    """Real local filesystems, one entry per device (btrfs subvolumes share one)."""
    seen, out = set(), []
    for line in read("/proc/self/mounts").splitlines():
        device, mount, kind = line.split()[:3]
        if not device.startswith("/dev/") or device.startswith("/dev/loop") or kind == "squashfs" or device in seen:
            continue
        mount = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), mount)
        try:
            info = os.statvfs(mount)
        except OSError:
            continue
        total = info.f_blocks * info.f_frsize
        if total <= 0:
            continue
        seen.add(device)
        out.append({"mount": mount, "total": total, "free": info.f_bavail * info.f_frsize,
                    "used": (info.f_blocks - info.f_bfree) * info.f_frsize})
    return sorted(out, key=lambda disk: (disk["mount"] != "/", disk["mount"]))


def probe(sort_by):
    sensors = run(["sensors"])
    fans = [int(rpm) for rpm in re.findall(r"^fan\d+:\s*(\d+)\s*RPM", sensors, re.M)]
    package = re.search(r"Package id \d+:\s*\+?([0-9.]+)", sensors)
    battery = dict(line.split("\t", 1) for line in run(["omarchy-battery-status", "--shell"]).splitlines() if "\t" in line)
    model = re.search(r"^model name\s*:\s*(.+)$", read("/proc/cpuinfo"), re.M)
    model = re.sub(r"\(R\)|\(TM\)|Intel|AMD|Core|CPU|Processor|\d+th Gen|@.*", "", model.group(1)) if model else ""
    print(json.dumps({
        "fan": max(fans) if fans else -1,
        "pkg": round(float(package.group(1))) if package else -1,
        "cpuModel": " ".join(model.split()),
        "bat": {key.strip(): value.strip() for key, value in battery.items()},
        "profile": run(["powerprofilesctl", "get"]).strip() or "balanced",
        "disks": disks(),
        "apps": apps(sort_by),
    }))


def end(args):
    sig = signal.SIGTERM
    if args and args[0] == "--force":
        sig, args = signal.SIGKILL, args[1:]
    for target in args:
        pid, _, start = target.partition(":")
        if not (pid.isdigit() and start.isdigit()):
            continue
        try:
            handle = os.pidfd_open(int(pid))
        except OSError:
            continue
        try:
            info = stat_of(int(pid))
            if (info and info[3] == int(start) and os.stat(f"/proc/{pid}").st_uid == UID
                    and not PROTECTED.match(info[0])):
                signal.pidfd_send_signal(handle, sig)
        except OSError:
            pass
        finally:
            os.close(handle)


if __name__ == "__main__":
    action = sys.argv[1] if len(sys.argv) > 1 else ""
    if action == "probe":
        probe(sys.argv[2] if len(sys.argv) > 2 else "cpu")
    elif action == "end":
        end(sys.argv[2:])
    else:
        sys.exit(__doc__)
