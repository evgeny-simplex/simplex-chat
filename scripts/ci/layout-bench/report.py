#!/usr/bin/env python3

import json
import os
import statistics
import sys

ENGINES = ["f1", "f1-kiwi", "f1-yoga", "f1-css", "f2", "f3", "f3-none", "box-constraints"]
TARGETS = ["arm32-linux", "android-emu", "android-emu-slow", "linux-x64", "macos-arm64", "windows-x64"]
WIDTH = 360
FRAME_MS = 16.7
SLOW = "android-emu-slow"
SLOW_FLOOR_US = 50_000
HOSTILE = ["deep", "deepgrow", "deepshrink", "deepalt", "deepgrid", "deepsolve"]
DEPTHS = (50, 100, 200)
REFERENCE_ENGINE = "f1-css"
REFERENCE_TARGET = "linux-x64"


def load(root):
    entries = []
    for dirpath, _, files in os.walk(root):
        for f in files:
            if f == "results.jsonl":
                with open(os.path.join(dirpath, f)) as fh:
                    entries += [json.loads(line) for line in fh if line.strip()]
    return entries


def frame_line(line):
    parts = line.split()
    return None if parts == ["hidden"] else tuple(map(int, parts))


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
                    found[(target, engine, scenario, direction)] = [frame_line(line) for line in fh if line.strip()]
    return found


def expectations(path):
    records = {}
    current = None
    for line in open(path):
        parts = line.split()
        if not parts:
            continue
        if parts[0] == "scenario":
            current = {"ltr": {}, "rtl": {}, "nodes": 0}
            records[parts[1]] = current
        elif parts[0] in ("expect", "expect-rtl"):
            node = int(parts[1])
            frame = None if parts[2] == "hidden" else tuple(map(int, parts[2:6]))
            current["rtl" if parts[0] == "expect-rtl" else "ltr"][node] = frame
        elif parts[0].lstrip("-").isdigit():
            current["nodes"] += 1
    for record in records.values():
        root = record["ltr"].get(0)
        width = root[2] if root else 0
        for node, frame in record["ltr"].items():
            if node not in record["rtl"]:
                record["rtl"][node] = None if frame is None else (width - frame[0] - frame[2], frame[1], frame[2], frame[3])
    return records


def pick(entries, **match):
    return [e for e in entries if all(e.get(k) == v for k, v in match.items())]


def targets_of(entries):
    present = {e["target"] for e in entries}
    return [t for t in TARGETS if t in present] + sorted(present - set(TARGETS))


def engines_of(entries):
    present = {e.get("engine") for e in entries}
    return [e for e in ENGINES if e in present] + sorted(e for e in present - set(ENGINES) if e)


def ms(us):
    return f"{us / 1000:.3f}" if us < 1000 else f"{us / 1000:.2f}"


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
        if e["measure"] == "skipped":
            return "over the limit in an earlier pass"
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


def records(path, found, engines, out):
    if not path or not os.path.exists(path):
        return
    expected = expectations(path)
    targets = sorted({k[0] for k in found if k[2] in expected})
    if not targets:
        return
    target = REFERENCE_TARGET if REFERENCE_TARGET in targets else targets[0]
    rows, details, passed = [], [], {e: 0 for e in engines}
    for name, record in expected.items():
        r = [name]
        for e in engines:
            verdicts = []
            for direction in ["ltr", "rtl"]:
                got = found.get((target, e, name, direction))
                if got is None:
                    verdicts.append("—")
                    continue
                wrong = [n for n, frame in sorted(record[direction].items()) if n >= len(got) or got[n] != frame]
                verdicts.append("pass" if not wrong else f"{len(wrong)} of {len(record[direction])}")
                for n in wrong[:6]:
                    details.append([e, name, direction, str(n), str(record[direction][n]), str(got[n]) if n < len(got) else "missing"])
            if verdicts == ["pass", "pass"]:
                passed[e] += 1
            r.append(" / ".join(verdicts))
        rows.append(r)
    table(f"Layout records on {target}: nodes whose frame differs from the expected frame, left to right / right to left", ["record"] + engines, rows, out)
    table("Records passed in both directions", ["engine", "passed", "of"], [[e, str(passed[e]), str(len(expected))] for e in engines], out)
    if details:
        table("Differing frames (first 6 per record and direction)", ["engine", "record", "dir", "node", "expected", "got"], details, out)
    rows = []
    for e in engines:
        r = [e]
        for t in targets:
            diffs = 0
            seen = 0
            for name in expected:
                for d in ["ltr", "rtl"]:
                    a, b = found.get((target, e, name, d)), found.get((t, e, name, d))
                    if a is None or b is None:
                        continue
                    seen += 1
                    diffs += sum(1 for x, y in zip(a, b) if x != y) + abs(len(a) - len(b))
            r.append("—" if seen == 0 else "equal" if diffs == 0 else f"{diffs} differ")
        rows.append(r)
    table(f"Record frames on each target against {target}", ["engine"] + targets, rows, out)


def opening(entries, engines, out):
    for scenario, title in [("list40", "Opening the chat list, 40 rows: layout time, ms"), ("chat60", "Opening a chat, 60 messages: layout time, ms"), ("list785", "785 chat-list rows at once: layout time, ms"), ("chat1000", "1,000 messages at once: layout time, ms")]:
        rows = []
        for t in targets_of(entries):
            r = [t]
            for e in engines:
                ltr = cell(entries, "open", "layout_p50_us", ms, target=t, engine=e, scenario=scenario, dir="ltr")
                rtl = cell(entries, "open", "layout_p50_us", ms, target=t, engine=e, scenario=scenario, dir="rtl")
                r.append(f"{ltr} / {rtl}")
            rows.append(r)
        table(title + " (left to right / right to left), p50 of each pass, median of passes", ["target"] + engines, rows, out)


def changed(entries, engines, out):
    for scenario, title in [("list785", "One changed chat-list row in a list of 785: relayout, µs, p50 / p90; measure calls p50 / max"), ("chat1000", "One changed message in a chat of 1,000: relayout, µs, p50 / p90; measure calls p50 / max")]:
        rows = []
        for t in targets_of(entries):
            r = [t]
            for e in engines:
                p50 = cell(entries, "change", "p50_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=scenario, dir="ltr")
                p90 = cell(entries, "change", "p90_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=scenario, dir="ltr")
                c50 = cell(entries, "change", "calls_p50", lambda v: f"{v:.0f}", target=t, engine=e, scenario=scenario, dir="ltr")
                cmax = cell(entries, "change", "calls_max", lambda v: f"{v:.0f}", target=t, engine=e, scenario=scenario, dir="ltr")
                r.append(f"{p50} / {p90}; {c50} / {cmax}")
            rows.append(r)
        table(title, ["target"] + engines, rows, out)


def calls(entries, engines, out):
    rows = []
    for e in engines:
        r = [e]
        for s in ["list40", "chat60", "list785", "chat1000"]:
            found = pick(entries, measure="open", engine=e, scenario=s, dir="ltr")
            if not found:
                r.append("—")
                continue
            computed = found[0].get("computed")
            r.append(f"{found[0]['calls']:,}" + (f"; {computed:,} / {found[0]['nodes']:,}" if computed else ""))
        rows.append(r)
    table("Text measure calls in the first layout; node measurements computed / nodes", ["engine", "list40", "chat60", "list785", "chat1000"], rows, out)


def hostile(entries, engines, out):
    for kind in HOSTILE:
        rows = []
        for t in targets_of(entries):
            r = [t]
            for e in engines:
                parts = []
                for depth in DEPTHS:
                    s = f"{kind}{depth}"
                    text = cell(entries, "whole", "layout_p50_us", ms, target=t, engine=e, scenario=s, dir="ltr")
                    found = pick(entries, measure="whole", target=t, engine=e, scenario=s)
                    if found and found[0].get("computed"):
                        text += f" ({found[0]['computed'] / found[0]['nodes']:.2g} per node)"
                    parts.append(text)
                r.append(" / ".join(parts))
            rows.append(r)
        table(f"Hostile tree {kind}, {' / '.join(map(str, DEPTHS))} levels: one layout, ms, and node measurements per node", ["target"] + engines, rows, out)


def solver(entries, engines, out):
    names = sorted({e["scenario"] for e in entries if e.get("measure") == "warm"})
    rows = []
    for t in targets_of(entries):
        for s in names:
            r = [t, s]
            for e in engines:
                cold = cell(entries, "record", "solver_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=s, dir="ltr")
                whole = cell(entries, "record", "layout_p50_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=s, dir="ltr")
                warm = cell(entries, "warm", "solver_p50_us", lambda v: f"{v:.1f}", target=t, engine=e, scenario=s, dir="ltr")
                r.append(f"{cold} of {whole}; {warm}")
            rows.append(r)
    if rows:
        table("Constraint containers of the records: solver µs of a cold layout (solver built and solved), of its whole layout µs, p50; solver µs of a warm relayout with every text changed, p50", ["target", "record"] + engines, rows, out)
    rows = []
    for e in sorted(pick(entries, scenario="wall"), key=lambda x: (x["target"], x["engine"])):
        if e["measure"] == "wall":
            rows.append([e["target"], e["engine"], f"{e['p50_us'] / 1000:.2f}", f"{e['sum']:.4f}", str(e.get("refused", 0))])
        elif e["measure"] == "timeout":
            rows.append([e["target"], e["engine"], f"over {e['limit_s']} s", "—", "—"])
    if rows:
        table("Kiwi's degenerate wall (9 levels × 40 stations, strong gaps): build and solve, ms; sum of the 360 values; refused constraints", ["target", "engine", "ms", "sum", "refused"], rows, out)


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
        "f1": "box constraints, flex, grid, wrap, text protocol, references, conditions, alternatives, overlays, constraint containers; Amoeba; C",
        "f1-kiwi": "as f1, with Kiwi main; libc++ static",
        "f2": "Taffy 0.17 flexbox and grid, our node types, kasuari; panic abort",
        "f3": "Yoga main with 64 cached measurements, our parts, Kiwi main; libc++ static",
        "box-constraints": "B2's engine: rows, columns, overlays; C",
    }
    rows = []
    for name, what in contents.items():
        for variant, label in [("speed", "-O2 / opt-level 3"), ("size", "-Os / opt-level s")]:
            key = f"{name}.{variant}"
            if key not in data or variant not in stub:
                continue
            raw, gz = data[key]["bytes"], data[key]["gzip"]
            rows.append([name, what, label, f"{raw:,}", f"{raw - stub[variant]['bytes']:+,}", f"{gz:,}", f"{gz - stub[variant]['gzip']:+,}"])
    table("Size on armeabi-v7a: stripped shared library with the engine and a small layout, bytes", ["engine", "contents", "build", "library", "added over a C library", "gzip -9", "added, gzip -9"], rows, out)


def difference(ref, got):
    if ref is None or got is None:
        return "—"
    if len(ref) != len(got):
        return "node count differs"
    diff = sum(1 for a, b in zip(ref, got) if a != b)
    return "equal" if diff == 0 else f"{diff} of {len(ref)} differ"


def screens(found, engines, out):
    keys = sorted({(s, d) for (_, _, s, d) in found if s in ("list40", "chat60", "list785", "chat1000")})
    if not keys:
        return
    rows = []
    for e in engines:
        r = [e]
        for s, d in keys:
            r.append(difference(found.get((REFERENCE_TARGET, REFERENCE_ENGINE, s, d)), found.get((REFERENCE_TARGET, e, s, d))))
        rows.append(r)
    table(f"Screen frames against {REFERENCE_ENGINE} on {REFERENCE_TARGET}", ["engine"] + [f"{s} {d}" for s, d in keys], rows, out)
    targets = sorted({k[0] for k in found})
    rows = []
    for e in engines:
        r = [e]
        for t in targets:
            diffs = [(found.get((REFERENCE_TARGET, e, s, d)), found.get((t, e, s, d))) for s, d in keys]
            if any(a is None or b is None for a, b in diffs):
                r.append("—")
            else:
                n = sum(sum(1 for x, y in zip(a, b) if x != y) + abs(len(a) - len(b)) for a, b in diffs)
                r.append("equal" if n == 0 else f"{n} differ")
        rows.append(r)
    table(f"Screen frames on each target against {REFERENCE_TARGET}", ["engine"] + targets, rows, out)


def hostile_frames(found, engines, out):
    names = [f"{kind}{depth}" for kind in HOSTILE for depth in DEPTHS]
    for reference in ("f1-css",):
        rows = [[s] + [difference(found.get((REFERENCE_TARGET, reference, s, "ltr")), found.get((REFERENCE_TARGET, e, s, "ltr"))) for e in engines] for s in names]
        table(f"Hostile tree frames against {reference} on {REFERENCE_TARGET}, left to right", ["tree"] + engines, rows, out)


def main():
    root = sys.argv[1]
    records_path = sys.argv[2] if len(sys.argv) > 2 else None
    loaded = load(root)
    entries = [e for e in loaded if e.get("pass") not in ("cost", "trace", "visits")]
    engines = engines_of(loaded)
    found = frame_files(root)
    out = ["## B3: finalists"]
    records(records_path, found, engines, out)
    opening(entries, engines, out)
    changed(entries, engines, out)
    calls(entries, engines, out)
    hostile(entries, engines, out)
    solver(entries, engines, out)
    sizes(root, out)
    screens(found, engines, out)
    hostile_frames(found, engines, out)
    errors = [e for e in loaded if e["measure"] in ("error", "capture-error", "replay-error")]
    if errors:
        out.append("\n### Errors\n")
        for e in errors:
            out.append(f"- {e['target']} {e.get('engine')} {e.get('scenario', '')} {e.get('dir', '')}: {e['measure']} {e.get('exit')}: {e.get('stderr', '')[-300:]!r}")
    print("\n".join(out))


main()
