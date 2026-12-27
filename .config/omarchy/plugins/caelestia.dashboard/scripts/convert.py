#!/usr/bin/env python3
"""File shelf: look at files and convert them.

  convert.py info PATH...         [{"path", "name", "folder", "kind", "size", "exists", "targets": [id]}]
  convert.py run TARGET PATH...   one JSON object per line while it works:
                                  {"file": n, "of": n, "name", "percent"}
                                  {"file": n, "of": n, "name", "out": path} or {..., "error": text}

A result goes next to its original and never replaces anything: it gets a number
if the name is taken. It is built in a hidden folder first, so a stopped or
failed conversion leaves nothing behind.
"""
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

KINDS = {
    "image": "png jpg jpeg webp bmp tif tiff gif avif heic heif svg ico",
    "audio": "mp3 m4a aac wav flac ogg oga opus wma aiff",
    "video": "mp4 mkv webm mov avi m4v ts wmv flv mpg mpeg 3gp",
    "pdf": "pdf",
    "doc": "docx doc odt rtf md markdown html htm txt",
    "sheet": "xlsx csv tsv",
    "slides": "pptx",
}
KIND_OF = {ext: kind for kind, exts in KINDS.items() for ext in exts.split()}
# target -> the program it needs
TARGETS = {
    "image": {"png": "magick", "jpg": "magick", "webp": "magick", "pdf": "magick"},
    "audio": dict.fromkeys(["mp3", "m4a", "wav", "flac"], "ffmpeg"),
    "video": dict.fromkeys(["mp4", "small", "gif", "mp3", "m4a"], "ffmpeg"),
    "pdf": {"pages": "pdftoppm", "txt": "pdftotext", "docx": "pdfcraft-cli", "compress": "pdfcraft-cli"},
    "doc": dict.fromkeys(["pdf", "docx", "odt", "rtf", "md"], "wordcraft-cli"),
    "sheet": dict.fromkeys(["pdf", "xlsx", "csv"], "gridcraft-cli"),
    "slides": {"pdf": "deckcraft-cli"},
}
SAME = {"jpeg": "jpg", "markdown": "md"}
GIF_SECONDS = 60

child = None


class Failed(Exception):
    pass


def extension(path):
    return path.suffix[1:].lower()


def kind_of(path):
    if path.is_dir():
        return "folder"
    return KIND_OF.get(extension(path), "other")


def targets(path):
    ext = extension(path)
    return [name for name, tool in TARGETS.get(kind_of(path), {}).items()
            if name != SAME.get(ext, ext) and shutil.which(tool)]


def info(path):
    here = path.exists()
    return {"path": str(path), "name": path.name, "folder": str(path.parent), "exists": here,
            "kind": kind_of(path) if here else "other", "ext": extension(path),
            "size": path.stat().st_size if here and path.is_file() else 0,
            "targets": targets(path) if here else []}


def say(**line):
    print(json.dumps(line, ensure_ascii=False), flush=True)


def call(argv, on_line=None, cwd=None):
    """Run a converter at low priority and turn its last words into the error."""
    global child
    child = subprocess.Popen(["nice", "-n", "10", *map(str, argv)], stdin=subprocess.DEVNULL, text=True, errors="replace",
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True, cwd=cwd)
    tail = []
    for line in child.stdout:
        if on_line and on_line(line):
            continue
        tail = (tail + [line.strip()])[-4:]
    code = child.wait()
    child = None
    if code:
        words = [line for line in tail if line]
        raise Failed(words[-1][:160] if words else f"{argv[0]} failed")


def probe(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration:stream=codec_type,codec_name",
                          "-of", "json", str(path)], capture_output=True, text=True).stdout
    data = json.loads(out or "{}")
    codecs = {}
    for stream in data.get("streams", []):
        codecs.setdefault(stream.get("codec_type"), stream.get("codec_name"))
    return float(data.get("format", {}).get("duration") or 0), codecs


def ffmpeg(source, out, target, progress):
    seconds, codecs = probe(source)
    if target in ("mp3", "m4a", "wav", "flac"):
        if "audio" not in codecs:
            raise Failed("No sound in this file")
        options = {"mp3": ["-c:a", "libmp3lame", "-q:a", "2"], "m4a": ["-c:a", "aac", "-b:a", "192k"],
                   "wav": [], "flac": []}[target] + ["-vn"]
    elif target == "gif":
        if seconds > GIF_SECONDS:
            raise Failed(f"Too long for a GIF, the limit is {GIF_SECONDS} s")
        options = ["-an", "-filter_complex", "fps=12,scale='min(480,iw)':-2:flags=lanczos,split[a][b];"
                   "[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4"]
    else:
        options = ["-map", "0:v:0", "-map", "0:a:0?", "-movflags", "+faststart"]
        if target == "mp4" and codecs.get("video") == "h264" and codecs.get("audio") in (None, "aac", "mp3"):
            options += ["-c", "copy"]
        else:
            size = "scale='if(gt(iw,ih),min(1280,iw),-2)':'if(gt(iw,ih),-2,min(1280,ih))'" if target == "small" \
                else "scale=trunc(iw/2)*2:trunc(ih/2)*2"
            options += ["-vf", size + ":force_divisible_by=2" if target == "small" else size, "-pix_fmt", "yuv420p",
                        "-c:v", "libx264", "-preset", "veryfast" if target == "small" else "medium",
                        "-crf", "28" if target == "small" else "20",
                        "-c:a", "aac", "-b:a", "96k" if target == "small" else "160k"]

    def on_line(line):
        found = re.match(r"out_time_us=(\d+)", line)
        if found and seconds:
            progress(min(99, int(int(found[1]) / 10000 / seconds)))
        return re.match(r"\w+=\s*\S*$", line)

    call(["ffmpeg", "-nostdin", "-v", "error", "-progress", "pipe:1", "-i", source, "-map_metadata", "0", *options, out], on_line)


def magick(sources, out, target, work):
    # ImageMagick reads [ ] * % in names as instructions, so it only ever sees plain ones
    plain = []
    for number, source in enumerate(sources):
        link = work / f"in{number}.{extension(source)}"
        link.symlink_to(source)
        plain.append(f"{link.name}[0]")
    options = {"jpg": ["-background", "white", "-alpha", "remove", "-quality", "90"], "png": [],
               "webp": ["-quality", "85"], "pdf": ["-background", "white", "-alpha", "remove", "-quality", "90"]}[target]
    density = ["-density", "192"] if any(extension(s) == "svg" for s in sources) else []
    call(["magick", *density, *plain, "-auto-orient", *options, f"out.{target}"], cwd=work)
    (work / f"out.{target}").rename(out)


def pdf(source, work, stem, target):
    if target == "txt":
        out = work / f"{stem}.txt"
        call(["pdftotext", "-layout", source, out])
        if not out.read_text(errors="replace").strip():
            raise Failed("No text in this PDF, it may be a scan")
        return out
    if target == "pages":
        folder = work / f"{stem} pages"
        folder.mkdir()
        call(["pdftoppm", "-r", "150", "-png", source, folder / "page"])
        pages = list(folder.iterdir())
        if len(pages) == 1:
            return pages[0].rename(work / f"{stem}.png")
        return folder
    if target == "compress":
        (work / "small").mkdir()
        link = work / "in.pdf"
        shutil.copyfile(source, link)
        call(["pdfcraft-cli", "batch", link, "--steps", "optimize", "--ppi", "150", "--quality", "60", "--out-dir", work / "small"])
        made = list((work / "small").glob("*.pdf"))
        if not made or made[0].stat().st_size > source.stat().st_size * 0.95:
            raise Failed("Already about as small as it gets")
        return made[0].rename(work / f"{stem} small.pdf")
    out = work / f"{stem}.docx"
    copy = work / "in.pdf"
    shutil.copyfile(source, copy)
    steps = work / "steps.json"
    steps.write_text(json.dumps([{"tool": "doc_open", "args": {"path": str(copy)}},
                                 {"tool": "doc_export_office", "args": {"doc": 1, "path": str(work / "out.docx")}}]))
    call(["pdfcraft-cli", "run", "--script", steps, "--root", work])
    return (work / "out.docx").rename(out)


def build(sources, target, work, progress):
    source = sources[0]
    kind, stem = kind_of(source), source.stem
    if target not in targets(source):
        raise Failed("Cannot be converted to that")
    if kind == "pdf":
        return pdf(source, work, stem, target)
    out = work / {"small": f"{stem} small.mp4"}.get(target, f"{stem}.{target}")
    if kind == "image":
        magick(sources, out, target, work)
    elif kind in ("audio", "video"):
        ffmpeg(source, out, target, progress)
    else:
        call([{"doc": "wordcraft-cli", "sheet": "gridcraft-cli", "slides": "deckcraft-cli"}[kind], "convert", source, out])
    return out


def deliver(made, folder):
    """Move into place without ever replacing a file."""
    if not made.exists():
        raise Failed("Nothing came out")
    stem, suffix = (made.name, "") if made.is_dir() else (made.stem, made.suffix)
    if made.is_file():
        mask = os.umask(0)
        os.umask(mask)
        made.chmod(0o666 & ~mask)
    for number in range(1, 1000):
        final = folder / (f"{stem}{suffix}" if number == 1 else f"{stem} {number}{suffix}")
        try:
            if made.is_dir():
                final.mkdir()  # claims the name; rename may replace an empty folder
                made.rename(final)
            else:
                os.close(os.open(final, os.O_CREAT | os.O_EXCL | os.O_WRONLY))
                made.replace(final)
            return final
        except FileExistsError:
            continue
    raise Failed("Too many files with this name")


def run(target, paths):
    merge = target == "pdf" and len(paths) > 1 and all(kind_of(path) == "image" for path in paths)
    jobs = [paths] if merge else [[path] for path in paths]
    for number, sources in enumerate(jobs, 1):
        head = {"file": number, "of": len(jobs), "name": sources[0].name}
        say(**head, percent=0)
        work = None
        try:
            missing = [path for path in sources if not path.is_file()]
            if missing:
                raise Failed("The file is gone")
            work = Path(tempfile.mkdtemp(prefix=".converting-", dir=sources[0].parent))
            made = build(sources, target, work, lambda percent: say(**head, percent=percent))
            say(**head, out=str(deliver(made, sources[0].parent)))
        except Failed as problem:
            say(**head, error=str(problem))
        except PermissionError:
            say(**head, error="This folder cannot be written to")
        except OSError as problem:
            say(**head, error=problem.strerror or str(problem))
        finally:
            if work:
                shutil.rmtree(work, ignore_errors=True)


def stop(*_):
    if child:
        try:
            os.killpg(child.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    sys.exit(143)  # the folder being worked in is removed on the way out


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    if len(sys.argv) > 2 and sys.argv[1] == "info":
        print(json.dumps([info(Path(path)) for path in sys.argv[2:]], ensure_ascii=False))
    elif len(sys.argv) > 3 and sys.argv[1] == "run":
        run(sys.argv[2], [Path(path) for path in sys.argv[3:]])
    else:
        sys.exit(__doc__)
