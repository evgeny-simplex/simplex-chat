import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from breakdown import GHC_HEAP_END, GHC_HEAP_START, Intervals, file_category, parse_heap_info, parse_nmt  # noqa: E402

# Splits the memory of one snapshot on macOS (app-memory.sh) by the regions of `vmmap -w -interleaved`: each region by
# the address range that holds it (the GHC heap, the Java heap and the JVM's other reservations from jcmd), else by its
# type (malloc zones, graphics, stacks, other) or, for a mapped file or a library's segment, by its file.
# Two values per row: resident, and dirty plus swapped (compressed) memory, which is what the footprint counts.
# Usage: python3 breakdown-mac.py <snapshot dir>

MB = 1024 * 1024
UNITS = {"": 1, "B": 1, "K": 1024, "M": MB, "G": 1024 * MB, "T": 1024 * 1024 * MB}
LINE = re.compile(r"^(?P<type>\S.*?)\s+(?P<start>[0-9a-f]+)-(?P<end>[0-9a-f]+)\s+\[\s*(?P<v>[\d.]+[KMGT]?)\s+(?P<r>[\d.]+[KMGT]?)\s+(?P<d>[\d.]+[KMGT]?)\s+(?P<s>[\d.]+[KMGT]?)\s*\]\s+(?P<prot>\S+)\s*(?P<rest>.*)$")
GRAPHICS = ("IOAccelerator", "IOSurface", "CoreAnimation", "CG image", "CG raster data", "CoreUI image", "Metal", "IOKit", "CoreGraphics", "Accelerate")


def size(s):
    m = re.fullmatch(r"([\d.]+)([KMGT]?)", s)
    return int(float(m.group(1)) * UNITS[m.group(2)])


def read(path):
    return open(path, errors="replace").read() if os.path.exists(path) else ""


def region_row(rtype, detail):
    if rtype.startswith("MALLOC"):
        return "native heap: malloc zones"
    if rtype.startswith(GRAPHICS):
        return "graphics: GPU and window buffers"
    if rtype.startswith("Stack"):
        return "thread stacks"
    if rtype.startswith("__") or rtype.startswith("mapped file"):
        path = detail.split("  ")[-1].strip() if detail else ""
        m = re.search(r"(/\S.*)$", detail)
        path = m.group(1) if m else path
        if "libsimplex" in path or "/libHS" in path or "libapp-lib" in path:
            return "files: core library and GHC runtime"
        if "/runtime/" in path or "libjvm" in path or path.endswith("/modules") or path.endswith(".jsa"):
            return "files: JVM (libjvm, JDK libraries, modules, CDS)"
        return file_category(path) if path else "files: other"
    if "shared memory" in rtype.lower():
        return "shared memory"
    return "other: " + rtype


def main():
    snap = sys.argv[1]
    heap = parse_heap_info(read(os.path.join(snap, "heap-info.txt")))
    nmt = parse_nmt(read(os.path.join(snap, "nmt.txt")))
    ranges = [(GHC_HEAP_START, GHC_HEAP_END, "GHC heap")]
    if heap:
        ranges.append((heap["start"], heap["end"], "JVM heap"))
    ranges += [(s, e, "JVM mmap: " + c) for s, e, c in nmt["regions"] if c != "Java Heap"]
    known = Intervals(ranges)
    rows = {}
    for line in read(os.path.join(snap, "vmmap.txt")).splitlines():
        m = LINE.match(line)
        if not m:
            continue
        start = int(m.group("start"), 16)
        rtype = m.group("type").strip()
        if rtype.endswith("(reserved)") or "(reserved" in rtype:
            continue
        hit = known.find(start)
        name = hit[2] if hit else region_row(rtype, m.group("rest"))
        r = rows.setdefault(name, [0, 0])
        r[0] += size(m.group("r"))
        r[1] += size(m.group("d")) + size(m.group("s"))
    jvm_malloc = sum(c["malloc"] + c["arena"] for c in nmt["categories"].values())
    footprint = re.search(r"Physical footprint:\s+([\d.]+)([KMG])", read(os.path.join(snap, "vmmap.txt")))
    print("| row | resident MB | dirty and compressed MB |\n|---|---|---|")
    for name in sorted(rows, key=lambda n: -rows[n][1]):
        print("| %s | %.0f | %.0f |" % (name, rows[name][0] / MB, rows[name][1] / MB))
    print("| **sum** | %.0f | %.0f |" % (sum(r[0] for r in rows.values()) / MB, sum(r[1] for r in rows.values()) / MB))
    if footprint:
        print("| **physical footprint (vmmap)** | | %.0f |" % (float(footprint.group(1)) * UNITS[footprint.group(2)] / MB))
    if nmt["categories"]:
        print("\nJVM malloc (NMT, inside the malloc zones): %.0f MB" % (jvm_malloc / MB))
    if heap:
        print("JVM heap: used %.0f MB, committed %.0f MB" % (heap["used"] / MB, heap["committed"] / MB))
    events_path = os.path.join(snap, "heap-events.json")
    if os.path.exists(events_path):
        from breakdown import ghc_at
        meta = json.load(open(os.path.join(snap, "meta.json")))
        g = ghc_at(json.load(open(events_path)), meta["epoch"])
        if g.get("heap_live"):
            print("GHC: live %.0f MB at the last major GC, blocks in use %.0f MB, held %.0f MB" % (g["heap_live"] / MB, (g["blocks_size"] or 0) / MB, (g["heap_size"] or 0) / MB))
    json.dump({k: {"resident": v[0], "dirty_and_compressed": v[1]} for k, v in rows.items()}, open(os.path.join(snap, "breakdown-mac.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
