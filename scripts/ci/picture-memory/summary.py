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
