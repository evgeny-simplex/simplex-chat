#!/usr/bin/env python3

# Summarizes the rows of PictureBenchTest's case memory-release, one app process each, from standard input:
# the median of the processes and, in brackets, the worst of them.
# Usage: python3 scripts/ci/android/memory-release.py < rows

import statistics
import sys
from collections import defaultdict

DECODERS = {
    "master": "master's BitmapFactory",
    "core": "core",
    "core-purge": "core, mallopt(M_PURGE) when the queue empties",
    "core-purge-all": "core, mallopt(M_PURGE_ALL) when the queue empties",
}
SCENARIOS = {
    "whole": "each picture whole, master's within 4320, and its preview, as the run of 18 Dec",
    "shown": "each picture in its row and full screen and its preview, in the boxes of this build, and master's as master decoded them, with its file's bytes kept",
}
GROUPS = ["scudo:secondary", "scudo:primary", "dalvik", "other"]
PASSES = {"1": "pictures kept, as while a chat shows them", "2": "the same pictures again, each freed after its decode"}

rows = defaultdict(list)
unparsed = []
for line in sys.stdin:
    cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
    if cells[0] in ("rss", "mapping", "step", "release"):
        rows[cells[0]].append(cells[1:])
    elif line.strip():
        unparsed.append(line.rstrip("\n"))


def spread(values, digits=1):
    return f"{statistics.median(values):.{digits}f} ({max(values):.{digits}f})" if values else "—"


def mb(kb):
    return kb / 1024


for scenario, title in SCENARIOS.items():
    print(f"#### {title}\n")
    print("| Decoder | Processes | RSS after, MB | Its median − master's | Peak RSS, MB | Its median − master's | RSS added, MB | "
          + " | ".join(f"{group} added, MB" for group in GROUPS) + " | Releases per process | Their total, ms | The longest, ms | mallopt returned |")
    print("|---" * (11 + len(GROUPS)) + "|")
    medians = {}
    for decoder, label in DECODERS.items():
        rss = [r for r in rows["rss"] if r[0] == scenario and r[1] == decoder]
        if not rss:
            continue
        after = [mb(int(r[4])) for r in rss]
        peak = [mb(int(r[5])) for r in rss]
        medians[decoder] = (statistics.median(after), statistics.median(peak))
        master = medians.get("master")
        added = [mb(int(r[4]) - int(r[3])) for r in rss]
        groups = []
        for group in GROUPS:
            kb = defaultdict(dict)
            for r in rows["mapping"]:
                if r[0] == scenario and r[1] == decoder and r[4] == group:
                    kb[r[2]][r[3]] = int(r[5])
            groups.append(spread([mb(phases.get("after", 0) - phases.get("start", 0)) for phases in kb.values()]))
        releases = [r for r in rows["release"] if r[0] == scenario and r[1] == decoder]
        returned = sorted({value for r in releases for value in r[6].split()})
        print(f"| {label} | {len(rss)} | {spread(after)} | {'—' if master is None or decoder == 'master' else f'{medians[decoder][0] - master[0]:+.1f}'} | {spread(peak)} | "
              f"{'—' if master is None or decoder == 'master' else f'{medians[decoder][1] - master[1]:+.1f}'} | {spread(added)} | " + " | ".join(groups)
              + f" | {spread([int(r[3]) for r in releases], 0)} | {spread([float(r[4]) for r in releases], 2)} | {spread([float(r[5]) for r in releases], 2)} | {' '.join(returned) or '—'} |")
    print()
    for pass_, caption in PASSES.items():
        steps = [r for r in rows["step"] if r[0] == scenario and r[3] == pass_]
        names = list(dict.fromkeys(r[4] for r in steps))
        print(f"Decode time, ms, pass {pass_}: {caption}\n")
        print("| Step | " + " | ".join(DECODERS.values()) + " |")
        print("|---" * (1 + len(DECODERS)) + "|")
        for name in names + ["all steps"]:
            cells = []
            for decoder in DECODERS:
                if name == "all steps":
                    totals = defaultdict(float)
                    for r in steps:
                        if r[1] == decoder:
                            totals[r[2]] += float(r[5])
                    cells.append(spread(list(totals.values())))
                else:
                    cells.append(spread([float(r[5]) for r in steps if r[1] == decoder and r[4] == name]))
            print(f"| {name} | " + " | ".join(cells) + " |")
        print()

for line in unparsed:
    print(line)
