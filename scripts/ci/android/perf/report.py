#!/usr/bin/env python3

# Writes a Markdown report from the analysis.json of every pass under an output directory of run.sh
# (<out>/<build>/<pass>/analysis.json), with the builds in the order given.
# Usage: report.py <out dir> <title> <build>...

import json
import os
import sys

out, title, builds = sys.argv[1], sys.argv[2], sys.argv[3:]
STEPS = ["cold_start", "list_scroll", "open_chat", "chat_scroll", "menu", "send", "burst"]


def load(build, p):
    path = os.path.join(out, build, p, "analysis.json")
    return json.load(open(path)) if os.path.exists(path) else None


def get(d, *keys):
    for k in keys:
        if d is None:
            return None
        d = d.get(k) if isinstance(d, dict) else None
    return d


def fmt(v):
    if v is None:
        return "–"
    if isinstance(v, float):
        return f"{v:.0f}" if abs(v) >= 10 else f"{v:.1f}"
    return str(v)


lines = [f"## {title}", ""]
for p, label in [("timing", "compiled as after a night (speed-profile)"), ("first", "first run after the install"), ("timing-2", "repeat, compiled"), ("first-2", "repeat, first run")]:
    data = {b: load(b, p) for b in builds}
    if not any(data.values()):
        continue
    lines += [f"### Timing: {label}", "", "| step | measure | " + " | ".join(builds) + " |", "|---|---|" + "---|" * len(builds)]
    rows = [
        ("first frame after the touch, ms", ("timing", "first_frame_ms")),
        ("settled, ms", ("timing", "settled_ms")),
        ("frames", ("timing", "frames", "count")),
        ("frame time p50 / p90 / max, ms", None),
        ("frames over 16.7 / 100 / 700 ms", None),
        ("main thread running, ms", ("timing", "main_states_ms", "running")),
        ("main thread runnable (waits for a CPU), ms", ("timing", "main_states_ms", "runnable")),
        ("GC collections / ms; main thread waits, ms", None),
        ("app CPU: main / render / workers / GC / JIT, ms", None),
    ]
    for step in STEPS:
        for name, path in rows:
            vals = []
            for b in builds:
                s = get(data[b], "steps", step)
                if s is None:
                    vals.append("–")
                    continue
                f = get(s, "timing", "frames") or {}
                if name.startswith("frame time"):
                    vals.append(" / ".join(fmt(f.get(k)) for k in ("total_p50_ms", "total_p90_ms", "total_max_ms")))
                elif name.startswith("frames over"):
                    vals.append(" / ".join(fmt(f.get(k)) for k in ("over_16ms", "over_100ms", "over_700ms")))
                elif name.startswith("GC"):
                    g = get(s, "timing", "gc") or {}
                    vals.append(f"{fmt(g.get('count'))} / {fmt(g.get('ms'))}; {fmt(g.get('main_wait_ms'))}")
                elif name.startswith("app CPU"):
                    c = get(s, "timing", "cpu_ms") or {}
                    vals.append(" / ".join(fmt(c.get(k)) for k in ("main", "RenderThread", "coroutine workers", "GC daemon", "JIT")))
                else:
                    vals.append(fmt(get(s, *path)))
            if step != "cold_start" or not name.startswith("first frame"):
                lines.append(f"| {step} | {name} | " + " | ".join(vals) + " |")
        if step == "cold_start":
            vals = [fmt(get(data[b], "am_start_total_ms")) for b in builds]
            lines.append(f"| {step} | am start TotalTime, ms | " + " | ".join(vals) + " |")
    lines.append("")

for b in builds:
    data = load(b, "profile")
    if not data:
        continue
    lines += [f"### Sampled time by category: {b}", "", "Main thread phases and work, and the coroutine workers' work, ms of sampled wall time (ART sampling every 1 ms).", ""]
    for step in STEPS:
        prof = get(data, "steps", step, "profile")
        if not prof or "groups" not in prof:
            continue
        m = prof["groups"].get("main", {})
        w = prof["groups"].get("coroutine workers", {})
        top = lambda d, n: ", ".join(f"{k} {fmt(v)}" for k, v in list(d.items())[:n])
        lines.append(f"- **{step}**: main busy {fmt(m.get('busy_ms'))}: phases: {top(m.get('phase_ms', {}), 6)}; work: {top(m.get('work_ms', {}), 8)}. Workers busy {fmt(w.get('busy_ms'))}: {top(w.get('work_ms', {}), 8)}")
    lines.append("")
    lines += [f"#### Top app methods on the main thread, inclusive ms, with their callers: {b}", ""]
    for step in STEPS:
        prof = get(data, "steps", step, "profile")
        if not prof or "groups" not in prof:
            continue
        m = prof["groups"].get("main", {})
        items = [f"`{n.replace('chat.simplex.common.', '')}` {fmt(v)} (from `{c.replace('chat.simplex.common.', '').split('(')[0]}`)" for n, v, c in m.get("top_app_ms", [])[:8]]
        lines.append(f"- **{step}**: " + "; ".join(items))
    lines.append("")

print("\n".join(lines))
