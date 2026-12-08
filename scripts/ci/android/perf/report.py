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


def unchecked(step_data):
    status = get(step_data, "check", "status")
    return None if status in (None, "pass") else status


def fmt(v):
    if v is None:
        return "–"
    if isinstance(v, float):
        return f"{v:.0f}" if abs(v) >= 10 else f"{v:.1f}"
    return str(v)


lines = [f"## {title}", "", "### Checks", "", "A step's numbers count only when its check passed; a failed or pending step shows its check in place of the numbers.", "", "| build | pass | step | check | checked |", "|---|---|---|---|---|"]
for b in builds:
    for p in ["first", "timing", "profile", "first-2", "timing-2"]:
        for step in STEPS:
            c = get(load(b, p), "steps", step, "check")
            if c:
                lines.append(f"| {b} | {p} | {step} | {c['status']} | {c['detail']} |")
lines.append("")
for p, label in [("timing", "compiled as after a night (speed-profile)"), ("first", "first run after the install"), ("timing-2", "repeat, compiled"), ("first-2", "repeat, first run")]:
    data = {b: load(b, p) for b in builds}
    if not any(data.values()):
        continue
    lines += [f"### Timing: {label}", "", "| step | measure | " + " | ".join(builds) + " |", "|---|---|" + "---|" * len(builds)]
    rows = [
        ("first frame after the touch, ms", ("timing", "first_frame_ms")),
        ("response (tap: last frame with main-thread work; else last frame), ms", ("timing", "settled_ms")),
        ("longest wait between frames, ms", ("timing", "longest_gap_ms")),
        ("frames", ("timing", "frames", "count")),
        ("main thread per frame (doFrame) p50 / p90 / max, ms", None),
        ("doFrames over 16.7 / 100 / 700 ms", None),
        ("RenderThread per frame (DrawFrame, software GPU) p50 / p90 / max, ms", None),
        ("frame, doFrame start to DrawFrame end, p50 / p90 / max, ms", None),
        ("frames over 16.7 / 100 / 700 ms, doFrame start to DrawFrame end", None),
        ("gfxinfo janky frames of frames; p90 / p99, ms", None),
        ("message arrival to its row's first frame end p50 / p90 / max, ms", None),
        ("rows shown of messages arrived", None),
        ("lazy prefetch on the main thread in frames / between frames, ms", None),
        ("frames started late by prefetch after their vsync / its time, ms", None),
        ("main thread running, ms", ("timing", "main_states_ms", "running")),
        ("main thread runnable (waits for a CPU), ms", ("timing", "main_states_ms", "runnable")),
        ("GC collections / ms; main thread waits, ms", None),
        ("app CPU: main / render / coroutine workers / core threads / GC / JIT, ms", None),
    ]
    for step in STEPS:
        for name, path in rows:
            vals = []
            for b in builds:
                s = get(data[b], "steps", step)
                if s is None:
                    vals.append("–")
                    continue
                if unchecked(s):
                    vals.append(unchecked(s))
                    continue
                f = get(s, "timing", "frames") or {}
                if name.startswith("main thread per frame"):
                    vals.append(" / ".join(fmt(f.get(k)) for k in ("doframe_p50_ms", "doframe_p90_ms", "doframe_max_ms")))
                elif name.startswith("doFrames over"):
                    vals.append(" / ".join(fmt(f.get(k)) for k in ("doframe_over_16ms", "doframe_over_100ms", "doframe_over_700ms")))
                elif name.startswith("RenderThread per frame"):
                    vals.append(" / ".join(fmt(f.get(k)) for k in ("draw_p50_ms", "draw_p90_ms", "draw_max_ms")))
                elif name.startswith("frame, doFrame start"):
                    vals.append(" / ".join(fmt(f.get(k)) for k in ("total_p50_ms", "total_p90_ms", "total_max_ms")))
                elif name.startswith("frames over"):
                    vals.append(" / ".join(fmt(f.get(k)) for k in ("over_16ms", "over_100ms", "over_700ms")))
                elif name.startswith("gfxinfo"):
                    g = get(s, "gfxinfo") or {}
                    vals.append(f"{fmt(g.get('janky'))} of {fmt(g.get('frames'))}; {fmt(g.get('p90_ms'))} / {fmt(g.get('p99_ms'))}")
                elif name.startswith("message arrival"):
                    r = get(s, "timing", "rows") or {}
                    vals.append(" / ".join(fmt(r.get(k)) for k in ("p50_ms", "p90_ms", "max_ms")))
                elif name.startswith("rows shown"):
                    r = get(s, "timing", "rows") or {}
                    vals.append(f"{fmt(r.get('shown'))} of {fmt(r.get('messages'))}")
                elif name.startswith("lazy prefetch"):
                    r = get(s, "timing", "prefetch") or {}
                    vals.append(f"{fmt(r.get('in_frame_ms'))} / {fmt(r.get('between_frames_ms'))}")
                elif name.startswith("frames started late"):
                    r = get(s, "timing", "prefetch") or {}
                    vals.append(f"{fmt(r.get('frames_delayed'))} / {fmt(r.get('delay_ms'))}")
                elif name.startswith("GC"):
                    g = get(s, "timing", "gc") or {}
                    vals.append(f"{fmt(g.get('count'))} / {fmt(g.get('ms'))}; {fmt(g.get('main_wait_ms'))}")
                elif name.startswith("app CPU"):
                    c = get(s, "timing", "cpu_ms") or {}
                    vals.append(" / ".join(fmt(c.get(k)) for k in ("main", "RenderThread", "coroutine workers", "core threads", "GC daemon", "JIT")))
                else:
                    vals.append(fmt(get(s, *path)))
            if (step != "cold_start" or not name.startswith("first frame")) and (step == "burst" or not name.startswith(("message arrival", "rows shown"))):
                lines.append(f"| {step} | {name} | " + " | ".join(vals) + " |")
        if step == "cold_start":
            vals = [unchecked(get(data[b], "steps", step)) or fmt(get(data[b], "am_start_total_ms")) for b in builds]
            lines.append(f"| {step} | am start TotalTime, ms | " + " | ".join(vals) + " |")
    lines.append("")

for b in builds:
    data = load(b, "profile")
    if not data:
        continue
    lines += [f"### Sampled time by category: {b}", "", "ART sampling every 1 ms. Main thread: wall time by phase, while not waiting for a message; CPU time by work. Coroutine workers: CPU and wall time by work; core calls run under ARM translation.", ""]
    top = lambda d, n: ", ".join(f"{k} {fmt(v)}" for k, v in list(d.items())[:n])
    for step in STEPS:
        prof = get(data, "steps", step, "profile")
        if not prof or "groups" not in prof:
            continue
        if unchecked(get(data, "steps", step)):
            lines.append(f"- **{step}**: {unchecked(get(data, 'steps', step))}")
            continue
        m = prof["groups"].get("main", {})
        w = prof["groups"].get("coroutine workers", {})
        lines.append(f"- **{step}**: main busy {fmt(m.get('busy_ms'))} wall, {fmt(m.get('cpu_ms'))} CPU; phases (wall): {top(m.get('phase_ms', {}), 6)}; work (CPU): {top(m.get('work_cpu_ms', {}), 8)}. Workers {fmt(w.get('cpu_ms'))} CPU: {top(w.get('work_cpu_ms', {}), 6)}; wall in work: {top(w.get('work_ms', {}), 4)}; core calls: {w.get('core_calls', {})}")
    lines.append("")
    lines += [f"#### Top app methods on the main thread, inclusive CPU ms, with their callers: {b}", ""]
    for step in STEPS:
        prof = get(data, "steps", step, "profile")
        if not prof or "groups" not in prof or unchecked(get(data, "steps", step)):
            continue
        m = prof["groups"].get("main", {})
        items = [f"`{n.replace('chat.simplex.common.', '')}` {fmt(v)} (from `{c.replace('chat.simplex.common.', '').split('(')[0]}`)" for n, v, c in m.get("top_app_cpu_ms", [])[:8]]
        lines.append(f"- **{step}**: " + "; ".join(items))
    lines.append("")

print("\n".join(lines))
