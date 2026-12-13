import datetime
import os
import re
import sys

MARK = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\s+\S+\s+SimpleX\[\d+:[0-9a-fA-F]+\]\s+\[chat\.simplex\.app:startmeasure\]\s+(.*)$")
STEP = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+) (begin|end) (\S+)$")
STEPS = ["cold_start", "list_scroll", "open_chat", "chat_scroll", "burst", "burst_app_stopped"]


def stamp(s):
    return datetime.datetime.strptime(s[:26], "%Y-%m-%d %H:%M:%S.%f")


def read(pass_dir):
    marks = []
    path = os.path.join(pass_dir, "markers.log")
    if os.path.exists(path):
        for line in open(path, errors="replace"):
            m = MARK.match(line.rstrip("\n"))
            if m:
                marks.append((stamp(m.group(1)), m.group(2)))
    steps = {}
    path = os.path.join(pass_dir, "steps.log")
    if os.path.exists(path):
        for line in open(path):
            m = STEP.match(line.rstrip("\n"))
            if m:
                steps.setdefault(m.group(3), {})[m.group(2)] = stamp(m.group(1))
    launch = None
    path = os.path.join(pass_dir, "launch.txt")
    if os.path.exists(path):
        launch = stamp(open(path).read().split(" ", 1)[1].strip())
    return marks, steps, launch


def first(marks, prefix, since):
    for t, msg in marks:
        if t >= since and msg.startswith(prefix):
            return t
    return None


def secs(a, b):
    return None if a is None or b is None else (b - a).total_seconds()


def fmt(v, unit="s"):
    if v is None:
        return "-"
    return "%.2f %s" % (v, unit) if unit == "s" else "%d %s" % (v, unit)


def sender(pass_dir, step):
    path = os.path.join(pass_dir, step + ".log")
    if not os.path.exists(path):
        return "no sender log"
    return " ".join(line.strip() for line in open(path) if line.strip())


def frames(marks, a, b):
    gaps = [int(msg.split("=", 1)[1]) for t, msg in marks if msg.startswith("long frame ms=") and a <= t <= b]
    return len(gaps), sum(gaps), max(gaps) if gaps else 0


def report(pass_dir):
    marks, steps, launch = read(pass_dir)
    lines = ["| step | duration | detail | long frames | long frame time | longest |", "|---|---|---|---|---|---|"]
    for step in STEPS:
        s = steps.get(step, {})
        a, b = s.get("begin"), s.get("end")
        if a is None or b is None:
            lines.append("| %s | - | not run | - | - | - |" % step)
            continue
        detail = ""
        if step == "cold_start":
            detail = "launch to rows %s" % fmt(secs(launch, first(marks, "rows drawn", launch or a)))
        elif step == "open_chat":
            opened = first(marks, "open chat start", a)
            detail = "tap to open %s, open to items drawn %s" % (fmt(secs(a, opened)), fmt(secs(opened, first(marks, "chat items drawn", opened or a))))
        elif step == "burst":
            detail = "to first burst item drawn %s, to the 100th %s; %s" % (fmt(secs(a, first(marks, "burst drawn", a))), fmt(secs(a, first(marks, "burst drawn n=100", a))), sender(pass_dir, step))
        elif step == "burst_app_stopped":
            detail = "app stopped; %s" % sender(pass_dir, step)
        n, total, longest = frames(marks, a, b)
        lines.append("| %s | %s | %s | %d | %s | %s |" % (step, fmt(secs(a, b)), detail, n, fmt(total, "ms"), fmt(longest, "ms")))
    return lines


def main():
    out_dir, builds = sys.argv[1], sys.argv[2:]
    lines = ["# iOS scenario with the seeded chats", "",
             "Long frames: display frames more than twice the frame interval apart, as the app's display link saw them.", ""]
    for build in builds:
        for mode in ("timing", "profile"):
            lines += ["## %s, %s pass" % (build, mode), ""] + report(os.path.join(out_dir, build, mode)) + [""]
    with open(os.path.join(out_dir, "scenario-report.md"), "w") as f:
        f.write("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
