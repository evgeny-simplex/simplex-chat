#!/usr/bin/env python3
import argparse
import json
import os
import re
import subprocess
import time

CHANGED = [
    "reads the chain only in a free view slot and within one deadline, else answers unread",
    "fails a search whose reads together pass one deadline, though each read meets it",
    "fails a search whose terms text arrives past the deadline, and answers the text that fetch kept to the next search",
    "fails a status within its deadline when one method hangs",
    "reads a status and records within a deadline only concurrent reads meet",
    "bounds the wait for edit_pending from the request's arrival, counting the checks and the send",
]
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
    for line in text.splitlines():
        fm = FAILED_RE.match(line)
        if fm:
            failed.append(fm.group(1).strip())
    changes = git_changes()
    subprocess.run(["git", "checkout", "--", "."], check=False)
    return {
        "args": args,
        "rc": rc,
        "wall": wall,
        "examples": int(m[-1][0]) if m else None,
        "failures": int(m[-1][1]) if m else None,
        "failed": failed,
        "changedFiles": changes,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--names-default", type=int, default=20)
    ap.add_argument("--names-double", type=int, default=10)
    ap.add_argument("--full", type=int, default=1)
    a = ap.parse_args()
    a.bin = os.path.abspath(a.bin)
    os.makedirs(a.out, exist_ok=True)
    os.makedirs("tests/tmp", exist_ok=True)
    cpus = ncpu()
    results = {"ncpu": cpus, "machine": os.uname().machine, "runs": []}

    def save():
        json.dump(results, open(os.path.join(a.out, "results.json"), "w"), indent=1)

    plan = [("names-default", ["-m", "StoreService names"], a.names_default, 1800)]
    plan.append(("names-double", ["-m", "StoreService names", "-j", str(2 * cpus)], a.names_double, 1800))
    plan.append(("full", [], a.full, 7200))
    for name, args, repeat, timeout in plan:
        for i in range(repeat):
            r = run(a.bin, args, os.path.join(a.out, f"{name}-{i}.log"), timeout)
            r["name"] = name
            results["runs"].append(r)
            save()
            print(name, i, r["rc"], r["wall"], r["examples"], r["failures"], r["failed"], r["changedFiles"], flush=True)
    report(results, os.path.join(a.out, "summary.md"))


def report(results, path):
    lines = [f"ncpu={results['ncpu']} machine={results['machine']}", ""]
    for name in ("names-default", "names-double", "full"):
        runs = [r for r in results["runs"] if r["name"] == name]
        if not runs:
            continue
        failing = [r for r in runs if r["failures"] != 0]
        lines.append(f"## {name}: {len(runs)} runs, {len(failing)} with failures")
        lines.append(f"- wall seconds: {sorted(r['wall'] for r in runs)}")
        counts = {}
        for r in runs:
            for t in r["failed"]:
                counts[t] = counts.get(t, 0) + 1
        for t, n in sorted(counts.items(), key=lambda x: -x[1]):
            mark = "CHANGED " if any(c in t for c in CHANGED) else ""
            lines.append(f"- {mark}{n}x {t}")
        changed = [c for r in runs for c in r["changedFiles"]]
        lines.append(f"- files changed by runs: {sorted(set(changed))}")
        lines.append(f"- runs without a summary: {[r['rc'] for r in runs if r['failures'] is None]}")
        lines.append("")
    text = "\n".join(lines)
    open(path, "w").write(text)
    print(text)


if __name__ == "__main__":
    main()
