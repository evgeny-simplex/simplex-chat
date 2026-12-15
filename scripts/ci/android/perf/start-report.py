import datetime
import json
import os
import re
import statistics
import sys

# Usage: start-report.py <out dir> <build>...
# From each start of start.sh: the time from the launch (ActivityTaskManager's START line) to each startmeasure
# marker, the phases between them, and the slowest statements of /sql slow (over 5 ms, as the app's core records them).

LINE = re.compile(r"^(\d\d-\d\d \d\d:\d\d:\d\d\.\d\d\d)\s+(\d+)\s+\d+\s+\w\s+(\S[^:]*?)\s*: (.*)$")
START_PROC = re.compile(r"^Start proc (\d+):chat\.simplex\.app/")
MARKERS = [
    "db open start",
    "db open end",
    "startChat start",
    "apiGetChats start",
    "core apiGetChats start",
    "core apiGetChats end",
    "apiGetChats decoded",
    "apiGetChats end",
    "chats updated",
    "rows drawn",
    "apiStartChat start",
    "apiStartChat end",
]
PHASES = [
    ("process and core library", None, "db open start"),
    ("database open and migrations", "db open start", "db open end"),
    ("user and operators", "db open end", "startChat start"),
    ("network config, users, address, TTL", "startChat start", "apiGetChats start"),
    ("apiGetChats: to the IO thread", "apiGetChats start", "core apiGetChats start"),
    ("apiGetChats: core call", "core apiGetChats start", "core apiGetChats end"),
    ("apiGetChats: JSON decode", "core apiGetChats end", "apiGetChats decoded"),
    ("apiGetChats: return to main", "apiGetChats decoded", "apiGetChats end"),
    ("updateChats", "apiGetChats end", "chats updated"),
    ("first composition with rows", "chats updated", "rows drawn"),
    ("launch to rows", None, "rows drawn"),
    ("launch to rows without the core call", None, None),
    ("apiStartChat (subscriptions start)", "apiStartChat start", "apiStartChat end"),
]


def stamp(s):
    return datetime.datetime.strptime("2026-" + s, "%Y-%m-%d %H:%M:%S.%f")


# Only the markers of the process started for the launch: logcat can still hold lines of the process before it.
def times(path):
    launch, proc, marks, notes = None, None, {}, []
    with open(path, errors="replace") as f:
        for line in f:
            m = LINE.match(line)
            if not m:
                continue
            t, pid, tag, msg = stamp(m.group(1)), m.group(2), m.group(3), m.group(4)
            if launch is None and tag == "ActivityTaskManager" and msg.startswith("START u0") and "chat.simplex.app" in msg:
                launch = t
            elif launch is not None and proc is None and tag == "ActivityManager" and START_PROC.match(msg):
                proc = START_PROC.match(msg).group(1)
            elif tag == "startmeasure" and launch is not None and pid == proc:
                for name in MARKERS:
                    if msg.startswith(name) and name not in marks:
                        marks[name] = t
                        if msg != name:
                            notes.append(msg)
            elif tag == "ActivityTaskManager" and msg.startswith("Displayed chat.simplex.app"):
                notes.append(msg)
    if launch is None:
        return None, notes
    return {k: (v - launch).total_seconds() for k, v in marks.items()}, notes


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


def slow_lists(path):
    try:
        with open(path) as f:
            j = json.load(f)
    except (OSError, ValueError):
        return None

    def find(o, key):
        if isinstance(o, dict):
            if key in o:
                return o[key]
            for v in o.values():
                r = find(v, key)
                if r is not None:
                    return r
        return None

    return find(j, "chatQueries") or [], find(j, "agentQueries") or []


def slow_table(qs, n):
    rows = []
    for q in qs:
        s = q.get("queryStats", {})
        count, avg, mx = s.get("count", 0), s.get("timeAvg", 0), s.get("timeMax", 0)
        rows.append((count * avg / 1000, count, avg / 1000, mx / 1000, len(s.get("errs") or {}), " ".join(q.get("query", "").split())))
    rows.sort(reverse=True)
    out = ["| total ms | count | avg ms | max ms | errors | statement |", "|---|---|---|---|---|---|"]
    for total, count, avg, mx, errs, sql in rows[:n]:
        out.append("| %.0f | %d | %.1f | %.1f | %d | `%s` |" % (total, count, avg, mx, errs, sql[:300].replace("|", "\\|")))
    return out


def main():
    out_dir, builds = sys.argv[1], sys.argv[2:]
    lines = ["# App start with the database of #8314", "", "Seconds; start 1 is the first after the install, starts 2-4 the cold starts after it."]
    rows, notes_all = {}, []
    for build in builds:
        rows[build] = []
        for i in range(1, 5):
            log = os.path.join(out_dir, build, "start-%d" % i, "logcat.txt")
            rel, notes = times(log) if os.path.exists(log) else (None, [])
            notes_all += ["%s start %d: %s" % (build, i, n) for n in notes]
            rows[build].append(phases(rel) if rel is not None else [None] * len(PHASES))
        cold = rows[build][1:]
        median = []
        for k in range(len(PHASES)):
            vals = [r[k] for r in cold if r[k] is not None]
            median.append(statistics.median(vals) if vals else None)
        rows[build].append(median)
    lines += ["", "| phase | " + " | ".join("%s start 1 | %s median 2-4" % (b, b) for b in builds) + " |", "|---|" + "---|---|" * len(builds)]
    for k, (name, _, _) in enumerate(PHASES):
        lines.append("| %s | %s |" % (name, " | ".join("%s | %s" % (fmt(rows[b][0][k]), fmt(rows[b][4][k])) for b in builds)))
    for build in builds:
        lines += ["", "%s, each start:" % build, "", "| phase | 1 | 2 | 3 | 4 |", "|---|---|---|---|---|"]
        for k, (name, _, _) in enumerate(PHASES):
            lines.append("| %s | %s |" % (name, " | ".join(fmt(rows[build][i][k]) for i in range(4))))
    lines += ["", "Marker details:", ""] + ["- " + n for n in notes_all]
    for build in builds:
        for i in (1, 2, 3, 4):
            sl = slow_lists(os.path.join(out_dir, build, "start-%d" % i, "sql-slow.json"))
            if sl is None:
                lines += ["", "## %s, start %d: no /sql slow output" % (build, i)]
                continue
            chat, agent = sl
            lines += ["", "## %s, start %d: /sql slow, chat database, %d statements" % (build, i, len(chat)), ""] + slow_table(chat, 20)
            lines += ["", "## %s, start %d: /sql slow, agent database, %d statements" % (build, i, len(agent)), ""] + slow_table(agent, 5)
    with open(os.path.join(out_dir, "report.md"), "w") as f:
        f.write("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
