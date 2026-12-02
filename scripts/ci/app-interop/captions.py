#!/usr/bin/env python3

# Prints ASS subtitles with the latest entry of each line, from logs whose lines start with a UTC time (HH:MM:SS), such
# as the ui helpers' steps.log.
# Usage: captions.py <start epoch> <seconds> <width> <height> <top> <line>:<name>=<log>...
# Line 1 is drawn at <top> px, each next line below it; several names on one line share it.

import re
import sys

FONT_SIZE = 20
LINE_HEIGHT = 28
STEP = re.compile(r"(\d\d):(\d\d):(\d\d) (.*)")


def clock(seconds):
    hours, rest = divmod(max(seconds, 0), 3600)
    minutes, secs = divmod(rest, 60)
    return f"{int(hours)}:{int(minutes):02}:{secs:05.2f}"


def steps(path, start):
    day = start - start % 86400
    try:
        f = open(path, encoding="utf-8", errors="replace")
    except FileNotFoundError:
        return
    with f:
        for row in f:
            step = STEP.fullmatch(row.rstrip("\n"))
            if step:
                h, m, s = (int(v) for v in step.groups()[:3])
                at = day + h * 3600 + m * 60 + s
                yield at + 86400 if at < start - 43200 else at, step[4]


def main():
    start, seconds, width, height, top = (float(v) for v in sys.argv[1:6])
    events = {}
    for spec in sys.argv[6:]:
        line, _, rest = spec.partition(":")
        name, _, path = rest.partition("=")
        events.setdefault(int(line), []).extend((at, f"{name}  {text}") for at, text in steps(path, start))
    print("[Script Info]\nScriptType: v4.00+\nWrapStyle: 2\nPlayResX: %d\nPlayResY: %d\n" % (width, height))
    print("[V4+ Styles]")
    print("Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding")
    print(f"Style: Step,DejaVu Sans,{FONT_SIZE},&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,7,0,0,0,1\n")
    print("[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text")
    for line, items in sorted(events.items()):
        items.sort()
        y = top + (line - 1) * LINE_HEIGHT
        for (at, text), (until, _) in zip(items, items[1:] + [(start + seconds, "")]):
            text = text.replace("\\", "/").replace("{", "(").replace("}", ")")[:150]
            print(f"Dialogue: 0,{clock(at - start)},{clock(until - start)},Step,,0,0,0,,{{\\pos(12,{y:.0f})}}{text}")


main()
