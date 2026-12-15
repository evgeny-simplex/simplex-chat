import re
import sys

# Prints "x y" of the chat list row whose title is the name, from the output of `ui text`: of the phrases in the left
# pane (x below 390) above the search field (y below 640), the topmost whose first word is the name, else the topmost
# that contains it, compared as ui compares text; a first word one character off the name counts as the name, as the
# text recognition read "linux_salinas" as "ltinux_salinas" in check run 49458991918.
# Usage: ui text | python3 find-row.py <name>


def key(s):
    return re.sub(r"[^0-9a-z]", "", s.lower()).replace("l", "i")


def near(a, b):
    if abs(len(a) - len(b)) > 1:
        return False
    row = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        prev, row[0] = row[0], i
        for j, cb in enumerate(b, 1):
            prev, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, prev + (ca != cb))
    return row[-1] <= 1


target = key(sys.argv[1])
first, contains = [], []
for line in sys.stdin:
    m = re.match(r"^(\d+),(\d+) (.*)$", line.rstrip("\n"))
    if not m or int(m.group(1)) >= 390 or int(m.group(2)) >= 640:
        continue
    x, y, text = int(m.group(1)), int(m.group(2)), m.group(3)
    words = text.split()
    if words and near(key(words[0]), target):
        first.append((y, x))
    elif target in key(text):
        contains.append((y, x))
found = sorted(first) or sorted(contains)
if not found:
    sys.exit(1)
print(found[0][1], found[0][0])
