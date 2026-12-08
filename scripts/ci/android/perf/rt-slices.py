import os
import re
import sys
from collections import defaultdict

from perfetto.trace_processor import TraceProcessor

# Usage: rt-slices.py <out dir> <build>...
# For the burst and chat_scroll of each timing pass: the app's main thread and RenderThread slices by name
# (digits as N), their running time, the slices with "pload" in their name on any thread of the app, and BitmapFactory's
# decodeBitmap slices.

PACKAGE = "chat.simplex.app"
PASSES = ["timing", "timing-2", "first", "first-2"]
STEPS = ["burst", "chat_scroll"]
TOP = 14


def norm(name):
    return re.sub(r"\d+", "N", name or "")[:70]


def analyze(path):
    tp = TraceProcessor(trace=path)
    q = lambda sql: list(tp.query(sql))
    procs = q(f"select upid, pid from process where name like '{PACKAGE}%' and name not like '%:%' order by upid desc")
    if not procs:
        tp.close()
        return None
    upid, pid = procs[0].upid, procs[0].pid
    threads = {r.utid: (r.tid, r.name or "") for r in q(f"select utid, tid, name from thread where upid = {upid}")}
    main = next((u for u, (tid, _) in threads.items() if tid == pid), None)
    render = next((u for u, (_, n) in threads.items() if n == "RenderThread"), None)
    result = {}
    for label, utid in (("main", main), ("RenderThread", render)):
        if utid is None:
            continue
        agg = defaultdict(lambda: [0, 0])
        for s in q(f"select s.name, s.dur from slice s join thread_track t on s.track_id = t.id where t.utid = {utid} and s.dur > 0"):
            a = agg[norm(s.name)]
            a[0] += 1
            a[1] += s.dur
        running = q(f"select coalesce(sum(dur), 0) as d from thread_state where utid = {utid} and state = 'Running'")[0].d
        result[label] = (running, agg)
    uploads = defaultdict(lambda: [0, 0])
    utids = ",".join(str(u) for u in threads) or "-1"
    for s in q(f"select s.name, s.dur from slice s join thread_track t on s.track_id = t.id where t.utid in ({utids}) and s.name like '%pload%'"):
        a = uploads[norm(s.name)]
        a[0] += 1
        a[1] += s.dur
    result["uploads"] = uploads
    decodes = defaultdict(lambda: [0, 0])
    for s in q(f"select t.utid, s.dur from slice s join thread_track t on s.track_id = t.id where t.utid in ({utids}) and s.name = 'decodeBitmap'"):
        thread = "main" if s.utid == main else "other threads"
        for key in ((thread, "all"), (thread, "10+ ms")) if s.dur >= 10_000_000 else ((thread, "all"),):
            decodes[key][0] += 1
            decodes[key][1] += s.dur
    result["decodes"] = decodes
    tp.close()
    return result


def ms(ns):
    return f"{ns / 1e6:.1f}"


def main():
    out, builds = sys.argv[1], sys.argv[2:]
    print("\n## RenderThread and main thread slices (rt-slices.py)\n")
    print("Per timing pass: thread running ms; top slices by total duration as name count/total ms; slices named *pload* on any app thread; BitmapFactory's decodeBitmap slices on the main thread and the other app threads, all and those of 10 ms or more.\n")
    for step in STEPS:
        print(f"### {step}\n")
        for build in builds:
            for p in PASSES:
                path = os.path.join(out, build, p, f"{step}.pftrace")
                if not os.path.exists(path):
                    continue
                r = analyze(path)
                if r is None:
                    print(f"- {build} {p}: no app process\n")
                    continue
                for label in ("main", "RenderThread"):
                    if label not in r:
                        continue
                    running, agg = r[label]
                    top = sorted(agg.items(), key=lambda kv: -kv[1][1])[:TOP]
                    items = "; ".join(f"{n} {c}/{ms(d)}" for n, (c, d) in top)
                    print(f"- {build} {p} {label}: running {ms(running)}; {items}")
                up = sorted(r["uploads"].items(), key=lambda kv: -kv[1][1])
                print(f"- {build} {p} uploads: " + ("; ".join(f"{n} {c}/{ms(d)}" for n, (c, d) in up) or "none"))
                dec = sorted(r["decodes"].items())
                print(f"- {build} {p} decodeBitmap: " + ("; ".join(f"{t} {k} {c}/{ms(d)}" for (t, k), (c, d) in dec) or "none"))
            print()


main()
