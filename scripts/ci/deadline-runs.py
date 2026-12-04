#!/usr/bin/env python3
import argparse
import json
import os
import re
import subprocess
import time

SUMMARY_RE = re.compile(r"(\d+) examples?, (\d+) failures?")
FAILED_RE = re.compile(r"^\s*\d+\) (.*)$")
ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")


def ncpu():
    return int(subprocess.check_output(["sysctl", "-n", "hw.ncpu"]).strip())


def git_changes():
    out = subprocess.run(["git", "status", "--porcelain"], capture_output=True, text=True).stdout
    return [l[3:] for l in out.splitlines() if l.strip() and not l[3:].startswith("tests/tmp")]


def run(binary, args, log, timeout):
    subprocess.run(["git", "checkout", "--", "."], check=False)
    start = time.monotonic()
    try:
        with open(log, "w") as f:
            f.write("$ " + " ".join([binary] + args) + "\n")
            f.flush()
            rc = subprocess.run([binary] + args, stdout=f, stderr=subprocess.STDOUT, timeout=timeout).returncode
    except subprocess.TimeoutExpired:
        rc = "timeout"
    wall = round(time.monotonic() - start, 1)
    text = ANSI_RE.sub("", open(log, errors="replace").read())
    m = SUMMARY_RE.findall(text)
    failed = []
    lines = text.splitlines()
    for i, line in enumerate(lines):
        fm = FAILED_RE.match(line)
        if fm:
            failed.append(fm.group(1).strip() + " | " + " ".join(l.strip() for l in lines[i + 1 : i + 3]))
    changes = git_changes()
    subprocess.run(["git", "checkout", "--", "."], check=False)
    return {"args": args, "rc": rc, "wall": wall, "examples": int(m[-1][0]) if m else None, "failures": int(m[-1][1]) if m else None, "failed": failed, "changedFiles": changes}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--patterns", default="")
    ap.add_argument("--plan", default="1:20,2:10")
    ap.add_argument("--full", type=int, default=1)
    a = ap.parse_args()
    a.bin = os.path.abspath(a.bin)
    os.makedirs(a.out, exist_ok=True)
    os.makedirs("tests/tmp", exist_ok=True)
    cpus = ncpu()
    results = {"ncpu": cpus, "machine": os.uname().machine, "runs": []}
    selection = [arg for p in a.patterns.split(";") if p for arg in ("-m", p)]
    plan = []
    for item in [x for x in a.plan.split(",") if x]:
        factor, repeat = item.split(":")
        jobs = [] if factor == "1" else ["-j", str(int(factor) * cpus)]
        plan.append((f"group-j{factor}x", selection + jobs, int(repeat), 3600))
    plan.append(("full", [], a.full, 7200))
    for name, args, repeat, timeout in plan:
        for i in range(repeat):
            r = run(a.bin, args, os.path.join(a.out, f"{name}-{i}.log"), timeout)
            r["name"] = name
            results["runs"].append(r)
            json.dump(results, open(os.path.join(a.out, "results.json"), "w"), indent=1)
            print(name, i, r["rc"], r["wall"], r["examples"], r["failures"], r["failed"], r["changedFiles"], flush=True)
    report(results, os.path.join(a.out, "summary.md"))


def report(results, path):
    lines = [f"ncpu={results['ncpu']} machine={results['machine']}", ""]
    for name in sorted(set(r["name"] for r in results["runs"])):
        runs = [r for r in results["runs"] if r["name"] == name]
        failing = [r for r in runs if r["failures"] != 0]
        lines.append(f"## {name}: {len(runs)} runs, {len(failing)} with failures")
        lines.append(f"- args: {runs[0]['args']}")
        lines.append(f"- examples: {sorted(set(r['examples'] for r in runs), key=str)}")
        lines.append(f"- wall seconds: {sorted(r['wall'] for r in runs)}")
        counts = {}
        for r in runs:
            for t in r["failed"]:
                key = t.split(" | ")[0]
                counts[key] = counts.get(key, 0) + 1
        for t, n in sorted(counts.items(), key=lambda x: -x[1]):
            lines.append(f"- {n}x {t}")
        lines.append(f"- files changed by runs: {sorted(set(c for r in runs for c in r['changedFiles']))}")
        lines.append(f"- runs without a summary: {[r['rc'] for r in runs if r['failures'] is None]}")
        lines.append("")
    text = "\n".join(lines)
    open(path, "w").write(text)
    print(text)


if __name__ == "__main__":
    main()
