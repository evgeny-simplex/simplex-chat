import csv
import json
import re
import statistics
import sys
from pathlib import Path

UNITS = {"": 1, "B": 1, "K": 1024, "KB": 1024, "M": 1024**2, "MB": 1024**2, "G": 1024**3, "GB": 1024**3, "T": 1024**4, "TB": 1024**4}
POINTS = ["launched", "started", "handled", "suspended"]
CYCLE = re.compile(r"(handled|suspended)(\d+)")
MINCORE = {"modified": 0x4, "resident": 0x1}
OPS = {"peak_start": ("starting", "handling"), "peak_handle": ("handling", "suspending")}


def size(text):
    m = re.fullmatch(r"([\d.]+)\s*([KMGT]?B?)", text.strip())
    return round(float(m.group(1)) * UNITS[m.group(2)]) if m else None


def samples(run):
    path = run / "samples.csv"
    if not path.exists():
        return []
    with path.open() as f:
        return [{k: int(v) for k, v in row.items()} for row in csv.DictReader(f)]


def vmmap_summary(path):
    regions, totals = {}, {}
    if not path.exists():
        return regions, totals
    num = r"(\d[\d.]*[KMGT]?)"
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


def core_pages(run, point):
    pages = {}
    path = run / "segments.txt"
    if not path.exists():
        return pages
    for line in path.read_text().splitlines():
        segment, _, _, page = line.split()
        vec = run / f"{point}.{segment}.mincore"
        if vec.exists():
            states = vec.read_bytes()
            for state, bit in MINCORE.items():
                pages[f"{segment} {state}"] = sum((b & bit) != 0 for b in states) * int(page)
    return pages


def marks(run):
    path = run / "harness.log"
    found = {}
    if path.exists():
        for line in path.read_text(errors="replace").splitlines():
            m = re.match(r"^MARK (\w+) (\d+)$", line)
            if m:
                found[m.group(1)] = int(m.group(2))
    return found


def cycle_key(point):
    m = CYCLE.fullmatch(point)
    return int(m.group(2)), m.group(1)


def cycle_points(names):
    return sorted({p for p in names if CYCLE.fullmatch(p)}, key=cycle_key)


def window(rows, t0, t1):
    values = [r["phys_footprint"] for r in rows if t0 <= r["epoch_ms"] < t1]
    return (statistics.median(values), max(values)) if values else (None, None)


def run_metrics(run):
    rows = samples(run)
    times = marks(run)
    m = {"status": (run / "status").read_text().strip() if (run / "status").exists() else "unknown",
         "rts": (run / "rts.txt").read_text().strip() if (run / "rts.txt").exists() else "",
         "samples": len(rows), "rts_stats": rts_stats(run / "rts-stats.txt")}
    points = POINTS + cycle_points(times)
    if rows:
        ordered = sorted(times, key=times.get)
        for p, q in zip(ordered, ordered[1:]):
            if p in points:
                m[f"at_{p}"] = window(rows, times[p] + 500, times[q])[0]
        for name, (p, q) in OPS.items():
            if p in times and q in times:
                m[name] = window(rows, times[p], times[q])[1]
        m["lifetime_max"] = rows[-1]["lifetime_max_phys_footprint"]
        if m.get("at_started") is not None and m.get("at_launched") is not None:
            m["start_increment"] = m["at_started"] - m["at_launched"]
        if m.get("at_handled") is not None and m.get("at_started") is not None:
            m["handle_increment"] = m["at_handled"] - m["at_started"]
    m["vmmap"] = {p: vmmap_summary(run / f"{p}.vmmap-summary.txt")[0] for p in points}
    m["footprint"] = {p: footprint_categories(run / f"{p}.footprint.txt") for p in points}
    m["pages"] = {p: core_pages(run, p) for p in points}
    return m


def mib(v):
    return "" if v is None else f"{v / 1024**2:.2f}"


def stats(values):
    values = [v for v in values if v is not None]
    if not values:
        return None
    return {"n": len(values), "median": statistics.median(values), "min": min(values), "max": max(values),
            "stdev": statistics.stdev(values) if len(values) > 1 else 0.0}


def table(title, keys, labels, runs, value):
    print(f"\n## {title}\n")
    print("| | " + " | ".join(labels) + " |")
    print("|---" * (len(labels) + 1) + "|")
    for k in keys:
        cells = []
        for label in labels:
            s = stats([value(r, k) for r in runs[label].values()])
            cells.append("" if s is None else mib(s["median"]))
        if any(c not in ("", "0.00") for c in cells):
            print(f"| {k} | " + " | ".join(cells) + " |")


def main():
    out = Path(sys.argv[1])
    all_runs = {}
    for label_dir in sorted((out / "runs").iterdir()):
        all_runs[label_dir.name] = {r.name: run_metrics(r) for r in sorted(label_dir.iterdir(), key=lambda p: int(p.name))}
    (out / "summary.json").write_text(json.dumps(all_runs, indent=1))
    labels = list(all_runs)
    runs = {label: {n: r for n, r in rs.items() if r["rts_stats"] is None and r["status"] == "ok"} for label, rs in all_runs.items()}
    cycles = cycle_points(p for rs in all_runs.values() for r in rs.values() for p in r["pages"])
    metrics = ["at_launched", "peak_start", "at_started", "peak_handle", "at_handled", "at_suspended"] + [f"at_{p}" for p in cycles] + ["lifetime_max", "start_increment", "handle_increment"]
    print("## Footprint of the notification flow, MiB: median (min-max, sd; n runs with status ok, without -S)\n")
    print("| metric | " + " | ".join(labels) + " |")
    print("|---" * (len(labels) + 1) + "|")
    for k in metrics:
        cells = []
        for label in labels:
            s = stats([r.get(k) for r in runs[label].values()])
            cells.append("" if s is None else f"{mib(s['median'])} ({mib(s['min'])}-{mib(s['max'])}, sd {mib(s['stdev'])}; n {s['n']})")
        print(f"| {k} | " + " | ".join(cells) + " |")
    print("\n## Runs with RTS statistics (-S)\n")
    print("| label | round | RTS options | at_started | at_handled | lifetime_max | GCs | major GCs | max live | last live | allocated |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for label in labels:
        for n, r in all_runs[label].items():
            s = r["rts_stats"]
            if s is not None:
                print(f"| {label} | {n} | {r['rts']} | {mib(r.get('at_started'))} | {mib(r.get('at_handled'))} | {mib(r.get('lifetime_max'))} | {s.get('gcs')} | {s.get('major_gcs', '')} | {mib(s.get('max_live'))} | {mib(s.get('last_live'))} | {mib(s.get('allocated'))} |")
    print("\n## Run status\n")
    for label in labels:
        print(f"- {label}: " + ", ".join(f"{n}: {r['status']}" for n, r in all_runs[label].items()))
    for point in POINTS + cycles:
        types = sorted({t for label in labels for r in runs[label].values() for t in r["vmmap"].get(point, {})})
        if types:
            table(f"vmmap dirty size by region type at {point}, MiB (median)", types, labels, runs, lambda r, k: r["vmmap"].get(point, {}).get(k, {}).get("dirty"))
        cats = sorted({c for label in labels for r in runs[label].values() for c in r["footprint"].get(point, {})})
        if cats:
            table(f"footprint dirty size by category at {point}, MiB (median)", cats, labels, runs, lambda r, k: r["footprint"].get(point, {}).get(k))
        kinds = sorted({k for label in labels for r in runs[label].values() for k in r["pages"].get(point, {})})
        if kinds:
            table(f"pages of the core image by mincore state at {point}, MiB (median)", kinds, labels, runs, lambda r, k: r["pages"].get(point, {}).get(k))


main()
