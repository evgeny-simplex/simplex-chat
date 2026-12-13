import re
import sys

# Reads the output of `ui text` (one phrase per line: "x,y words") and prints the rows of the chat list, one per line:
# "y<TAB>today|older<TAB>title". A row is a timestamp at the right of the left pane (x 290-389), a time ("9:11 AM") for
# today's chats or a date for older ones, with the chat's name on the same line at its left; an unread count there is
# only digits and does not count.
# Usage: ui text | python3 rows.py

TIME = re.compile(r"\d{1,2}:\d{2}")
DATE = re.compile(r"\d{1,2}[/.]\d{1,2}|\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec|Mon|Tue|Wed|Thu|Fri|Sat|Sun)", re.I)

phrases = []
for line in sys.stdin:
    m = re.match(r"^(\d+),(\d+) (.*)$", line.rstrip("\n"))
    if m:
        phrases.append((int(m.group(1)), int(m.group(2)), m.group(3)))

for x, y, text in sorted(phrases, key=lambda p: p[1]):
    if not 290 <= x < 390 or not (TIME.search(text) or DATE.search(text)):
        continue
    titles = [t for tx, ty, t in phrases if tx < 290 and abs(ty - y) <= 8]
    if titles:
        print("%d\t%s\t%s" % (y, "today" if TIME.search(text) else "older", titles[0]))
