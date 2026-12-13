import re
import sys

# Sums heaptrack_print's leaks (the allocations still held when the app was killed) by the library that called the
# allocator: the first frame of each backtrace outside the allocator itself (libc, libstdc++, heaptrack, the loader).
# The JVM's own mallocs (os::malloc) count as libjvm.
# Usage: python3 heaptrack-libs.py <heaptrack_print --print-leaks output>

UNITS = {"": 1, "B": 1, "K": 1e3, "KB": 1e3, "M": 1e6, "MB": 1e6, "G": 1e9, "GB": 1e9}
ALLOCATOR = ("libc.so", "libstdc++", "libheaptrack", "ld-linux", "libgcc_s")
HEAD = re.compile(r"^([\d.]+)([KMG]?B?) leaked over (\d+) calls? from")


def main():
    libs, entries, current = {}, [], None
    in_leaks = False
    for line in open(sys.argv[1], errors="replace"):
        line = line.rstrip("\n")
        if line.startswith("MEMORY LEAKS"):
            in_leaks = True
            continue
        if not in_leaks:
            continue
        m = HEAD.match(line)
        if m:
            current = {"bytes": float(m.group(1)) * UNITS[m.group(2)], "calls": int(m.group(3)), "lib": None, "frames": []}
            entries.append(current)
            continue
        if current is None:
            continue
        m = re.match(r"^\s+in (\S+)", line)
        if m:
            lib = m.group(1).rsplit("/", 1)[-1]
            if current["lib"] is None and not lib.startswith(ALLOCATOR):
                current["lib"] = lib
        elif line.startswith("  ") and not line.strip().startswith("at "):
            if len(current["frames"]) < 4:
                current["frames"].append(line.strip())
    for e in entries:
        libs[e["lib"] or "?"] = libs.get(e["lib"] or "?", 0) + e["bytes"]
    total = sum(libs.values())
    print("| library | MB held | share |\n|---|---|---|")
    for lib, b in sorted(libs.items(), key=lambda kv: -kv[1]):
        print("| %s | %.1f | %.0f%% |" % (lib, b / 1e6, 100 * b / total if total else 0))
    print("| **total** | %.1f | |" % (total / 1e6))
    print("\nLargest sites:\n")
    for e in sorted(entries, key=lambda e: -e["bytes"])[:25]:
        print("- %.1f MB, %d calls, %s: %s" % (e["bytes"] / 1e6, e["calls"], e["lib"], " < ".join(e["frames"])))


if __name__ == "__main__":
    main()
