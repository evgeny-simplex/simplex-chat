#!/usr/bin/env python3
import argparse
import json
import os
import re
import statistics
import subprocess
import sys
import time

T1 = "/StoreService names: orders/registration view/reads the chain only in a free view slot and within one deadline, else answers unread/"
T2 = "/StoreService names: search/search/fails a search whose reads together pass one deadline, though each read meets it/"
SEED = "299911518"
TESTS = {"view": T1, "search": T2}

SUMMARY_RE = re.compile(r"(\d+) examples?, (\d+) failures?")
LINE_RE = re.compile(r"^(\d+) cap=(\d+) (\S+) ?(.*)$")
GC_RE = re.compile(r"gcs=(\d+) gcElapsedUs=(\d+)")


def run(binary, args, out, trace=None, rts=None, timeout=4800):
    env = dict(os.environ)
    env.pop("DEADLINE_TRACE", None)
    if trace:
        env["DEADLINE_TRACE"] = trace
    cmd = [binary] + args + (["+RTS"] + rts + ["-RTS"] if rts else [])
    subprocess.run(["git", "checkout", "--", "."], check=False, stderr=subprocess.DEVNULL)
    start = time.monotonic()
    try:
        with open(out, "w") as f:
            f.write("$ " + " ".join(cmd) + "\n")
            f.flush()
            p = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, env=env, timeout=timeout)
        rc = p.returncode
    except subprocess.TimeoutExpired:
        rc = "timeout"
    wall = time.monotonic() - start
    text = open(out, errors="replace").read()
    m = SUMMARY_RE.findall(text)
    examples, failures = (int(m[-1][0]), int(m[-1][1])) if m else (None, None)
    failed = [l.strip() for l in text.splitlines() if re.match(r"^\s*\d+\) ", l)]
    return {"rc": rc, "wall": round(wall, 3), "examples": examples, "failures": failures, "failed": failed}


def parse_trace(path):
    events = []
    if not path or not os.path.exists(path):
        return events
    for line in open(path, errors="replace"):
        m = LINE_RE.match(line.rstrip("\n"))
        if m:
            g = GC_RE.search(m.group(4))
            rest = re.sub(r" ?gcs=\d+ gcElapsedUs=.*$", "", m.group(4))
            events.append({"t": int(m.group(1)), "cap": int(m.group(2)), "ev": m.group(3), "rest": rest, "gcs": int(g.group(1)) if g else None, "gcUs": int(g.group(2)) if g else None})
    return events


def windows(events, marker, phases, start_ev, end_ev):
    out = []
    for i, e in enumerate(events):
        if e["ev"] != marker:
            continue
        phase = e["rest"].split(" ")[0]
        pm = re.search(r"port=(\d+)", e["rest"])
        if phase not in phases or not pm:
            continue
        url = "http://127.0.0.1:" + pm.group(1)
        j = next((k for k in range(i, len(events)) if events[k]["ev"] == start_ev and events[k]["rest"].startswith(url + " ")), None)
        if j is None:
            continue
        start = events[j]
        end = next((x for x in events[j:] if x["ev"] == end_ev and x["rest"].startswith(url + " ")), None)
        if not end:
            continue
        lo, hi = start["t"], end["t"] + 100000
        rpcs = [x for x in events if lo <= x["t"] <= hi and x["ev"] in ("rpc-end", "rpc-killed") and x["rest"].startswith(url + " ")]
        nodes = [x for x in events if lo <= x["t"] <= hi and x["ev"] in ("node-recv", "node-resp") and (":" + pm.group(1) + '"') in x["rest"]]
        out.append({
            "phase": phase,
            "port": pm.group(1),
            "elapsedMs": round((end["t"] - start["t"]) / 1000, 1),
            "outcome": end["rest"][len(url) + 1:],
            "gcs": (end["gcs"] - start["gcs"]) if start["gcs"] is not None and end["gcs"] is not None else None,
            "gcMs": round((end["gcUs"] - start["gcUs"]) / 1000, 1) if start["gcUs"] is not None and end["gcUs"] is not None else None,
            "rpcs": [(x["ev"], round((x["t"] - start["t"]) / 1000, 1), x["rest"][len(url) + 1:]) for x in rpcs],
            "node": [(x["ev"], round((x["t"] - start["t"]) / 1000, 1), x["rest"].split(" ")[-1]) for x in nodes],
        })
    return out


def analyse(trace):
    ev = parse_trace(trace)
    return {
        "view": windows(ev, "test-view-bounded", ("no-slot", "one-slot", "hang"), "view-start", "view-end"),
        "search": windows(ev, "test-one-deadline", ("first", "slow", "other"), "search-start", "search-end"),
    }


def busy(n):
    return [subprocess.Popen(["/bin/sh", "-c", "while :; do :; done"]) for _ in range(n)]


def stop(ps):
    for p in ps:
        p.kill()
    for p in ps:
        p.wait()


def ncpu():
    try:
        return int(subprocess.check_output(["sysctl", "-n", "hw.ncpu"]).strip())
    except Exception:
        return os.cpu_count() or 2


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--repeat", type=int, default=20)
    ap.add_argument("--experiments", default="alone,alone-traced,load,names,names-j16,full")
    ap.add_argument("--workdir", default=".")
    a = ap.parse_args()
    a.bin = os.path.abspath(a.bin)
    a.out = os.path.abspath(a.out)
    os.chdir(a.workdir)
    os.makedirs(a.out, exist_ok=True)
    os.makedirs("tests/tmp", exist_ok=True)
    results = {"host": {"ncpu": ncpu(), "uname": os.uname().version, "machine": os.uname().machine}, "experiments": {}}
    exps = a.experiments.split(",")

    def save():
        json.dump(results, open(os.path.join(a.out, "results.json"), "w"), indent=1)

    def repeated(name, trace, rts, extra=None):
        res = {}
        for key, pat in TESTS.items():
            runs = []
            for i in range(a.repeat):
                base = os.path.join(a.out, f"{name}-{key}-{i}")
                tr = os.path.abspath(base + ".trace") if trace else None
                r = run(a.bin, ["-m", pat, "--seed", SEED] + (extra or []), base + ".log", tr, rts)
                if tr:
                    r["trace"] = analyse(tr)
                runs.append(r)
                print(name, key, i, r["rc"], r["wall"], r["failures"], flush=True)
            res[key] = runs
        results["experiments"][name] = res
        save()

    def grouped(name, args, repeat, rts):
        runs = []
        for i in range(repeat):
            base = os.path.join(a.out, f"{name}-{i}")
            tr = os.path.abspath(base + ".trace")
            r = run(a.bin, args + ["--seed", SEED], base + ".log", tr, rts)
            r["trace"] = analyse(tr)
            runs.append(r)
            print(name, i, r["rc"], r["wall"], r["examples"], r["failures"], flush=True)
        results["experiments"][name] = runs
        save()

    if "alone" in exps:
        repeated("alone", False, None)
    if "alone-traced" in exps:
        repeated("alone-traced", True, ["-T"])
    if "load" in exps:
        ps = busy(2 * ncpu())
        try:
            repeated("load", True, ["-T"])
        finally:
            stop(ps)
    if "names" in exps:
        grouped("names", ["-m", "StoreService names"], 3, ["-T"])
    if "names-j16" in exps:
        grouped("names-j16", ["-m", "StoreService names", "-j", "16"], 3, ["-T", "-N16"])
    if "names-j16x10" in exps:
        grouped("names-j16x10", ["-m", "StoreService names", "-j", "16"], 10, ["-T", "-N16"])
    if "names-j16-A64m" in exps:
        grouped("names-j16-A64m", ["-m", "StoreService names", "-j", "16"], 10, ["-T", "-N16", "-A64m"])
    if "names-j16-qg" in exps:
        grouped("names-j16-qg", ["-m", "StoreService names", "-j", "16"], 10, ["-T", "-N16", "-qg"])
    if "full" in exps:
        grouped("full", [], 1, ["-T"])
    if "full-j16" in exps:
        grouped("full-j16", ["-j", "16"], 1, ["-T", "-N16"])
    save()
    report(results, os.path.join(a.out, "summary.md"))


def stats(xs):
    xs = [x for x in xs if x is not None]
    if not xs:
        return "-"
    return f"n={len(xs)} min={min(xs)} med={statistics.median(xs)} max={max(xs)}"


def report(results, path):
    lines = [f"host: {results['host']}", ""]
    details = []
    for name, res in results["experiments"].items():
        lines.append(f"## {name}")
        runs_by_key = res.items() if isinstance(res, dict) else [("all", res)]
        for key, runs in runs_by_key:
            failed = [r for r in runs if r["failures"] != 0]
            lines.append(f"- {key}: runs={len(runs)} failed={len(failed)} wall: {stats([r['wall'] for r in runs])}")
            for r in failed:
                lines.append(f"  - rc={r['rc']} failures={r['failures']} {r['failed'][:6]}")
            for t in ("view", "search"):
                ws = [w for r in runs for w in (r.get("trace") or {}).get(t, [])]
                for phase in sorted(set(w["phase"] for w in ws)):
                    pw = [w for w in ws if w["phase"] == phase]
                    outcomes = {}
                    for w in pw:
                        outcomes[w["outcome"][:60]] = outcomes.get(w["outcome"][:60], 0) + 1
                    lines.append(f"  - {t}/{phase} window ms: {stats([w['elapsedMs'] for w in pw])}; gc ms: {stats([w['gcMs'] for w in pw])}; outcomes: {outcomes}")
                    if phase in ("one-slot", "other"):
                        for w in pw:
                            details.append(f"### {name} {key} {t}/{phase} port={w['port']} elapsed={w['elapsedMs']}ms gcs={w['gcs']} gcMs={w['gcMs']} outcome={w['outcome']}")
                            details += [f"    {x}" for x in w["rpcs"]]
                            details += [f"    {x}" for x in w["node"]]
        lines.append("")
    open(path, "w").write("\n".join(lines))
    open(os.path.join(os.path.dirname(path), "details.md"), "w").write("\n".join(details))
    print("\n".join(lines))


if __name__ == "__main__":
    main()
