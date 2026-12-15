import re
import sys

# Exits 0 when a phrase of `ui text` inside the box, the console's compose field, is part of the command: its first or
# last eight letters and digits are in the command, compared as ui compares text, as a long command shows scrolled to
# its end.
# Usage: ui text | python3 field-text.py <command> <left x> <top y> <right x> <bottom y>


def key(s):
    return re.sub(r"[^0-9a-z]", "", s.lower()).replace("l", "i")


command = key(sys.argv[1])
left, top, right, bottom = map(int, sys.argv[2:6])
for line in sys.stdin:
    m = re.match(r"^(\d+),(\d+) (.*)$", line.rstrip("\n"))
    if not m or not (left <= int(m.group(1)) <= right and top <= int(m.group(2)) <= bottom):
        continue
    text = key(m.group(3))
    if len(text) >= 8 and (text[:8] in command or text[-8:] in command):
        sys.exit(0)
sys.exit(1)
