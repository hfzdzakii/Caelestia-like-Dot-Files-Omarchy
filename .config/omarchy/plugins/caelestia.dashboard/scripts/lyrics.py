#!/usr/bin/env python3
"""Lyrics for the song that is playing, from lrclib.net, kept in ~/.cache.

  lyrics.py TITLE ARTIST ALBUM SECONDS
  -> {"state": "synced"|"plain"|"instrumental"|"none"|"offline", "lines": [{"at": seconds, "text"}]}

Only the title, artist, album and length are sent.
"""
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "caelestia-dashboard/lyrics"
RETRY_MISSING = 7 * 86400
NOISE = re.compile(
    r"\s*[(\[【][^)\]】]*\b(official|video|audio|lyrics?|visuali[sz]er|mv|m/v|hd|4k|remaster(ed)?|lirik)\b[^)\]】]*[)\]】]"
    r"|\s*\|.*$|\s+-\s+(\d{4}\s+)?remaster(ed)?(\s+\d{4})?$|\s+official\s+(music\s+)?(video|audio)$", re.I)


def tidy(title, artist):
    """Undo what video sites do to names: "Artist - Song (Official Video)", "Artist - Topic"."""
    artist = re.sub(r"\s+-\s+Topic$|\s*VEVO$", "", artist).strip()
    title = NOISE.sub("", title).strip() or title
    quoted = re.match(r"(.*?)[「『](.+?)[」』]", title)
    if quoted:
        return quoted[2], quoted[1].strip() or artist
    parts = re.split(r"\s+[-–—]\s+", title, maxsplit=1)
    if len(parts) == 2:
        left, right = parts[0].strip(), parts[1].strip()
        squash = lambda text: re.sub(r"\W", "", text).lower()
        if not artist or squash(left) in squash(artist) or squash(artist) in squash(left):
            return right, left
        return title, artist, (right, left)
    return title, artist


def ask(path, **query):
    query = {key: value for key, value in query.items() if value}
    request = urllib.request.Request(f"https://lrclib.net/api/{path}?{urllib.parse.urlencode(query)}",
                                     headers={"User-Agent": "desktop-lyrics/1.0"})
    try:
        with urllib.request.urlopen(request, timeout=12) as reply:
            return json.load(reply)
    except urllib.error.HTTPError as error:
        if error.code in (400, 404):
            return None
        raise


def best(found, seconds):
    """Synced lyrics of a recording with the same length, else any lyrics close to it."""
    def gap(song):
        return abs((song.get("duration") or 0) - seconds) if seconds else 0
    synced = [s for s in found if s.get("syncedLyrics") and gap(s) <= 4]
    plain = [s for s in found if (s.get("plainLyrics") or s.get("instrumental")) and gap(s) <= 15]
    for group in (synced, plain):
        if group:
            return min(group, key=gap)
    return None


def look_up(title, artist, album, seconds):
    names = tidy(title, artist)
    tries = [names[:2]] + ([names[2]] if len(names) > 2 else [])
    fallback = None
    for song, singer in tries:
        if singer:
            hit = ask("get", track_name=song, artist_name=singer, album_name=album, duration=seconds)
            if hit and hit.get("syncedLyrics"):
                return hit
            fallback = fallback or hit
        hit = best(ask("search", track_name=song, artist_name=singer) or [], seconds)
        if hit and hit.get("syncedLyrics"):
            return hit
        fallback = fallback or hit
    return fallback


def parse(song):
    if not song:
        return {"state": "none", "lines": []}
    lines = []
    for raw in (song.get("syncedLyrics") or "").splitlines():
        stamps = re.findall(r"\[(\d+):(\d+(?:[.:]\d+)?)\]", raw)
        text = re.sub(r"\[[^\]]*\]|<\d+:\d+(?:\.\d+)?>", "", raw).strip()
        lines += [{"at": int(m) * 60 + float(s.replace(":", ".")), "text": text} for m, s in stamps]
    if lines:
        return {"state": "synced", "lines": sorted(lines, key=lambda line: line["at"])}
    if song.get("instrumental"):
        return {"state": "instrumental", "lines": []}
    text = (song.get("plainLyrics") or "").strip()
    return {"state": "plain" if text else "none", "lines": [{"at": -1, "text": t.strip()} for t in text.splitlines()]}


def main(title, artist, album, seconds):
    seconds = round(float(seconds or 0))
    key = hashlib.sha256("\0".join([title, artist, str(seconds)]).encode()).hexdigest()[:32]
    kept = CACHE / f"{key}.json"
    try:
        result = json.loads(kept.read_text())
        if result["state"] != "none" or time.time() - kept.stat().st_mtime < RETRY_MISSING:
            return result
    except (OSError, ValueError, KeyError):
        pass
    try:
        result = parse(look_up(title, artist, album, seconds))
    except (OSError, ValueError):
        return {"state": "offline", "lines": []}
    CACHE.mkdir(parents=True, exist_ok=True)
    draft = kept.with_suffix(f".{os.getpid()}")
    draft.write_text(json.dumps(result, ensure_ascii=False))
    draft.replace(kept)
    return result


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    print(json.dumps(main(*sys.argv[1:]), ensure_ascii=False))
