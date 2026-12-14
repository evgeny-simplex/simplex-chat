import json
import re
import statistics
import sys
from pathlib import Path

CORE_CLASS = {"desktop": "ghc heap", "android": "unnamed anonymous rw"}
MARKS = ["started", "rest", "r1 end", "after r1", "r2 end", "after r2"]


def mib(v):
    return None if v is None else v / 2**20


def core_part(platform, sample):
    mem = sample.get("memory", {})
    if platform == "ios":
        region = mem.get("vmmap_regions", {}).get("VM_ALLOCATE")
        return region.get("dirty") if region else None
    c = mem.get("classes", {}).get(CORE_CLASS[platform])
    return c.get("Rss") if c else None


def peak(r):
    if not r:
        return None
    return max(r.get("peak_rss_sampled", 0), r.get("status", {}).get("VmHWM", 0)) or None


def metrics(platform, res):
    m = {}
    samples = {s["mark"]: s for s in res.get("samples", [])}
    for mark in MARKS:
        s = samples.get(mark)
        if s:
            m[f"RSS {mark}"] = mib(s["status"].get("VmRSS"))
            m[f"core part {mark}"] = mib(core_part(platform, s))
            if platform == "desktop":
                heap = s.get("memory", {}).get("classes", {}).get("ghc heap")
                m[f"core part LazyFree {mark}"] = mib(heap.get("LazyFree")) if heap else None
    for rnd in ("r1", "r2"):
        r = res.get(rnd)
        if r:
            m[f"peak {rnd}"] = mib(peak(r))
            m[f"CPU {rnd}, s"] = r.get("cpu_s")
            m[f"receipts {rnd}"] = r.get("receipts")
            m[f"received {rnd}, s"] = r.get("received_s")
    if samples.get("after r2"):
        m["CPU total, s"] = samples["after r2"].get("cpu_s")
    gc = res.get("gc") or {}
    for k in ("gcs", "minor", "major", "gc_cpu"):
        if k in gc:
            m[f"GC {k}"] = gc[k]
    for k in ("max_minor_pause", "max_major_pause"):
        if k in gc:
            m[f"GC {k}, ms"] = gc[k] * 1000
    return m


def fmt(values):
    values = [v for v in values if v is not None]
    if not values:
        return ""
    med = statistics.median(values)
    if len(values) == 1:
        return f"{med:.1f}"
    return f"{med:.1f} ({min(values):.1f} to {max(values):.1f})"


def main():
    root = Path(sys.argv[1])
    sessions = {}
    for path in sorted(root.glob("**/result.json")):
        res = json.loads(path.read_text())
        m = re.search(r"memory-(desktop|android|ios)-(\d+)", str(path))
        if not m:
            continue
        platform, job = m.group(1), int(m.group(2))
        sessions.setdefault(platform, []).append((job, res))
    report = {}
    for platform, items in sorted(sessions.items()):
        print(f"\n## {platform}\n")
        errors = [(job, r["variant"], r.get("error")) for job, r in items if r.get("error")]
        for job, variant, err in errors:
            print(f"- job {job}, {variant}: {err}")
        by_variant = {}
        pairs = {}
        for job, r in items:
            mt = metrics(platform, r)
            by_variant.setdefault(r["variant"], []).append(mt)
            pairs.setdefault((job, (r["order"] - 1) // 2), {})[r["variant"]] = mt
        keys = []
        for ms in by_variant.values():
            for mt in ms:
                for k in mt:
                    if k not in keys:
                        keys.append(k)
        variants = sorted(by_variant)
        print("| metric, MiB unless stated | " + " | ".join(f"{v} (n {len(by_variant[v])})" for v in variants) + " | change - base, paired |")
        print("|---" * (len(variants) + 2) + "|")
        rows = {}
        for k in keys:
            cells = [fmt([mt.get(k) for mt in by_variant[v]]) for v in variants]
            diffs = [p["change"][k] - p["base"][k] for p in pairs.values() if "base" in p and "change" in p and p["base"].get(k) is not None and p["change"].get(k) is not None]
            print(f"| {k} | " + " | ".join(cells) + f" | {fmt(diffs)} |")
            rows[k] = {"variants": {v: [mt.get(k) for mt in by_variant[v]] for v in variants}, "paired_diffs": diffs}
        report[platform] = rows
    (root / "report.json").write_text(json.dumps(report, indent=1))


main()
