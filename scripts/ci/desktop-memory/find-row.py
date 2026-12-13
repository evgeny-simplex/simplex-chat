import re
import sys

# Prints "x y" of the chat list row whose title contains the name, from the output of `ui text`: a phrase in the left
# pane (x below 390) above the search field (y below 640), compared as ui compares text.
# Usage: ui text | python3 find-row.py <name>


def key(s):
    return re.sub(r"[^0-9a-z]", "", s.lower()).replace("l", "i")


target = key(sys.argv[1])
for line in sys.stdin:
    m = re.match(r"^(\d+),(\d+) (.*)$", line.rstrip("\n"))
    if m and int(m.group(1)) < 390 and int(m.group(2)) < 640 and target in key(m.group(3)):
        print(m.group(1), m.group(2))
        sys.exit(0)
sys.exit(1)
