#!/usr/bin/env python3

# Summarizes the results of scripts/ci/ios-sim/picture-bench.sh: the median of the rounds and, in brackets, the worst.
# Usage: python3 scripts/ci/ios-sim/picture-bench.py <output dir> <PNG dir>

import json
import pathlib
import statistics
import sys

out, pictures = map(pathlib.Path, sys.argv[1:3])
VARIANTS = {
    "master": "master",
    "branch-64": "branch, previews within 64 MiB, as built",
    "branch-128": "branch, previews within 128 MiB",
    "branch-count": "branch, 1,000 previews counted only, as master",
}
SCENARIOS = {
    "previews": "Files not received: the previews only",
    "loaded": "Files received: the pictures, and their previews until they are shown",
}

scrolls = {}
shares = {}
for path in sorted(out.glob("*.json")):
    result = json.loads(path.read_text())
    if result["test"] == "scroll":
        scrolls.setdefault((result["scenario"], result["variant"]), []).append(result)
    else:
        shares.setdefault(result["variant"], []).append({p["picture"]: p for p in result["pictures"]})


def spread(values, digits=1):
    return f"{statistics.median(values):.{digits}f} ({max(values):.{digits}f})" if values else "—"


def delta(values, base, digits=1):
    return f"{statistics.median(values) - statistics.median(base):+.{digits}f}" if values and base else "—"


print("### Scrolling a chat of 200 received pictures in an iPhone 17 simulator\n")
print("Median of the rounds, the worst round in brackets. Memory is phys_footprint, sampled every millisecond from before the list is filled;"
      " a step is one scroll by 80 points with its layout, twice to the oldest picture and back.\n")
columns = [("peakMiB", "Peak, MiB"), ("endMiB", "End of the scroll, MiB"), ("stepMedianMs", "Step median, ms"), ("stepP95Ms", "Step p95, ms"), ("stepMaxMs", "Step max, ms")]
for scenario, title in SCENARIOS.items():
    print(f"#### {title}\n")
    print("| App | Rounds | " + " | ".join(f"{name} | − master" for _, name in columns) + " | Sandbox dirty, MiB |")
    print("|---" * (3 + 2 * len(columns)) + "|")
    base = scrolls.get((scenario, "master"), [])
    for variant, label in VARIANTS.items():
        results = scrolls.get((scenario, variant), [])
        if not results:
            continue
        cells = []
        for key, _ in columns:
            values = [r[key] for r in results]
            cells += [spread(values), "—" if variant == "master" else delta(values, [r[key] for r in base])]
        print(f"| {label} | {len(results)} | " + " | ".join(cells) + f" | {spread([r['sandboxDirtyMiB'] for r in results])} |")
    print()


def png_size(name):
    with open(pictures / f"{name}.png", "rb") as f:
        header = f.read(24)
    return int.from_bytes(header[16:20], "big"), int.from_bytes(header[20:24], "big")


def values(variant, name, key):
    return [round_[name][key] for round_ in shares.get(variant, []) if name in round_]


def peaks(variant, name):
    return [round_[name]["peakMiB"] - round_[name]["beforeMiB"] for round_ in shares.get(variant, []) if name in round_]


names = sorted({name for rounds in shares.values() for round_ in rounds for name in round_})
if names:
    print("### Preparing very large shared PNGs as the share extension prepares them, in the same simulator\n")
    print("The branch: chat_prepare_image of the file with shareMemoryMB 64, so a call of 48 MiB, fitted within 2000, then the picture saved;"
          " master: ImageIO's thumbnail within 2000, then its picture saved and its preview, each resized by master's core (saveImage, resizeImageToStrSize)."
          " Peak is phys_footprint above the footprint before the picture, sampled every millisecond. Median of the rounds, the worst round in brackets.\n")
    print("| Picture | Size | Master, ms | Branch, ms | Branch / master | Master's peak, MiB | Branch's peak, MiB | Branch − master, MiB | Master's result | Branch's result |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    gaps = []
    for name in names:
        width, height = png_size(name)
        master_ms, branch_ms = values("master", name, "ms"), values("branch", name, "ms")
        master_peak, branch_peak = peaks("master", name), peaks("branch", name)
        ratio = f"{statistics.median(branch_ms) / statistics.median(master_ms):.2f}" if master_ms and branch_ms else "—"
        outcomes = [", ".join(sorted(set(values(variant, name, "outcome")))) or "—" for variant in ("master", "branch")]
        print(f"| {name} | {width} × {height} | {spread(master_ms, 0)} | {spread(branch_ms, 0)} | {ratio} | {spread(master_peak)} | {spread(branch_peak)} | {delta(branch_peak, master_peak)} | {outcomes[0]} | {outcomes[1]} |")
        if master_peak and branch_peak and statistics.median(branch_peak) > statistics.median(master_peak):
            gaps.append(f"{name}: peak {delta(branch_peak, master_peak)} MiB")
        if master_ms and branch_ms and statistics.median(branch_ms) > statistics.median(master_ms):
            gaps.append(f"{name}: time {statistics.median(branch_ms) / statistics.median(master_ms):.2f} of master's")
    print()
    print("Above master: " + ("; ".join(gaps) if gaps else "none") + "\n")
