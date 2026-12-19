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

def nearest_rank(values, p):
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(len(ordered) * p))]


print("### time from a row's first render without its picture to the render that shows it\n")
print("All rounds pooled. master decodes previews and pictures on the main thread during the render, so its rows show them at the first render and are not measured.\n")
print("| variant | kind | rows | median, ms | p95, ms | max, ms | not shown by the end |")
print("|---|---|---|---|---|---|---|")
for (scenario, variant), rs in results.items():
    for kind in ("preview", "picture"):
        values = [lag for r in rs for lag in r.get("lags", {}).get(kind, [])]
        not_shown = sum(r.get("lags", {}).get(kind + "NotShown", 0) for r in rs)
        if values:
            print(f"| {variant} | {kind} | {len(values)} | {nearest_rank(values, 0.5):.1f} | {nearest_rank(values, 0.95):.1f} | {max(values):.1f} | {not_shown} |")
        else:
            print(f"| {variant} | {kind} | 0 | – | – | – | {not_shown} |")
print()

print("### a picture's wait for one of the two decode slots, and its decode\n")
print("| variant | decodes | wait median, ms | wait p95, ms | wait max, ms | decode median, ms | decode p95, ms | decode max, ms |")
print("|---|---|---|---|---|---|---|---|")
for (scenario, variant), rs in results.items():
    waits = [w for r in rs for w in r.get("lags", {}).get("waitMs", [])]
    decodes = [d for r in rs for d in r.get("lags", {}).get("decodeMs", [])]
    if waits:
        print(f"| {variant} | {len(waits)} | {nearest_rank(waits, 0.5):.1f} | {nearest_rank(waits, 0.95):.1f} | {max(waits):.1f} | {nearest_rank(decodes, 0.5):.1f} | {nearest_rank(decodes, 0.95):.1f} | {max(decodes):.1f} |")
print()

print("### pictures shown over 1 s after their placeholder, and pictures not shown by the end\n")
print("Seconds from the start of the scroll. A row's file is its item id and its decode box; cancels are its decodes cancelled before the picture was shown.\n")
print("| variant | round | file, box | placeholder, s | shown, s | lag, ms | cancels | wait, ms | decode, ms | visible at the end |")
print("|---|---|---|---|---|---|---|---|---|---|")
for (scenario, variant), rs in results.items():
    for i, r in enumerate(rs, 1):
        lags = r.get("lags", {})
        start = r.get("passEndsS", [0])[0]
        visible = {str(v) for v in r.get("visibleAtEnd", [])}
        for e in lags.get("long", []):
            print(f"| {variant} | {i} | {e['file']} | {e['startS'] - start:.2f} | {e['shownS'] - start:.2f} | {e['lagMs']:.0f} | {e['cancels']} | {e['waitMs']:.0f} | {e['decodeMs']:.0f} | {'yes' if e['file'].split()[0] in visible else 'no'} |")
        for e in lags.get("notShown", []):
            other = sorted(f.split()[1] for f in lags.get("shownFiles", []) if f.split()[0] == e['file'].split()[0])
            shown = f"shown in {', '.join(other)}" if other else "–"
            print(f"| {variant} | {i} | {e['file']} | {e['startS'] - start:.2f} | {shown} | – | {e['cancels']} | – | – | {'yes' if e['file'].split()[0] in visible else 'no'} |")
print()

print("### ends of the scroll passes, seconds from the start of the scroll, and the items visible at the end\n")
print("| variant | round | oldest reached, newest reached, oldest reached, newest reached | visible at the end |")
print("|---|---|---|---|")
for (scenario, variant), rs in results.items():
    for i, r in enumerate(rs, 1):
        ends = r.get("passEndsS", [])
        if ends:
            print(f"| {variant} | {i} | " + ", ".join(f"{t - ends[0]:.2f}" for t in ends[1:]) + f" | {', '.join(str(v) for v in r.get('visibleAtEnd', []))} |")
print()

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
