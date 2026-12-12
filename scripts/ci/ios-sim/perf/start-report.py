import datetime
import os
import re
import statistics
import sys

LINE = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\s+\S+\s+SimpleX\[\d+:[0-9a-fA-F]+\]\s+\[chat\.simplex\.app:startmeasure\]\s+(.*)$")
MARKERS = [
    "process start",
    "haskell init end",
    "app init end",
    "db open start",
    "db open end",
    "startChat start",
    "apiGetChats start",
    "core apiGetChats start",
    "core apiGetChats end",
    "apiGetChats decoded",
    "apiGetChats end",
    "chats updated",
    "apiStartChat start",
    "apiStartChat end",
    "rows drawn",
]
PHASES = [
    ("launch to process start", None, "process start"),
    ("process start to database open", "process start", "db open start"),
    ("of which: Haskell runtime init", "process start", "haskell init end"),
    ("of which: rest of the app's init", "haskell init end", "app init end"),
    ("of which: app init to database open", "app init end", "db open start"),
    ("database open and migrations", "db open start", "db open end"),
    ("database open to startChat", "db open end", "startChat start"),
    ("startChat to apiGetChats: network config, users, address, TTL", "startChat start", "apiGetChats start"),
    ("apiGetChats: core call", "core apiGetChats start", "core apiGetChats end"),
    ("apiGetChats: JSON decode", "core apiGetChats end", "apiGetChats decoded"),
    ("chat tags and updateChats", "apiGetChats end", "chats updated"),
    ("updateChats to apiStartChat", "chats updated", "apiStartChat start"),
    ("apiStartChat", "apiStartChat start", "apiStartChat end"),
    ("apiStartChat to rows drawn", "apiStartChat end", "rows drawn"),
    ("launch to rows", None, "rows drawn"),
    ("launch to rows without the core call", None, None),
]


def stamp(s):
    return datetime.datetime.strptime(s[:26], "%Y-%m-%d %H:%M:%S.%f")


def times(start_dir):
    launch_file = os.path.join(start_dir, "launch.txt")
    markers_file = os.path.join(start_dir, "markers.log")
    if not (os.path.exists(launch_file) and os.path.exists(markers_file)):
        return None, []
    launch = stamp(open(launch_file).read().split(" ", 1)[1].strip())
    marks, notes = {}, []
    for line in open(markers_file, errors="replace"):
        m = LINE.match(line.rstrip("\n"))
        if not m:
            continue
        t, msg = stamp(m.group(1)), m.group(2)
        for name in MARKERS:
            if msg.startswith(name) and name not in marks:
                marks[name] = (t - launch).total_seconds()
                if msg != name:
                    notes.append(msg)
    return marks, notes


def phases(rel):
    row = []
    for name, a, b in PHASES:
        if name == "launch to rows without the core call":
            core = [rel.get(k) for k in ("rows drawn", "core apiGetChats start", "core apiGetChats end")]
            row.append(None if None in core else core[0] - (core[2] - core[1]))
        elif b in rel and (a is None or a in rel):
            row.append(rel[b] - (rel[a] if a else 0.0))
        else:
            row.append(None)
    return row


def fmt(v):
    return "-" if v is None else "%.2f" % v


def main():
    out_dir, starts, builds = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
    lines = ["# iOS app start with the generated database of 785 chats", "",
             "Seconds from `simctl launch`; start 1 is the first after the install, starts 2-%d the cold starts after it." % starts]
    rows, notes_all = {}, []
    for build in builds:
        rows[build] = []
        for i in range(1, starts + 1):
            rel, notes = times(os.path.join(out_dir, build, "start-%d" % i))
            notes_all += ["%s start %d: %s" % (build, i, n) for n in notes]
            rows[build].append(phases(rel) if rel is not None else [None] * len(PHASES))
        median = []
        for k in range(len(PHASES)):
            vals = [r[k] for r in rows[build][1:] if r[k] is not None]
            median.append(statistics.median(vals) if vals else None)
        rows[build].append(median)
    lines += ["", "| phase | " + " | ".join("%s start 1 | %s median 2-%d" % (b, b, starts) for b in builds) + " |",
              "|---|" + "---|---|" * len(builds)]
    for k, (name, _, _) in enumerate(PHASES):
        lines.append("| %s | %s |" % (name, " | ".join("%s | %s" % (fmt(rows[b][0][k]), fmt(rows[b][starts][k])) for b in builds)))
    for build in builds:
        lines += ["", "%s, each start:" % build, "", "| phase | " + " | ".join(str(i) for i in range(1, starts + 1)) + " |",
                  "|---|" + "---|" * starts]
        for k, (name, _, _) in enumerate(PHASES):
            lines.append("| %s | %s |" % (name, " | ".join(fmt(rows[build][i][k]) for i in range(starts))))
    lines += ["", "Marker details:", ""] + ["- " + n for n in notes_all]
    with open(os.path.join(out_dir, "report.md"), "w") as f:
        f.write("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
