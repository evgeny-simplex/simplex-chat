#!/usr/bin/env python3

# Reads the captures of one pass (scenario.sh) and writes <pass dir>/analysis.json, per step:
#   gfxinfo      the frame statistics of dumpsys gfxinfo
#   timing       from a Perfetto trace: latency from the touch to the first frame and to the response (for a tap, its last
#                frame with main-thread work), the frames in between, the main thread's states and slices, garbage
#                collection, CPU time per thread
#   profile      from an ART method trace: sampled time per thread group, category and method (art_trace.py)
#   check        the step's last line in checks.txt: pass, fail or pending, and what was checked
# Usage: analyze.py <pass dir>   (with the perfetto Python package for timing passes)

import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import art_trace  # noqa: E402

PACKAGE = "chat.simplex.app"
BUSY_FRAME_NS = 4_000_000
TAP_STEPS = {"open_chat", "menu", "send"}


def gfxinfo(path):
    if not os.path.exists(path):
        return None
    text = open(path, errors="replace").read()
    out = {}
    for key, pattern in [
        ("frames", r"Total frames rendered: (\d+)"),
        ("janky", r"Janky frames: (\d+)"),
        ("p50_ms", r"50th percentile: (\d+)ms"),
        ("p90_ms", r"90th percentile: (\d+)ms"),
        ("p95_ms", r"95th percentile: (\d+)ms"),
        ("p99_ms", r"99th percentile: (\d+)ms"),
        ("slow_ui_thread", r"Number Slow UI thread: (\d+)"),
        ("slow_bitmap_uploads", r"Number Slow bitmap uploads: (\d+)"),
        ("slow_draw", r"Number Slow issue draw commands: (\d+)"),
        ("frame_deadline_missed", r"Number Frame deadline missed: (\d+)"),
    ]:
        m = re.search(pattern, text)
        if m:
            out[key] = int(m.group(1))
    return out


def checks(path):
    out = {}
    if os.path.exists(path):
        for line in open(path):
            step, status, detail = (line.rstrip("\n").split(" ", 2) + ["", ""])[:3]
            out[step] = {"status": status, "detail": detail}
    return out


def pct(xs, p):
    if not xs:
        return None
    xs = sorted(xs)
    return round(xs[min(len(xs) - 1, int(round(p / 100 * (len(xs) - 1))))], 1)


def norm(name):
    return re.sub(r"\d+", "N", name)[:80]


def timing(path, step):
    from perfetto.trace_processor import TraceProcessor

    tp = TraceProcessor(trace=path)
    q = lambda sql: list(tp.query(sql))
    procs = q(f"select upid, pid, name from process where name like '{PACKAGE}%' and name not like '%:%' order by upid desc")
    if not procs:
        tp.close()
        return {"error": "no app process in the trace"}
    upid, pid = procs[0].upid, procs[0].pid
    bounds = q("select start_ts, end_ts from trace_bounds")[0]
    trace_start, trace_end = bounds.start_ts, bounds.end_ts
    threads = {r.utid: (r.tid, r.name or "") for r in q(f"select utid, tid, name from thread where upid = {upid}")}
    main = next((u for u, (tid, _) in threads.items() if tid == pid), None)
    render = next((u for u, (_, n) in threads.items() if n == "RenderThread"), None)

    def slices(utid, like=None):
        if utid is None:
            return []
        cond = f" and s.name like '{like}'" if like else ""
        return q(f"select s.id, s.ts, s.dur, s.name, s.depth, s.parent_id from slice s join thread_track t on s.track_id = t.id where t.utid = {utid}{cond} order by s.ts")

    inputs = slices(main, "deliverInputEvent%")
    doframes = [s for s in slices(main, "Choreographer#doFrame%") if s.dur > 0]
    draws = [s for s in slices(render, "DrawFrame%") if s.dur > 0]
    frames = draws or doframes

    # the start: the touch for taps (the last event of the first touch), the first event for gestures, the process for a start
    if step == "cold_start":
        t0 = q(f"select coalesce(min(start_ts), {trace_start}) as t from thread where upid = {upid}")[0].t or trace_start
        t0 = max(t0, trace_start)
    elif inputs:
        if step in TAP_STEPS:
            first = [s for s in inputs if s.ts < inputs[0].ts + 300_000_000]
            t0 = first[-1].ts if step != "menu" else inputs[0].ts
        else:
            t0 = inputs[0].ts
    else:
        t0 = frames[0].ts if frames else trace_start

    after = [f for f in frames if f.ts + f.dur > t0]
    first_frame_end = after[0].ts + after[0].dur if after else None
    # A tap's response ends with its last frame in which the main thread worked (doFrame of at least 4 ms): a text
    # cursor blinking twice a second draws frames with almost no main-thread work. Other steps end with their last frame.
    end = None
    if step in TAP_STEPS:
        busy = [d for d in doframes if d.ts + d.dur > t0 and d.dur >= BUSY_FRAME_NS]
        if busy:
            last = busy[-1]
            end = next((r.ts + r.dur for r in draws if r.ts >= last.ts), last.ts + last.dur)
    if end is None:
        end = after[-1].ts + after[-1].dur if after else None
    end = end or trace_end
    window = (t0, end)
    # the frames from the touch to the response: offset, main thread and RenderThread time, ms
    timeline = []
    for d in doframes:
        if t0 - 50_000_000 <= d.ts <= end:
            r = next((x for x in draws if x.ts >= d.ts and x.ts < d.ts + d.dur + 50_000_000), None)
            timeline.append([round((d.ts - t0) / 1e6), round(d.dur / 1e6, 1), round(r.dur / 1e6, 1) if r else None])
    gaps = [b[0] - (a[0] + a[1]) for a, b in zip(timeline, timeline[1:])]
    longest_gap_ms = max(gaps) if gaps else None

    def clip(ts, dur):
        return max(0, min(ts + dur, window[1]) - max(ts, window[0]))

    in_window = [f for f in frames if f.ts < window[1] and f.ts + f.dur > window[0]]
    frame_ms = [f.dur / 1e6 for f in in_window]
    doframe_in = [f for f in doframes if f.ts < window[1] and f.ts + f.dur > window[0]]
    doframe_ms = [f.dur / 1e6 for f in doframe_in]
    # a frame's time: from its doFrame on the main thread to the end of its DrawFrame
    total_ms = []
    for d in doframe_in:
        nxt = next((r for r in draws if r.ts >= d.ts), None)
        if nxt and nxt.ts < d.ts + d.dur + 50_000_000:
            total_ms.append((nxt.ts + nxt.dur - d.ts) / 1e6)

    states = {}
    if main is not None:
        for r in q(f"select ts, dur, state, io_wait from thread_state where utid = {main} and ts < {window[1]} and ts + dur > {window[0]}"):
            key = {"Running": "running", "R": "runnable", "R+": "runnable", "S": "sleeping"}.get(r.state, "uninterruptible" if (r.state or "").startswith("D") else (r.state or "?"))
            states[key] = states.get(key, 0) + clip(r.ts, r.dur)
    states = {k: round(v / 1e6, 1) for k, v in sorted(states.items(), key=lambda kv: -kv[1])}

    # self time of the main thread's slices by name
    main_slices = slices(main)
    by_id = {s.id: s for s in main_slices}
    child = {}
    for s in main_slices:
        if s.parent_id in by_id:
            child[s.parent_id] = child.get(s.parent_id, 0) + clip(s.ts, s.dur)
    self_ms, total_by_name = {}, {}
    for s in main_slices:
        c = clip(s.ts, s.dur)
        if c <= 0:
            continue
        n = norm(s.name)
        total_by_name[n] = total_by_name.get(n, 0) + (c if s.parent_id not in by_id or norm(by_id[s.parent_id].name) != n else 0)
        self_ms[n] = self_ms.get(n, 0) + max(0, c - child.get(s.id, 0))
    top_self = sorted(((k, round(v / 1e6, 1)) for k, v in self_ms.items()), key=lambda kv: -kv[1])[:25]
    top_total = sorted(((k, round(v / 1e6, 1)) for k, v in total_by_name.items()), key=lambda kv: -kv[1])[:40]

    def outer_prefetch():
        found = []
        for s in main_slices:
            if not s.name.startswith("compose:lazy:prefetch") or clip(s.ts, s.dur) <= 0:
                continue
            up, p = [], s
            while p.parent_id in by_id:
                p = by_id[p.parent_id]
                up.append(p.name)
            if not any(n.startswith("compose:lazy:prefetch") for n in up):
                found.append((s, any(n.startswith("Choreographer#doFrame") for n in up)))
        return found

    prefetch = {"in_frame_ms": 0.0, "between_frames_ms": 0.0, "frames_delayed": None, "delay_ms": None}
    between = []
    for s, in_frame in outer_prefetch():
        prefetch["in_frame_ms" if in_frame else "between_frames_ms"] += clip(s.ts, s.dur) / 1e6
        if not in_frame:
            between.append(s)
    try:
        vsyncs = [r.ts for r in q("select c.ts from counter c join track t on c.track_id = t.id where t.name = 'VSYNC-app' order by c.ts")]
    except Exception:
        vsyncs = []
    if vsyncs:
        prefetch["frames_delayed"], prefetch["delay_ms"] = 0, 0.0
        prev_end = window[0]
        for d in doframe_in:
            v = next((t for t in vsyncs if prev_end < t <= d.ts), None)
            prev_end = d.ts + d.dur
            if v is None:
                continue
            delay = sum(max(0, min(s.ts + s.dur, d.ts) - max(s.ts, v)) for s in between)
            if delay > 0:
                prefetch["frames_delayed"] += 1
                prefetch["delay_ms"] += delay / 1e6
    prefetch = {k: round(v, 1) if isinstance(v, float) else v for k, v in prefetch.items()}

    gc = {"count": 0, "ms": 0.0, "main_wait_ms": 0.0}
    for r in q(f"select s.ts, s.dur, s.name, t.utid from slice s join thread_track t on s.track_id = t.id join thread th using(utid) where th.upid = {upid} and (s.name like '%GC%' or s.name like '%concurrent copying%' or s.name like '%WaitForGcToComplete%')"):
        c = clip(r.ts, r.dur) / 1e6
        if c <= 0:
            continue
        if r.utid == main:
            gc["main_wait_ms"] += c
        elif "Wait" not in r.name:
            gc["count"] += 1
            gc["ms"] += c
    gc = {k: round(v, 1) if isinstance(v, float) else v for k, v in gc.items()}

    cpu = {}
    names = {}
    for r in q(f"select utid, ts, dur from sched where utid in ({','.join(str(u) for u in threads) or -1}) and ts < {window[1]} and ts + dur > {window[0]}"):
        cpu[r.utid] = cpu.get(r.utid, 0) + clip(r.ts, r.dur)
    groups = {}
    for utid, ns in cpu.items():
        tid, name = threads[utid]
        g = "main" if utid == main else "RenderThread" if utid == render else "coroutine workers" if name.startswith("DefaultDispatch") else "core threads" if name.startswith("ghc_") else "GC daemon" if name == "HeapTaskDaemon" else "JIT" if name.startswith("Jit thread") else "hwui" if name.startswith("hwui") else "binder" if name.startswith("Binder") else "other"
        groups[g] = groups.get(g, 0) + ns
        names[f"{name} ({tid})"] = ns
    cpu_groups = {k: round(v / 1e6, 1) for k, v in sorted(groups.items(), key=lambda kv: -kv[1])}
    top_threads = [[k, round(v / 1e6, 1)] for k, v in sorted(names.items(), key=lambda kv: -kv[1])[:15]]

    rows = None
    marks = q(f"select s.ts, s.name from slice s join thread_track t on s.track_id = t.id join thread th using(utid) where th.upid = {upid} and s.name like 'burstmeasure %' order by s.ts")
    if marks:
        arrived, drawn = {}, {}
        for m in marks:
            _, kind, item = m.name.split(" ", 2)
            if kind == "arrived":
                arrived.setdefault(item, m.ts)
            elif kind == "drawn":
                drawn.setdefault(item, []).append(m.ts)
        shown = []
        for item, t in arrived.items():
            d = next((x for x in drawn.get(item, []) if x >= t), None)
            if d is None:
                continue
            f = next((r for r in draws if r.ts >= d), None)
            shown.append(((f.ts + f.dur) if f else d) - t)
        shown_ms = [x / 1e6 for x in shown]
        rows = {"messages": len(arrived), "shown": len(shown), "p50_ms": pct(shown_ms, 50), "p90_ms": pct(shown_ms, 90), "max_ms": round(max(shown_ms), 1) if shown_ms else None}
    tp.close()
    ms = lambda t: round((t - window[0]) / 1e6, 1) if t is not None else None
    return {
        "window_ms": round((window[1] - window[0]) / 1e6, 1),
        "first_frame_ms": ms(first_frame_end),
        "settled_ms": ms(end),
        "longest_gap_ms": longest_gap_ms,
        "timeline": timeline[:60],
        "inputs": len(inputs),
        "frames": {"count": len(in_window), "draw_p50_ms": pct(frame_ms, 50), "draw_p90_ms": pct(frame_ms, 90), "draw_max_ms": round(max(frame_ms), 1) if frame_ms else None,
                   "doframe_p50_ms": pct(doframe_ms, 50), "doframe_p90_ms": pct(doframe_ms, 90), "doframe_max_ms": round(max(doframe_ms), 1) if doframe_ms else None,
                   "total_p50_ms": pct(total_ms, 50), "total_p90_ms": pct(total_ms, 90), "total_max_ms": round(max(total_ms), 1) if total_ms else None,
                   "over_16ms": sum(1 for x in total_ms if x > 16.7), "over_100ms": sum(1 for x in total_ms if x > 100), "over_700ms": sum(1 for x in total_ms if x > 700),
                   "doframe_over_16ms": sum(1 for x in doframe_ms if x > 16.7), "doframe_over_100ms": sum(1 for x in doframe_ms if x > 100), "doframe_over_700ms": sum(1 for x in doframe_ms if x > 700)},
        "main_states_ms": states,
        "main_self_ms": top_self,
        "main_total_ms": top_total,
        "gc": gc,
        "cpu_ms": cpu_groups,
        "top_threads_cpu_ms": top_threads,
        "rows": rows,
        "prefetch": prefetch,
    }


def main():
    d = sys.argv[1]
    steps = [s.strip() for s in open(os.path.join(d, "steps.txt")) if s.strip()] if os.path.exists(os.path.join(d, "steps.txt")) else []
    out = {"steps": {}}
    checked = checks(os.path.join(d, "checks.txt"))
    am = os.path.join(d, "cold_start.am.txt")
    if os.path.exists(am):
        m = re.search(r"TotalTime: (\d+)", open(am).read())
        out["am_start_total_ms"] = int(m.group(1)) if m else None
    for step in steps:
        r = {"gfxinfo": gfxinfo(os.path.join(d, f"{step}.gfxinfo.txt"))}
        pf, art = os.path.join(d, f"{step}.pftrace"), os.path.join(d, f"{step}.trace")
        try:
            if os.path.exists(pf):
                r["timing"] = timing(pf, step)
            if os.path.exists(art):
                r["profile"] = art_trace.analyse(art)
        except Exception as e:  # one broken capture leaves the others
            r["error"] = f"{type(e).__name__}: {e}"
        if step in checked:
            r["check"] = checked[step]
        out["steps"][step] = r
        print(step, json.dumps({k: v for k, v in r.get("timing", {}).items() if k in ("first_frame_ms", "settled_ms", "frames", "main_states_ms")}) if "timing" in r else "", r.get("error", ""), json.dumps(r.get("check", "")))
    with open(os.path.join(d, "analysis.json"), "w") as f:
        json.dump(out, f, indent=1)


if __name__ == "__main__":
    main()
