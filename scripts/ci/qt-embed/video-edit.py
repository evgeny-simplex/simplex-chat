#!/usr/bin/env python3

import json
import os
import subprocess
import sys
import tempfile
import textwrap

FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
FONT_SIZE = 24
LINE_GAP = 8
BAR = 2 * FONT_SIZE + LINE_GAP + 32
FPS = 25
LEAD = 0.4
MAX_SECONDS = 120
MAX_BYTES = 20_000_000


def probe(path, entries):
    return subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", entries, "-of", "json", path],
        check=True,
        capture_output=True,
        text=True,
    ).stdout


def duration(path):
    seconds = json.loads(probe(path, "format=duration")).get("format", {}).get("duration")
    if seconds not in (None, "N/A"):
        return float(seconds)
    packets = json.loads(probe(path, "packet=pts_time")).get("packets", [])
    return max(float(p["pts_time"]) for p in packets if p.get("pts_time") not in (None, "N/A"))


def captions(path):
    items = []
    with open(path, encoding="utf-8-sig") as f:
        for line in f:
            if line.strip():
                ms, text = line.strip().split(" ", 1)
                items.append((max(int(ms) / 1000 - LEAD, 0) if items else 0, text))
    return items


def segment_graph(k, length, items, width, height, work):
    chars = int((width - 40) / (FONT_SIZE * 0.6))
    filters = [
        "setpts=PTS-STARTPTS",
        f"crop={width}:{height}:0:0",
        f"pad=iw:ih+{BAR}:0:0:color=0x1f2328",
        f"fps={FPS}",
    ]
    for i, (start, text) in enumerate(items):
        end = items[i + 1][0] if i + 1 < len(items) else length
        name = f"caption-{k}-{i}.txt"
        with open(os.path.join(work, name), "w", encoding="utf-8") as f:
            f.write("\n".join(textwrap.wrap(text, chars)))
        filters.append(
            f"drawtext=fontfile={FONT}:textfile={name}:expansion=none:fontsize={FONT_SIZE}:line_spacing={LINE_GAP}"
            f":fontcolor=white:x=20:y={height + 16}:enable='gte(t,{start:.2f})*lt(t,{end:.2f})'"
        )
    filters += ["setsar=1", "format=yuv420p"]
    return f"[{k}:v]" + ",".join(filters) + f"[v{k}]"


def encode(inputs, work, out):
    for crf in (18, 23, 28):
        subprocess.run(
            ["ffmpeg", "-hide_banner", "-loglevel", "warning", "-y", *inputs]
            + ["-filter_complex_script", "graph.txt", "-map", "[out]", "-an"]
            + ["-c:v", "libx264", "-preset", "slow", "-crf", str(crf), "-pix_fmt", "yuv420p", "-movflags", "+faststart", out],
            check=True,
            cwd=work,
        )
        if os.path.getsize(out) <= MAX_BYTES:
            return crf
    return crf


def frame(video, at, path):
    subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "warning", "-y", "-ss", f"{at:.2f}", "-i", video]
        + ["-frames:v", "1", "-vf", "scale=960:-2", "-q:v", "4", path],
        check=True,
    )


def frames(video, chapters, seconds, folder):
    os.makedirs(folder, exist_ok=True)
    for i, (start, _) in enumerate(chapters):
        end = chapters[i + 1][0] if i + 1 < len(chapters) else seconds
        frame(video, (start + end) / 2, os.path.join(folder, f"{i + 1:02d}-middle.jpg"))
        frame(video, max(end - 0.3, start), os.path.join(folder, f"{i + 1:02d}-end.jpg"))


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: video-edit.py <recording dir> <width>x<height> <out.mp4>")
    src, out = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[3])
    width, height = (int(v) for v in sys.argv[2].split("x"))
    stem = out[: -len(".mp4")]
    work = tempfile.mkdtemp()
    names = sorted(f[: -len(".mkv")] for f in os.listdir(src) if f.startswith("seg") and f.endswith(".mkv"))
    if not names:
        sys.exit(f"{src}: no segments")
    inputs, graph, chapters = [], [], []
    offset = 0.0
    for k, name in enumerate(names):
        path = os.path.join(src, name + ".mkv")
        length = duration(path)
        items = captions(os.path.join(src, name + ".captions"))
        inputs += ["-i", path]
        graph.append(segment_graph(k, length, items, width, height, work))
        chapters += [(offset + start, text) for start, text in items]
        offset += length
    graph.append("".join(f"[v{k}]" for k in range(len(names))) + f"concat=n={len(names)}:v=1:a=0[out]")
    with open(os.path.join(work, "graph.txt"), "w", encoding="utf-8") as f:
        f.write(";\n".join(graph))
    crf = encode(inputs, work, out)
    seconds = duration(out)
    size = os.path.getsize(out)
    poster_at = chapters[min(2, len(chapters) - 1)][0] + 1 if chapters else 0
    subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "warning", "-y", "-ss", f"{poster_at:.2f}", "-i", out]
        + ["-frames:v", "1", "-q:v", "3", stem + ".jpg"],
        check=True,
    )
    with open(stem + ".txt", "w", encoding="utf-8") as f:
        f.write(f"{os.path.basename(out)}: {seconds:.1f} s, {size} bytes, {width}x{height + BAR}, crf {crf}\n")
        for i, (start, text) in enumerate(chapters):
            f.write(f"{i + 1:02d} {int(start // 60)}:{start % 60:04.1f} {text}\n")
    frames(out, chapters, seconds, os.path.join(os.path.dirname(out), "frames", os.path.basename(stem)))
    with open(stem + ".txt", encoding="utf-8") as f:
        print(f.read())
    if seconds > MAX_SECONDS or size > MAX_BYTES:
        sys.exit(f"{out}: {seconds:.1f} s, {size} bytes; the limits are {MAX_SECONDS} s and {MAX_BYTES} bytes")


main()
