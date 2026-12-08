import os
import re
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import art_trace  # noqa: E402

# Usage: images.py <out dir> <build>...
# From the profile pass of each build: BitmapFactory decodes by caller and getLoadedImage calls, outermost entries and
# their inclusive thread CPU ms, on the main thread and on the other threads; entries are lower bounds, as the traces
# are sampled every 1 ms. From every pass: the memory of the app after its last step (dumpsys meminfo, Pss Total).

STEPS = ["open_chat", "chat_scroll", "burst"]
CALLERS = [
    ("Coil", "coil.decode.BitmapFactoryDecoder."),
    ("app decode", ".decodeSampledBitmapFromByteArray"),
    ("bounds", ".boundedImageSize"),
    ("previews", ".base64ToBitmap"),
]
COLUMNS = [c for c, _ in CALLERS] + ["other", "getLoadedImage"]
PASSES = ["first", "timing", "profile", "first-2", "timing-2"]
MEMORY = ["Native Heap", "Dalvik Heap", "Other mmap", "Unknown", "TOTAL", "Java Heap", "Code", "Graphics"]


def decodes(path):
    t = art_trace.parse(path)
    methods, threads, events = t["methods"], t["threads"], t["events"]
    main_tid = next((tid for tid, n in threads.items() if n == "main"), None)
    names = {}

    def nm(mid):
        if mid not in names:
            names[mid] = art_trace.name_of(methods, mid)
        return names[mid]

    def column(name, above):
        if name.startswith("android.graphics.BitmapFactory.decode"):
            if any(a.startswith("android.graphics.BitmapFactory.decode") for a in above):
                return None
            return next((c for c, frame in CALLERS if any(frame in a for a in above)), "other")
        if name.endswith(".getLoadedImage") and not any(a.endswith(".getLoadedImage") for a in above):
            return "getLoadedImage"
        return None

    totals = defaultdict(lambda: [0, 0])
    stacks = defaultdict(list)
    for tid, mid, action, cpu, _wall in events:
        st = stacks[tid]
        if action == 0:
            name = nm(mid)
            col = None
            if name.startswith("android.graphics.BitmapFactory.decode") or name.endswith(".getLoadedImage"):
                col = column(name, [nm(m) for m, _, _ in st])
            st.append((mid, cpu, col))
        else:
            while st:
                m, start, col = st.pop()
                if col is not None:
                    key = (col, "main" if tid == main_tid else "other")
                    totals[key][0] += 1
                    if cpu is not None and start is not None:
                        totals[key][1] += max(0, cpu - start)
                if m == mid:
                    break
    return totals


def cell(totals, col):
    n, us = (totals[(col, "main")][i] + totals[(col, "other")][i] for i in (0, 1))
    if n == 0:
        return "0"
    main_n, main_us = totals[(col, "main")]
    text = f"{n}/{us / 1000:.1f}"
    return text + (f" (main {main_n}/{main_us / 1000:.1f})" if main_n else "")


def memory(path):
    found = {}
    with open(path, errors="replace") as f:
        for line in f:
            m = re.match(r"^\s*(" + "|".join(MEMORY) + r"):?\s+(\d+)", line)
            if m and m.group(1) not in found:
                found[m.group(1)] = int(m.group(2))
    return found


# the last "cachemeasure" line of the pass: Coil's memory cache and the bytes cache, used of maximum, MB
def caches(path):
    last = None
    with open(path, errors="replace") as f:
        for line in f:
            m = re.search(r"cachemeasure: coil (\d+) of (\d+) bytes (\d+) of (\d+)", line)
            if m:
                last = [int(g) / 1048576 for g in m.groups()]
    return f"{last[0]:.1f} of {last[1]:.1f} | {last[2]:.1f} of {last[3]:.1f}" if last else "- | -"


def main():
    out, builds = sys.argv[1], sys.argv[2:]
    print("\n## Image decodes by caller (images.py)\n")
    print("Profile pass: outermost `BitmapFactory` decodes by the caller above them, and outermost `getLoadedImage` calls, as entries/inclusive thread CPU ms, with the main thread's share.\n")
    for step in STEPS:
        print(f"### {step}\n")
        print("| build | " + " | ".join(COLUMNS) + " |")
        print("|---|" + "---|" * len(COLUMNS))
        for build in builds:
            path = os.path.join(out, build, "profile", f"{step}.trace")
            if not os.path.exists(path):
                continue
            totals = decodes(path)
            print(f"| {build} | " + " | ".join(cell(totals, c) for c in COLUMNS) + " |")
        print()
    print("## Memory after the last step of each pass (images.py)\n")
    print("`dumpsys meminfo`, Pss Total, MB; Java Heap, Code and Graphics from its App Summary. The caches: the last `cachemeasure` line of the pass's logcat, used of maximum, MB.\n")
    print("| build | pass | " + " | ".join(MEMORY) + " | Coil cache | bytes cache |")
    print("|---|---|" + "---|" * (len(MEMORY) + 2))
    for build in builds:
        for p in PASSES:
            path = os.path.join(out, build, p, "meminfo.txt")
            if not os.path.exists(path):
                continue
            found = memory(path)
            log = os.path.join(out, build, p, "logcat.txt")
            cache = caches(log) if os.path.exists(log) else "- | -"
            print(f"| {build} | {p} | " + " | ".join(f"{found[k] / 1024:.1f}" if k in found else "-" for k in MEMORY) + f" | {cache} |")


main()
