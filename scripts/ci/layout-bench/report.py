#!/usr/bin/env python3

import json
import os
import statistics
import sys

ENGINES = ["yoga-3.2.1", "yoga-main", "yoga-main-cache64", "taffy-0.16.1", "taffy-0.16.1-flex", "box-constraints"]
TARGETS = ["arm32-linux", "android-emu", "android-emu-slow", "linux-x64", "macos-arm64", "windows-x64"]
WIDTH = 360
FRAME_MS = 16.7
SLOW = "android-emu-slow"
SLOW_FLOOR_US = 50_000
COSTS = [0, 2, 10, 50]
MEMOS = ["none", "width memo", "line memo"]
MEMO_FIELDS = {
    "none": {"memo": False, "line_memo": False},
    "width memo": {"memo": True, "line_memo": False},
    "line memo": {"memo": False, "line_memo": True},
}


def load(root):
    entries = []
    for dirpath, _, files in os.walk(root):
        for f in files:
            if f == "results.jsonl":
                with open(os.path.join(dirpath, f)) as fh:
                    entries += [json.loads(line) for line in fh if line.strip()]
    return entries


def frame_files(root):
    found = {}
    for dirpath, _, files in os.walk(root):
        if "results.jsonl" not in files or not os.path.isdir(os.path.join(dirpath, "frames")):
            continue
        with open(os.path.join(dirpath, "results.jsonl")) as fh:
            first = fh.readline()
        if not first.strip():
            continue
        target = json.loads(first)["target"]
        for f in os.listdir(os.path.join(dirpath, "frames")):
            if f.endswith(".frames"):
                engine, scenario, direction, _ = f.rsplit(".", 3)
                with open(os.path.join(dirpath, "frames", f)) as fh:
                    found[(target, engine, scenario, direction)] = [tuple(map(int, line.split())) for line in fh if line.strip()]
    return found


def pick(entries, **match):
    return [e for e in entries if all(e.get(k) == v for k, v in match.items())]


def targets_of(entries):
    present = {e["target"] for e in entries}
    return [t for t in TARGETS if t in present] + sorted(present - set(TARGETS))


def ms(us):
    return f"{us / 1000:.2f}"


def across_passes(rows, key):
    values = [r[key] for r in rows if key in r]
    if not values:
        return None, None
    return statistics.median(values), (max(values) / min(values) if min(values) > 0 else None)


def failure(entries, **match):
    for e in pick(entries, **match):
        if e["measure"] == "timeout":
            return f"over {e['limit_s']} s"
        if e["measure"] == "error":
            return f"error {e['exit']}"
    return None


def cell(entries, measure, key, fmt, **match):
    rows = pick(entries, measure=measure, **match)
    value, spread = across_passes(rows, key)
    if value is None:
        return failure(entries, **match) or "—"
    if match.get("target") == SLOW and key.endswith("_us") and value < SLOW_FLOOR_US:
        return f"under {SLOW_FLOOR_US // 1000} ms"
    text = fmt(value)
    if spread is not None and spread > 1.25:
        text += f" (passes ×{spread:.1f})"
    return text


def table(title, header, rows, out):
    out.append(f"\n### {title}\n")
    out.append("| " + " | ".join(header) + " |")
    out.append("|" + "---|" * len(header))
    for r in rows:
        out.append("| " + " | ".join(r) + " |")


def opening(entries, out):
    for scenario, title in [("list40", "Opening the chat list, 40 rows: layout time, ms, p50 of each pass, median of passes"), ("chat60", "Opening a chat, 60 messages: layout time, ms"), ("list785", "785 chat-list rows at once: layout time, ms"), ("chat1000", "1,000 messages at once: layout time, ms")]:
        rows = []
        for t in targets_of(entries):
            r = [t]
            for e in ENGINES:
                ltr = cell(entries, "open", "layout_p50_us", ms, target=t, engine=e, scenario=scenario, dir="ltr")
                rtl = cell(entries, "open", "layout_p50_us", ms, target=t, engine=e, scenario=scenario, dir="rtl")
                r.append(f"{ltr} / {rtl}")
            rows.append(r)
        table(title + " (left to right / right to left)", ["target"] + ENGINES, rows, out)
    rows = []
    for t in targets_of(entries):
        r = [t]
        for e in ENGINES:
            r.append(" / ".join(cell(entries, "open", "build_p50_us", ms, target=t, engine=e, scenario=s, dir="ltr") for s in ["list40", "chat60"]))
        rows.append(r)
    table("Building the engine's tree before the first layout, ms (chat list 40 / chat 60), not part of the times above", ["target"] + ENGINES, rows, out)


def calls(base, costed, out):
    rows = []
    for e in ENGINES:
        r = [e]
        for s in ["list40", "chat60", "list785", "chat1000"]:
            base_open = pick(base, measure="open", engine=e, scenario=s, dir="ltr")
            if not base_open:
                r.append("—")
                continue
            parts = [f"{base_open[0]['calls']:,}"]
            for variant in MEMOS[1:]:
                memo_open = pick(costed, measure="open", engine=e, scenario=s, dir="ltr", cost_us=0, **MEMO_FIELDS[variant])
                parts.append(f"{memo_open[0]['measured']:,}" if memo_open else "—")
            text = " / ".join(parts)
            memo_hashes = {x["hash"] for x in costed if x.get("measure") == "open" and x.get("engine") == e and x.get("scenario") == s and x.get("dir") == "ltr"}
            if memo_hashes and memo_hashes != {base_open[0]["hash"]}:
                text += " (frames differ with a memo)"
            change = [x["calls_p50"] for x in pick(base, measure="change", engine=e, scenario=s, dir="ltr")]
            if change:
                text += f"; {change[0]:.0f}"
            r.append(text)
        rows.append(r)
    table(
        "Text measure calls in the first layout / measurements with the width memo / with the line memo; calls for one changed row, p50",
        ["engine", "list40", "chat60", "list785", "chat1000"],
        rows,
        out,
    )


def costs(costed, base, out):
    for t in [t for t in targets_of(costed)]:
        for scenario, measure, key, unit, title in [
            ("list40", "open", "layout_p50_us", ms, "Opening the chat list, 40 rows, ms"),
            ("chat60", "open", "layout_p50_us", ms, "Opening a chat, 60 messages, ms"),
            ("list785", "change", "p50_us", ms, "One changed chat-list row in a list of 785, ms, p50"),
            ("chat1000", "change", "p50_us", ms, "One changed message in a chat of 1,000, ms, p50"),
        ]:
            rows = []
            for cost in COSTS:
                for variant in MEMOS:
                    r = [f"{cost} µs" + (f", {variant}" if variant != "none" else "")]
                    for e in ENGINES:
                        source = base if cost == 0 and variant == "none" else costed
                        match = {"target": t, "engine": e, "scenario": scenario, "dir": "ltr"}
                        if source is costed:
                            match.update(cost_us=cost, **MEMO_FIELDS[variant])
                        r.append(cell(source, measure, key, unit, **match))
                    rows.append(r)
            table(f"{title}, {t}: measurer of fixed cost per call (busy wait), without a memo, with the width memo and with the line memo", ["cost per measure call"] + ENGINES, rows, out)


def trace_patterns(root, out):
    for dirpath, _, files in os.walk(root):
        if os.path.basename(dirpath) != "trace":
            continue
        for scenario in ["list40", "chat60"]:
            path = os.path.join(dirpath, f"taffy-0.16.1.{scenario}.txt")
            if not os.path.exists(path):
                continue
            counts = {}
            texts = set()
            distinct = set()
            with open(path) as fh:
                for line in fh:
                    parts = line.split()
                    texts.add(parts[0])
                    pattern = " ".join(parts[1:7]) + " known " + ("w" if parts[8] != "None" else "-") + ("h" if parts[9] != "None" else "-")
                    pattern += " available " + parts[11].split("(")[0] + " " + parts[12].split("(")[0]
                    counts[pattern] = counts.get(pattern, 0) + 1
                    distinct.add((parts[0], parts[8], parts[11]))
            rows = [[p, str(c)] for p, c in sorted(counts.items(), key=lambda pc: -pc[1])]
            rows.append([f"all calls, {len(texts)} texts; distinct (text, known width, available width)", f"{sum(counts.values())}; {len(distinct)}"])
            table(f"Taffy's measure calls in the first layout of {scenario}, by request (run mode, sizing mode, axis, known and available sizes)", ["request", "calls"], rows, out)
        return


def per_row(entries, out):
    for scenario, title in [("list785", "One chat-list row laid out alone, µs, p50 / p90 over 785 rows"), ("chat1000", "One message row laid out alone, µs, p50 / p90 over 1,000 rows")]:
        rows = []
        for t in targets_of(entries):
            r = [t]
            for e in ENGINES:
                p50 = cell(entries, "rows", "p50_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=scenario, dir="ltr")
                p90 = cell(entries, "rows", "p90_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=scenario, dir="ltr")
                r.append(f"{p50} / {p90}")
            rows.append(r)
        table(title, ["target"] + ENGINES, rows, out)


def changed(entries, out):
    for scenario, title in [("list785", "One changed chat-list row in a list of 785: relayout, µs, p50 / p90 of 100 changes; measure calls p50 / max"), ("chat1000", "One changed message in a chat of 1,000: relayout, µs, p50 / p90; measure calls p50 / max")]:
        rows = []
        for t in targets_of(entries):
            r = [t]
            for e in ENGINES:
                p50 = cell(entries, "change", "p50_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=scenario, dir="ltr")
                p90 = cell(entries, "change", "p90_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=scenario, dir="ltr")
                c50 = cell(entries, "change", "calls_p50", lambda v: f"{v:.0f}", target=t, engine=e, scenario=scenario, dir="ltr")
                cmax = cell(entries, "change", "calls_max", lambda v: f"{v:.0f}", target=t, engine=e, scenario=scenario, dir="ltr")
                r.append(f"{p50} / {p90}; {c50} / {cmax}")
            rows.append(r)
        table(title, ["target"] + ENGINES, rows, out)


def hostile(entries, out):
    rows = []
    for t in targets_of(entries):
        r = [t]
        for e in ENGINES:
            parts = []
            for s in ["deep50", "deep100"]:
                text = cell(entries, "whole", "layout_p50_us", ms, target=t, engine=e, scenario=s, dir="ltr")
                value, _ = across_passes(pick(entries, measure="whole", target=t, engine=e, scenario=s), "layout_p50_us")
                if value is not None and not text.startswith("under"):
                    text += f" ({value / 1000 / FRAME_MS:.2g} frames)"
                parts.append(text)
            r.append(" / ".join(parts))
        rows.append(r)
    table(f"Hostile tree sized by content, 50 / 100 levels: one layout, ms, and in {FRAME_MS} ms frames", ["target"] + ENGINES, rows, out)


def visits(entries, out):
    depths = [1, 10, 20, 30, 40, 50]
    found = sorted(pick(entries, measure="visits"), key=lambda x: (x["target"], x["scenario"], x["engine"]))
    rows = [
        [e["target"], e["engine"]] + [f"{e['computed'][d]:,}" for d in depths]
        for e in found
        if e["scenario"] == "deep50"
    ]
    if rows:
        table(
            "Yoga's computed layouts and measurements of the 3 nodes at each depth, one layout of deep50",
            ["target", "engine"] + [f"depth {d}" for d in depths],
            rows,
            out,
        )
    rows = [
        [e["target"], e["scenario"], e["engine"], f"{e['layouts']:,}", f"{e['measures']:,}", f"{e['cached_layouts'] + e['cached_measures']:,}", str(e["max_measure_cache"])]
        for e in found
    ]
    if rows:
        table(
            "Yoga's own counts in one layout: nodes laid out, measurements computed, requests answered from the cache, and maxMeasureCache, the entries a node had in use plus one at its busiest (9: all 8 in use, so a new measurement overwrites one)",
            ["target", "scenario", "engine", "layouts", "measurements", "cache hits", "cache entries"],
            rows,
            out,
        )


def replay(entries, out):
    rows = []
    for t in targets_of(entries):
        for e in ENGINES:
            for scenario, direction in [("list40", "ltr"), ("list40", "rtl"), ("chat60", "ltr"), ("chat60", "rtl"), ("list785", "ltr"), ("chat1000", "ltr"), ("deep50", "ltr")]:
                tool = pick(entries, measure="replay", part="layout", target=t, engine=e, scenario=scenario, dir=direction)
                if not tool:
                    continue
                ours, _ = across_passes(pick(entries, measure="open" if scenario != "deep50" else "whole", target=t, engine=e, scenario=scenario, dir=direction), "layout_p50_us")
                rows.append([t, e, f"{scenario} {direction}", f"{tool[0]['median_ms']:.3f}", ms(ours) if ours is not None else "—"])
    if rows:
        table("Yoga's capture-and-replay tool against this harness: layout median, ms", ["target", "engine", "capture", "Yoga's tool", "this harness"], rows, out)


def compare(a, b):
    if a is None or b is None:
        return None
    if len(a) != len(b):
        return -1
    return sum(1 for x, y in zip(a, b) if x != y)


def compared(diff, total):
    if diff is None:
        return "—"
    if diff < 0:
        return "node count differs"
    return "equal" if diff == 0 else f"{diff} of {total} differ"


def frames(root, out):
    found = frame_files(root)
    if not found:
        return
    reference = "linux-x64"
    keys = sorted({(s, d) for (_, _, s, d) in found})
    targets = [t for t in TARGETS if any(k[0] == t for k in found)] + sorted({k[0] for k in found} - set(TARGETS))
    rows = []
    for e in ENGINES:
        r = [e]
        for t in targets:
            diffs = [compare(found.get((reference, e, s, d)), found.get((t, e, s, d))) for s, d in keys]
            total = sum(len(found.get((reference, e, s, d)) or []) for s, d in keys)
            if any(x is None for x in diffs):
                r.append("—")
            elif any(x < 0 for x in diffs):
                r.append("node count differs")
            else:
                r.append(compared(sum(diffs), total))
        rows.append(r)
    table(f"Each engine's frames on every target against its frames on {reference}, all nodes of {len(keys)} layouts", ["engine"] + targets, rows, out)
    rows = []
    for e in ENGINES:
        r = [e]
        for s, d in keys:
            ref = found.get((reference, "yoga-3.2.1", s, d))
            r.append(compared(compare(ref, found.get((reference, e, s, d))), len(ref or [])))
        rows.append(r)
    table(f"Frames against Yoga 3.2.1 on {reference}, every node", ["engine"] + [f"{s} {d}" for s, d in keys], rows, out)
    rows = []
    for e in ENGINES:
        r = [e]
        for s in sorted({s for (s, _) in keys}):
            ltr = found.get((reference, e, s, "ltr"))
            rtl = found.get((reference, e, s, "rtl"))
            if ltr is None or rtl is None:
                r.append("—")
                continue
            off = [abs(b[0] - (WIDTH - a[0] - a[2])) if b[1:] == a[1:] else None for a, b in zip(ltr, rtl)]
            bad = sum(1 for x in off if x is None or x > 1)
            pixel = sum(1 for x in off if x == 1)
            text = "mirrored" if bad == 0 else f"{bad} of {len(ltr)} not mirrored"
            r.append(text + (f", {pixel} of {len(ltr)} off by 1 px" if pixel else ""))
        rows.append(r)
    table(f"Right to left on {reference}: every frame the mirror of its left-to-right frame", ["engine"] + sorted({s for (s, _) in keys}), rows, out)


def sizes(root, out):
    path = None
    for dirpath, _, files in os.walk(root):
        if "sizes.json" in files:
            path = os.path.join(dirpath, "sizes.json")
    if path is None:
        return
    with open(path) as fh:
        data = json.load(fh)
    stub = {v: data[f"stub.{v}"] for v in ("speed", "size") if f"stub.{v}" in data}
    contents = {
        "yoga-3.2.1": "flexbox; C++ exceptions and RTTI on; libc++ static",
        "yoga-main": "flexbox and grid; C++ exceptions and RTTI on; libc++ static",
        "taffy-0.16.1": "default features: flexbox, flexbox_balance, grid, block_layout, float_layout, calc, content_size, detailed_layout_info; panic abort",
        "taffy-0.16.1-flex": "std, taffy_tree, flexbox; panic abort",
        "taffy-0.16.1-flex-grid": "std, taffy_tree, flexbox, grid; panic abort",
        "box-constraints": "rows, columns, overlays; C",
    }
    rows = []
    for name, what in contents.items():
        for variant, label in [("speed", "-O2 / opt-level 3"), ("size", "-Os / opt-level s")]:
            key = f"{name}.{variant}"
            if key not in data or variant not in stub:
                continue
            raw, gz = data[key]["bytes"], data[key]["gzip"]
            rows.append([name, what, label, f"{raw:,}", f"{raw - stub[variant]['bytes']:+,}", f"{gz:,}", f"{gz - stub[variant]['gzip']:+,}"])
    if "stub.speed" in data:
        rows.append(["C library without an engine", "one function", "-O2", f"{data['stub.speed']['bytes']:,}", "0", f"{data['stub.speed']['gzip']:,}", "0"])
    table("Size on armeabi-v7a: stripped shared library with the engine and a small layout, bytes", ["engine", "contents", "build", "library", "added over a C library", "gzip -9", "added, gzip -9"], rows, out)


def taffy_harness(root, out):
    path = None
    for dirpath, _, files in os.walk(root):
        if "taffy-harness.json" in files:
            path = os.path.join(dirpath, "taffy-harness.json")
    if path is None:
        return
    with open(path) as fh:
        data = json.load(fh)
    rows = [[k, f"{v / 1e6:.3f}"] for k, v in sorted(data.items())]
    table("Taffy's own bench harness, super deep (linux-x64): Criterion median, ms", ["benchmark", "median"], rows, out)


def main():
    root = sys.argv[1]
    loaded = load(root)
    entries = [e for e in loaded if e.get("pass") not in ("cost", "trace", "visits")]
    costed = [e for e in loaded if e.get("pass") == "cost"]
    out = ["## B2: layout engines alone"]
    opening(entries, out)
    per_row(entries, out)
    changed(entries, out)
    calls(entries, costed, out)
    costs(costed, entries, out)
    trace_patterns(root, out)
    hostile(entries, out)
    visits([e for e in loaded if e.get("pass") == "visits"], out)
    sizes(root, out)
    frames(root, out)
    replay(entries, out)
    taffy_harness(root, out)
    errors = [e for e in loaded if e["measure"] in ("error", "capture-error", "replay-error")]
    if errors:
        out.append("\n### Errors\n")
        for e in errors:
            out.append(f"- {e['target']} {e.get('engine')} {e.get('scenario', '')} {e.get('dir', '')}: {e['measure']} {e.get('exit')}: {e.get('stderr', '')[-300:]!r}")
    print("\n".join(out))


main()
