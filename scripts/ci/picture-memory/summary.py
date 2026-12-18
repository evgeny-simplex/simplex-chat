import json
import pathlib
import statistics
import sys

columns = [
    ("beforeMB", "before, MB"),
    ("scrollPeakMB", "scroll peak, MB"),
    ("peakMB", "peak, MB"),
    ("endMB", "end, MB"),
    ("afterMB", "closed, MB"),
    ("ledgerPeakMB", "process peak, MB"),
    ("stepMedianMs", "step median, ms"),
    ("stepP95Ms", "step p95, ms"),
    ("stepMaxMs", "step max, ms"),
    ("stepTotalMs", "steps total, ms"),
    ("scrollCpuS", "scroll CPU, s"),
    ("refreshCpuS", "10 refreshes CPU, s"),
]

results = {}
for path in sorted(pathlib.Path(sys.argv[1]).glob("*.json")):
    r = json.loads(path.read_text())
    results.setdefault((r["scenario"], r["variant"]), []).append(r)

print("Medians of the rounds; peak and growth are of phys_footprint, sampled every millisecond from before the list is filled.\n")
for scenario in ("loaded", "previews"):
    rows = [(v, rs) for (s, v), rs in results.items() if s == scenario]
    if not rows:
        continue
    print(f"### {scenario}\n")
    print("| variant | rounds | " + " | ".join(title for _, title in columns) + " | peak − before, MB |")
    print("|---" * (len(columns) + 3) + "|")
    for variant, rs in rows:
        cells = [f"{statistics.median(r[key] for r in rs):.1f}" for key, _ in columns]
        growth = statistics.median(r["peakMB"] - r["beforeMB"] for r in rs)
        print(f"| {variant} | {len(rs)} | " + " | ".join(cells) + f" | {growth:.1f} |")
    print()

ledger_columns = [
    ("ledgerEnd", "frames", "frames at the end"),
    ("ledgerEnd", "frameMB", "frame MiB at the end"),
    ("cellsEnd", "live", "live cells at the end"),
    ("cellsEnd", "reachable", "cells of the scroll view at the end"),
    ("cellsEnd", "hostChildren", "hosts at the end"),
    ("ledgerAfter", "frames", "frames after closing"),
    ("cellsAfter", "live", "live cells after closing"),
    ("ledgerReleased", "frames", "frames after releasing the cells"),
    ("ledgerReleased", "frameMB", "frame MiB after releasing the cells"),
    ("ledgerReleased", "footprintNowMB", "MiB after releasing the cells"),
    ("cellsReleased", "live", "live cells after releasing"),
]

print("### ledger\n")
print("| variant | " + " | ".join(title for _, _, title in ledger_columns) + " |")
print("|---" * (len(ledger_columns) + 1) + "|")
for (scenario, variant), rs in results.items():
    cells = []
    for group, key, _ in ledger_columns:
        values = [r[group][key] for r in rs if group in r and key in r[group]]
        cells.append(f"{statistics.median(values):g}" if values else "–")
    print(f"| {variant} | " + " | ".join(cells) + " |")
print()
