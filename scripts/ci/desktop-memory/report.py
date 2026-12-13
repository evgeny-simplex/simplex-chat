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
            snaps[s] = b
    meta["snapshots"] = snaps
    meta["dir"] = os.path.basename(path)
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
    json.dump(sessions, open(os.path.join(root, "report.json"), "w"), indent=1, default=str)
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
            return [s["snapshots"][st]["ghc"][key] for s in observe if st in s["snapshots"] and s["snapshots"][st]["ghc"]]

        for label, key in [("JVM heap used", "used"), ("JVM heap committed", "committed")]:
            print("| %s | %s |" % (label, " | ".join(cell(jv(st, key)) for st in STATES)))
        for label, key in [("GHC live data at the last major GC (HEAP_LIVE)", "heap_live"), ("GHC blocks in use (BLOCKS_SIZE)", "blocks_size"),
                           ("GHC memory held, mblocks (HEAP_SIZE)", "heap_size"), ("GHC nonmoving segments", "nonmoving_segments_bytes"),
                           ("GHC nonmoving live blocks", "nonmoving_live_block_bytes"), ("GHC allocation area (-A)", "alloc_area"),
                           ("GHC peak held (HEAP_SIZE max)", "max_heap_size"), ("GHC peak live (HEAP_LIVE max)", "max_heap_live")]:
            print("| %s | %s |" % (label, " | ".join(cell(gv(st, key)) for st in STATES)))
        ratios = []
        for st in STATES:
            rs = [s["snapshots"][st]["table"]["GHC heap"] / s["snapshots"][st]["ghc"]["heap_live"]
                  for s in observe if st in s["snapshots"] and s["snapshots"][st]["ghc"] and s["snapshots"][st]["ghc"]["heap_live"]]
            ratios.append("%.2f (%.2f–%.2f)" % (statistics.median(rs), min(rs), max(rs)) if rs else "")
        print("| GHC resident / live | %s |" % " | ".join(ratios))
        print("| GHC resident, lazily freed (MADV_FREE, LazyFree) | %s |" % " | ".join(cell([s["snapshots"][st].get("ghc_lazyfree") for s in observe if st in s["snapshots"]]) for st in STATES))
        print("| all lazily freed (LazyFree) | %s |" % " | ".join(cell([s["snapshots"][st].get("lazyfree") for s in observe if st in s["snapshots"]]) for st in STATES))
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
        print()


if __name__ == "__main__":
    main()
