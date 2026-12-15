import json
import os
import statistics
import subprocess
import sys

# Makes the tables of the measurement from the sessions' results: for each session, the GHC eventlog's heap events
# (eventlog.py) and each snapshot's split (breakdown.py); then, per data variant and state, the median of the observe
# sessions' rows with their range, and the rows of the inspect and heaptrack sessions.
# Usage: python3 report.py <results dir> > report.md   (also writes <results dir>/report.json)
# <results dir> holds one directory per session, with session.json: {"variant", "mode", "repeat", "run_url"}.

here = os.path.dirname(os.path.abspath(__file__))
MB = 1024 * 1024
STATES = ["s1", "s2", "s3"]
STATE_NAMES = {"s1": "1: chat list, idle 60 s", "s2": "2: ten chats opened and scrolled", "s3": "3: after messages arrived"}
FILE_ROWS = [
    ("files: core library and GHC runtime", ["files: core library and GHC runtime"]),
    ("files: JVM (libjvm, JDK libraries, modules, CDS)", ["files: JVM (libjvm, JDK libraries, modules, CDS)"]),
    ("files: Skia (skiko)", ["files: Skia (skiko)"]),
    ("files: fonts", ["files: fonts"]),
    ("files: system libraries and data", ["files: system libraries and data"]),
    ("files: other (VLC, databases, jars, other)", ["files: VLC", "files: databases", "files: app jars", "files: other"]),
]
JVM_MMAP_NAMED = {"Class": "JVM metaspace and class space", "Metaspace": "JVM metaspace and class space", "Code": "JVM code cache",
                  "GC": "JVM GC structures", "Thread Stack": "JVM thread stacks"}


def table_rows(b):
    r = b["rows"]
    rows = {}
    rows["JVM heap"] = r.get("JVM heap", 0)
    for cat, name in JVM_MMAP_NAMED.items():
        rows[name] = rows.get(name, 0) + r.get("JVM mmap: " + cat, 0)
    rows["JVM other reservations"] = sum(v for k, v in r.items() if k.startswith("JVM mmap: ") and k[10:] not in JVM_MMAP_NAMED)
    native = r.get("malloc: main arena ([heap])", 0) + r.get("malloc: thread arenas", 0) + r.get("other anonymous", 0)
    jvm_malloc = b["jvm_malloc"] if b["nmt_categories"] else 0
    rows["JVM malloc (NMT)"] = jvm_malloc
    rows["GHC heap"] = r.get("GHC heap", 0)
    rows["native heap without JVM malloc: malloc arenas, other anonymous mappings"] = native - jvm_malloc
    rows["native thread stacks"] = r.get("native thread stacks", 0)
    rows["shared memory"] = r.get("shared memory", 0)
    for name, keys in FILE_ROWS:
        rows[name] = sum(r.get(k, 0) for k in keys)
    return rows


def mb(v):
    return "" if v is None else "%.0f" % (v / MB)


def read_samples(path):
    """samples.csv of session.sh: epoch, VmRSS, RssAnon, RssFile, RssShmem, VmSwap (kB), threads, CPU ticks, jstat -gc."""
    rows = []
    p = os.path.join(path, "samples.csv")
    if not os.path.exists(p):
        return rows
    with open(p) as f:
        next(f, None)
        for line in f:
            parts = line.strip().split(",")
            if len(parts) < 9 or not parts[0].isdigit() or not parts[1].isdigit():
                continue
            row = {"epoch": int(parts[0]), "rss": int(parts[1]) * 1024}
            j = parts[8].split()
            if len(j) >= 8:
                s0c, s1c, s0u, s1u, ec, eu, oc, ou = (float(x) * 1024 for x in j[:8])
                row["jvm_committed"] = s0c + s1c + ec + oc
                row["jvm_used"] = s0u + s1u + eu + ou
            rows.append(row)
    return rows


def slope(points):
    """Least-squares slope of (epoch, bytes) points, in MB per minute."""
    if len(points) < 3:
        return None
    n = len(points)
    mx = sum(p[0] for p in points) / n
    my = sum(p[1] for p in points) / n
    sxx = sum((p[0] - mx) ** 2 for p in points)
    if sxx == 0:
        return None
    return sum((p[0] - mx) * (p[1] - my) for p in points) / sxx * 60 / MB


def growth(session, minutes=10):
    """The last <minutes> of state 3's messages: they end 30 s before the s3 snapshot."""
    s3 = session["snapshots"].get("s3")
    if not s3:
        return None
    end = s3["epoch"] - 35
    start = end - minutes * 60
    rows = [r for r in session["samples"] if start <= r["epoch"] <= end]
    out = {"rss_start": rows[0]["rss"] if rows else None, "rss_end": rows[-1]["rss"] if rows else None,
           "rss": slope([(r["epoch"], r["rss"]) for r in rows]),
           "jvm_used": slope([(r["epoch"], r["jvm_used"]) for r in rows if "jvm_used" in r]),
           "jvm_committed": slope([(r["epoch"], r["jvm_committed"]) for r in rows if "jvm_committed" in r])}
    out["rss_mean"] = statistics.mean(r["rss"] for r in rows) if rows else None
    s2 = session["snapshots"].get("s2")
    if s2:
        windows = []
        for k in range(10):
            a, b = s2["epoch"] + 30 + k * 180, s2["epoch"] + 30 + (k + 1) * 180
            w = [r["rss"] for r in session["samples"] if a <= r["epoch"] < b and r["epoch"] <= end]
            if w:
                windows.append((a, min(w)))
        out["floor_slope"] = slope(windows)
        out["floor_slope_15"] = slope(windows[-5:])
    events = session.get("heap_events")
    if events:
        out["ghc_held"] = slope([(e["epoch"], e["bytes"]) for e in events["events"] if e["type"] == "heap_size" and e["epoch"] and start <= e["epoch"] <= end])
    return out


def census(path):
    """The last complete sample of the heap census by closure type (-hT) in a snapshot's copy of core.hp."""
    p = os.path.join(path, "core.hp")
    if not os.path.exists(p):
        return None
    last, current = None, None
    with open(p, errors="replace") as f:
        for line in f:
            if line.startswith("BEGIN_SAMPLE"):
                current = {}
            elif line.startswith("END_SAMPLE"):
                if current:
                    last = current
                current = None
            elif current is not None:
                label, _, value = line.rstrip("\n").rpartition("\t")
                if label and value.isdigit():
                    current[label] = current.get(label, 0) + int(value)
    return last


def load_session(path):
    meta = json.load(open(os.path.join(path, "session.json")))
    eventlog = os.path.join(path, "core.eventlog")
    events_path = os.path.join(path, "heap-events.json")
    if os.path.exists(eventlog) and not os.path.exists(events_path):
        with open(events_path, "w") as f:
            subprocess.run([sys.executable, os.path.join(here, "eventlog.py"), eventlog], stdout=f, check=True)
    snaps = {}
    for s in STATES:
        d = os.path.join(path, "snapshots", s)
        if os.path.exists(os.path.join(d, "meta.json")) and os.path.exists(os.path.join(d, "residency.json")):
            out = subprocess.run([sys.executable, os.path.join(here, "breakdown.py"), d, events_path], capture_output=True, text=True, check=True)
            b = json.loads(out.stdout)
            b["table"] = table_rows(b)
            b["census"] = census(d)
            snaps[s] = b
    meta["snapshots"] = snaps
    meta["dir"] = os.path.basename(path)
    meta["samples"] = read_samples(path)
    meta["heap_events"] = json.load(open(events_path)) if os.path.exists(events_path) else None
    meta["growth"] = growth(meta)
    return meta


def cell(values):
    values = [v for v in values if v is not None]
    if not values:
        return ""
    if len(values) == 1:
        return mb(values[0])
    return "%s (%s–%s)" % (mb(statistics.median(values)), mb(min(values)), mb(max(values)))


def main():
    root = sys.argv[1]
    sessions = [load_session(os.path.join(root, d)) for d in sorted(os.listdir(root)) if os.path.exists(os.path.join(root, d, "session.json"))]
    json.dump([{k: v for k, v in s.items() if k != "heap_events"} for s in sessions], open(os.path.join(root, "report.json"), "w"), indent=1, default=str)
    variants = sorted({s["variant"] for s in sessions})
    for variant in variants:
        observe = [s for s in sessions if s["variant"] == variant and s["mode"] == "observe"]
        print("## Data: %s; observe sessions: %d\n" % (variant, len(observe)))
        for s in observe:
            print("- %s: %s" % (s["dir"], s.get("run_url", "")))
        print("\nMB of resident memory, median (min–max) over the sessions.\n")
        print("| row | " + " | ".join(STATE_NAMES[st] for st in STATES) + " |")
        print("|---|" + "---|" * len(STATES))
        names = list(table_rows({"rows": {}, "jvm_malloc": 0, "nmt_categories": {}}).keys())
        for name in names:
            print("| %s | %s |" % (name, " | ".join(cell([s["snapshots"][st]["table"][name] for s in observe if st in s["snapshots"]]) for st in STATES)))
        print("| **sum of rows** | %s |" % " | ".join(cell([sum(s["snapshots"][st]["table"].values()) for s in observe if st in s["snapshots"]]) for st in STATES))
        print("| **resident size (smaps)** | %s |" % " | ".join(cell([s["snapshots"][st]["rss"] for s in observe if st in s["snapshots"]]) for st in STATES))
        print("| resident size (status VmRSS) | %s |" % " | ".join(cell([s["snapshots"][st]["status_rss"] for s in observe if st in s["snapshots"]]) for st in STATES))
        print("| swapped | %s |" % " | ".join(cell([s["snapshots"][st]["swap"] for s in observe if st in s["snapshots"]]) for st in STATES))
        print()
        print("JVM heap and GHC heap, MB.\n")
        print("| value | " + " | ".join(STATE_NAMES[st] for st in STATES) + " |")
        print("|---|" + "---|" * len(STATES))

        def jv(st, key):
            return [s["snapshots"][st]["jvm_heap"][key] for s in observe if st in s["snapshots"] and s["snapshots"][st]["jvm_heap"]]

        def gv(st, key):
            return [s["snapshots"][st]["ghc"] if key is None else s["snapshots"][st]["ghc"][key] for s in observe if st in s["snapshots"] and s["snapshots"][st]["ghc"]]

        for label, key in [("JVM heap used", "used"), ("JVM heap committed", "committed")]:
            print("| %s | %s |" % (label, " | ".join(cell(jv(st, key)) for st in STATES)))
        for label, key in [("GHC live data at the last major GC (HEAP_LIVE)", "heap_live"), ("GHC blocks in use (BLOCKS_SIZE)", "blocks_size"),
                           ("GHC memory held, mblocks (HEAP_SIZE)", "heap_size"), ("GHC nonmoving segments", "nonmoving_segments_bytes"),
                           ("GHC nonmoving live blocks", "nonmoving_live_block_bytes"), ("GHC allocation area (-A)", "alloc_area"),
                           ("GHC peak held (HEAP_SIZE max)", "max_heap_size"), ("GHC peak live (HEAP_LIVE max)", "max_heap_live")]:
            print("| %s | %s |" % (label, " | ".join(cell(gv(st, key)) for st in STATES)))
        print("| GHC held beyond the allocation area (HEAP_SIZE − -A) | %s |" % " | ".join(
            cell([g["heap_size"] - g["alloc_area"] for g in gv(st, None) if g["heap_size"] is not None and g["alloc_area"]]) for st in STATES))

        def ratio(st, f):
            rs = [f(s["snapshots"][st]) / s["snapshots"][st]["ghc"]["heap_live"]
                  for s in observe if st in s["snapshots"] and s["snapshots"][st]["ghc"] and s["snapshots"][st]["ghc"]["heap_live"]]
            return "%.2f (%.2f–%.2f)" % (statistics.median(rs), min(rs), max(rs)) if rs else ""

        print("| GHC resident / live | %s |" % " | ".join(ratio(st, lambda b: b["table"]["GHC heap"]) for st in STATES))
        print("| GHC held beyond the allocation area / live | %s |" % " | ".join(
            ratio(st, lambda b: b["ghc"]["heap_size"] - b["ghc"]["alloc_area"]) for st in STATES))
        print("| GHC resident, lazily freed (MADV_FREE, LazyFree) | %s |" % " | ".join(cell([s["snapshots"][st].get("ghc_lazyfree") for s in observe if st in s["snapshots"]]) for st in STATES))
        print("| all lazily freed (LazyFree) | %s |" % " | ".join(cell([s["snapshots"][st].get("lazyfree") for s in observe if st in s["snapshots"]]) for st in STATES))
        print()
        print("Growth over the last 10 minutes of messages (samples every 10 s; MB per minute, least squares).\n")
        print("| session | resident at start, MB | resident at end, MB | resident | JVM heap used | JVM heap committed | GHC held |")
        print("|---|---|---|---|---|---|---|")
        for s in observe:
            g = s.get("growth")
            if g:
                f = lambda v: "" if v is None else "%+.2f" % v  # noqa: E731
                print("| %s | %s | %s | %s | %s | %s | %s |" % (s["dir"], mb(g["rss_start"]), mb(g["rss_end"]), f(g["rss"]), f(g["jvm_used"]), f(g["jvm_committed"]), f(g.get("ghc_held"))))
        print()
        print("Level and growth without the sawtooth of trims and collections: the mean resident size over the last 10 minutes of messages, "
              "and the least-squares slope of the minimum resident size in each 3-minute window of state 3 (from 30 s after the s2 snapshot), "
              "over the whole state and over its last 15 minutes; every session of the variant.\n")
        print("| session | mean resident, MB | minima, MB/min, state 3 | minima, MB/min, last 15 min |")
        print("|---|---|---|---|")
        for s in [s for s in sessions if s["variant"] == variant]:
            g = s.get("growth")
            if g:
                f = lambda v: "" if v is None else "%+.2f" % v  # noqa: E731
                print("| %s | %s | %s | %s |" % (s["dir"], mb(g.get("rss_mean")), f(g.get("floor_slope")), f(g.get("floor_slope_15"))))
        print()
    for s in sessions:
        if s["mode"] == "observe":
            continue
        print("## %s session, data %s: %s\n" % (s["mode"], s["variant"], s.get("run_url", "")))
        print("| row | " + " | ".join(STATE_NAMES[st] for st in STATES if st in s["snapshots"]) + " |")
        print("|---|" + "---|" * len(s["snapshots"]))
        for name in table_rows({"rows": {}, "jvm_malloc": 0, "nmt_categories": {}}).keys():
            print("| %s | %s |" % (name, " | ".join(mb(s["snapshots"][st]["table"][name]) for st in STATES if st in s["snapshots"])))
        print("| **resident size** | %s |" % " | ".join(mb(s["snapshots"][st]["rss"]) for st in STATES if st in s["snapshots"]))
        print("| GHC live at the last major GC | %s |" % " | ".join(mb((s["snapshots"][st]["ghc"] or {}).get("heap_live")) for st in STATES if st in s["snapshots"]))
        print("| GHC held (HEAP_SIZE) | %s |" % " | ".join(mb((s["snapshots"][st]["ghc"] or {}).get("heap_size")) for st in STATES if st in s["snapshots"]))
        print()
        picks = [(st, s["snapshots"][st]["census"]) for st in STATES if st in s["snapshots"] and s["snapshots"][st].get("census")]
        if picks:
            print("Heap census by closure type, the last sample before each snapshot, MB:\n")
            top = sorted({t for _, c in picks for t in c}, key=lambda t: -max(c.get(t, 0) for _, c in picks))[:25]
            print("| closure type | " + " | ".join(STATE_NAMES[st] for st, _ in picks) + " |")
            print("|---|" + "---|" * len(picks))
            for t in top:
                print("| %s | %s |" % (t.replace("|", "\\|"), " | ".join("%.2f" % (c.get(t, 0) / MB) for _, c in picks)))
            print("| **total** | %s |" % " | ".join("%.2f" % (sum(c.values()) / MB) for _, c in picks))
            print()


if __name__ == "__main__":
    main()
