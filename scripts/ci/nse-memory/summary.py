import csv
import json
import re
import statistics
import sys
from pathlib import Path

UNITS = {"": 1, "B": 1, "K": 1024, "KB": 1024, "M": 1024**2, "MB": 1024**2, "G": 1024**3, "GB": 1024**3}
POINTS = ["cold-active", "cold-suspended", "warm-active", "warm-suspended"]


def size(text):
    m = re.fullmatch(r"([\d.]+)\s*([KMG]?B?)", text.strip())
    return round(float(m.group(1)) * UNITS[m.group(2)]) if m else None


def read_time(path):
    return int(path.read_text().strip()) if path.exists() and path.read_text().strip() else None


def samples(run):
    path = run / "samples.csv"
    if not path.exists():
        return []
    with path.open() as f:
        return [{k: int(v) for k, v in row.items()} for row in csv.DictReader(f)]


def at(rows, t):
    before = [r for r in rows if r["epoch_ms"] <= t]
    return before[-1]["phys_footprint"] if before else None


def peak(rows, t0, t1):
    values = [r["phys_footprint"] for r in rows if (t0 is None or r["epoch_ms"] >= t0) and (t1 is None or r["epoch_ms"] < t1)]
    return max(values) if values else None


def vmmap_summary(path):
    regions, totals = {}, {}
    if not path.exists():
        return regions, totals
    num = r"(\d[\d.]*[KMG]?)"
    for line in path.read_text(errors="replace").splitlines():
        m = re.match(r"Physical footprint( \(peak\))?:\s+(\S+)", line)
        if m:
            totals["peak" if m.group(1) else "footprint"] = size(m.group(2))
            continue
        m = re.match(rf"^(\S.*?)\s+{num}\s+{num}\s+{num}\s+{num}\s", line)
        if m and not line.startswith(("REGION", "=", " ")):
            regions[m.group(1).strip()] = {"virtual": size(m.group(2)), "resident": size(m.group(3)), "dirty": size(m.group(4)), "swapped": size(m.group(5))}
    return regions, totals


def footprint_categories(path):
    categories = {}
    if not path.exists():
        return categories
    unit = r"([\d.]+ [KMG]?B)"
    for line in path.read_text(errors="replace").splitlines():
        m = re.match(rf"^\s*{unit}\s+{unit}\s+{unit}\s+(\d+)\s+(.+)$", line)
        if m:
            categories[m.group(5).strip()] = size(m.group(1).replace(" ", ""))
    return categories


def rts_stats(path):
    if not path.exists():
        return None
    gcs = []
    for line in path.read_text(errors="replace").splitlines():
        m = re.match(r"^\s*(\d+)\s+(\d+)\s+(\d+)\s+[\d.]+\s+[\d.]+\s+[\d.]+\s+[\d.]+\s+\d+\s+\d+\s+\(Gen:\s*(\d+)\)", line)
        if m:
            gcs.append({"alloc": int(m.group(1)), "copied": int(m.group(2)), "live": int(m.group(3)), "gen": int(m.group(4))})
    if not gcs:
        return {"gcs": 0}
    return {"gcs": len(gcs), "major_gcs": sum(g["gen"] > 0 for g in gcs), "max_live": max(g["live"] for g in gcs),
            "last_live": gcs[-1]["live"], "allocated": sum(g["alloc"] for g in gcs)}


def run_metrics(run):
    rows = samples(run)
    times = {name: read_time(run / f"{name}.time") for name in ["push1", "push2"] + POINTS}
    status = (run / "status").read_text().strip() if (run / "status").exists() else "unknown"
    m = {"status": status, "samples": len(rows), "rts": (run / "rts.txt").read_text().strip() if (run / "rts.txt").exists() else ""}
    m["rts_stats"] = rts_stats(run / "rts-stats.txt")
    if rows:
        m["cold_peak"] = peak(rows, None, times["push2"])
        m["warm_peak"] = peak(rows, times["push2"], None) if times["push2"] else None
        m["lifetime_max"] = rows[-1]["lifetime_max_phys_footprint"]
        m["first_sample_ms_after_push"] = rows[0]["epoch_ms"] - times["push1"] if times["push1"] else None
        for p in POINTS:
            m[p.replace("-", "_")] = at(rows, times[p]) if times[p] else None
    m["vmmap"] = {p: vmmap_summary(run / f"{p}.vmmap-summary.txt")[0] for p in POINTS}
    m["vmmap_totals"] = {p: vmmap_summary(run / f"{p}.vmmap-summary.txt")[1] for p in POINTS}
    m["footprint"] = {p: footprint_categories(run / f"{p}.footprint.txt") for p in POINTS}
    return m


def mib(v):
    return "" if v is None else f"{v / 1024**2:.2f}"


def stats(values):
    values = [v for v in values if v is not None]
    if not values:
        return None
    return {"n": len(values), "median": statistics.median(values), "min": min(values), "max": max(values),
            "stdev": statistics.stdev(values) if len(values) > 1 else 0.0}


def main():
    out = Path(sys.argv[1])
    runs = {}
    for label_dir in sorted((out / "runs").iterdir()):
        runs[label_dir.name] = {r.name: run_metrics(r) for r in sorted(label_dir.iterdir(), key=lambda p: int(p.name))}
    (out / "summary.json").write_text(json.dumps(runs, indent=1))
    labels = list(runs)
    all_runs = runs
    runs = {label: {n: r for n, r in rs.items() if r["rts_stats"] is None} for label, rs in all_runs.items()}
    metrics = ["cold_active", "cold_peak", "cold_suspended", "warm_active", "warm_peak", "warm_suspended", "lifetime_max"]
    print("## Footprint of the notification service extension, MiB (median, min-max, stdev; n runs without -S)\n")
    print("| metric | " + " | ".join(labels) + " |")
    print("|---" * (len(labels) + 1) + "|")
    for k in metrics:
        cells = []
        for label in labels:
            s = stats([r.get(k) for r in runs[label].values()])
            cells.append("" if s is None else f"{mib(s['median'])} ({mib(s['min'])}-{mib(s['max'])}, sd {mib(s['stdev'])}; n {s['n']})")
        print(f"| {k} | " + " | ".join(cells) + " |")
    print("\n## Runs with RTS statistics (-S)\n")
    print("| label | round | GHCRTS | cold_active | cold_peak | GCs | major GCs | max live | last live | allocated |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    for label in labels:
        for n, r in all_runs[label].items():
            s = r["rts_stats"]
            if s is not None:
                print(f"| {label} | {n} | {r['rts']} | {mib(r.get('cold_active'))} | {mib(r.get('cold_peak'))} | {s.get('gcs')} | {s.get('major_gcs', '')} | {mib(s.get('max_live'))} | {mib(s.get('last_live'))} | {mib(s.get('allocated'))} |")
    print("\n## Run status\n")
    for label in labels:
        print(f"- {label}: " + ", ".join(f"{n}: {r['status']}" for n, r in all_runs[label].items()))
    for point in ["cold-active", "cold-suspended"]:
        print(f"\n## vmmap dirty size by region type at {point}, MiB (median)\n")
        types = sorted({t for label in labels for r in runs[label].values() for t in r["vmmap"][point]})
        print("| region type | " + " | ".join(labels) + " |")
        print("|---" * (len(labels) + 1) + "|")
        for t in types:
            cells = []
            for label in labels:
                s = stats([r["vmmap"][point].get(t, {}).get("dirty") for r in runs[label].values()])
                cells.append("" if s is None else mib(s["median"]))
            if any(c not in ("", "0.00") for c in cells):
                print(f"| {t} | " + " | ".join(cells) + " |")
        print(f"\n## footprint dirty size by category at {point}, MiB (median)\n")
        cats = sorted({c for label in labels for r in runs[label].values() for c in r["footprint"][point]})
        print("| category | " + " | ".join(labels) + " |")
        print("|---" * (len(labels) + 1) + "|")
        for c in cats:
            cells = []
            for label in labels:
                s = stats([r["footprint"][point].get(c) for r in runs[label].values()])
                cells.append("" if s is None else mib(s["median"]))
            if any(x not in ("", "0.00") for x in cells):
                print(f"| {c} | " + " | ".join(cells) + " |")


main()
