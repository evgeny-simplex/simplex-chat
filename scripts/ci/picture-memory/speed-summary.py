import json
import pathlib
import statistics
import sys

rows = []
for path in sorted(pathlib.Path(sys.argv[1]).glob("speed-*.json")):
    rows += json.loads(path.read_text())

pictures = list(dict.fromkeys(r["picture"] for r in rows))


def cell(variant, operation, picture):
    found = [r for r in rows if r["variant"] == variant and r["operation"] == operation and r["picture"] == picture]
    rs = [r for r in found if "failure" not in r]
    if not rs:
        return next((r["failure"] for r in found), None)
    return (
        statistics.median(r["medianMs"] for r in rs),
        min(r["minMs"] for r in rs),
        max(r["maxMs"] for r in rs),
        statistics.median(r["peakGrowthMB"] for r in rs),
        len(rs),
    )


def show(c):
    return "–" if c is None else c if isinstance(c, str) else f"{c[0]:.0f} ({c[1]:.0f} to {c[2]:.0f})"


def ratio(a, b):
    return "–" if not isinstance(a, tuple) or not isinstance(b, tuple) or b[0] == 0 else f"{a[0] / b[0]:.2f}"


def peak(c):
    return "–" if not isinstance(c, tuple) else f"{c[3]:.1f}"


print("Times in ms: the median of the test runs' medians (the minimum to the maximum of all rounds); 7 rounds after 2 warm-up rounds in each run.")
print("Peak: the median growth of phys_footprint during a picture's 9 calls, over the footprint before them, in MiB.\n")
print("### Send: master's app and core against this branch's\n")
print("| Picture | Master's send | Branch's send | Branch / master | Master's peak | Branch's peak |")
print("|---|---|---|---|---|---|")
for p in pictures:
    m, b = cell("master", "send", p), cell("branch", "send", p)
    print(f"| {p} | {show(m)} | {show(b)} | {ratio(b, m)} | {peak(m)} | {peak(b)} |")
print("\n### Show: UIImage's decode against the sandbox's, in this branch's app\n")
print("| Picture | UIImage, master's app | UIImage, branch's app | Sandbox | Sandbox / UIImage | UIImage's peak | Sandbox's peak | Sandbox, picked limits |")
print("|---|---|---|---|---|---|---|---|")
for p in pictures:
    um, ub, s = cell("master", "show, UIImage", p), cell("branch", "show, UIImage", p), cell("branch", "show, sandbox", p)
    sp = cell("branch", "show, sandbox, picked limits", p)
    print(f"| {p} | {show(um)} | {show(ub)} | {show(s)} | {ratio(s, ub)} | {peak(ub)} | {peak(s)} | {show(sp)} |")
