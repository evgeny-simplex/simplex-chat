import json
import os
import re
import sys

# Splits the resident memory of one snapshot of the app's process so that every resident page is in one row:
#   - file-backed mappings by the file they map: the core's libraries, the JVM's, Skia's, VLC's, fonts, system ones;
#   - shared memory;
#   - anonymous memory, page by page (residency.json), the zero page excluded, by the address range that holds the
#     page: the Java heap (GC.heap_info), the GHC heap (the RTS reserves its heap from 0x4200000000, rts/posix/OSMem.c), the JVM's other
#     reservations by Native Memory Tracking category (VM.native_memory detail), the stacks of the other threads
#     (their stack pointers in /proc/<pid>/task/<tid>/syscall), glibc's malloc arenas, and the rest.
# The JVM's own mallocs (NMT malloc and arena) are inside the malloc arenas and the rest of anonymous memory; their
# total is a row of its own, subtracted from those.
# Usage: python3 breakdown.py <snapshot dir> [<heap events .json>] > breakdown.json

PAGE = 4096
MB = 1024 * 1024
GHC_HEAP_START = 0x4200000000
GHC_HEAP_END = GHC_HEAP_START + (1 << 40) + (1 << 32)
ARENA_SIZE = 64 * MB


def read(path):
    with open(path, errors="replace") as f:
        return f.read()


def parse_smaps(text):
    vmas = []
    head = re.compile(r"^([0-9a-f]+)-([0-9a-f]+) (\S{4}) \S+ \S+ \S+\s*(.*)$")
    for line in text.splitlines():
        m = head.match(line)
        if m:
            vmas.append({"start": int(m.group(1), 16), "end": int(m.group(2), 16), "perms": m.group(3), "path": m.group(4).strip()})
            continue
        m = re.match(r"^(\w+):\s+(\d+) kB$", line)
        if m and vmas:
            vmas[-1][m.group(1)] = int(m.group(2)) * 1024
    return vmas


def parse_heap_info(text):
    m = re.search(r"garbage-first heap\s+total (\d+)K, used (\d+)K \[0x([0-9a-f]+), 0x([0-9a-f]+)\)", text)
    if not m:
        return None
    info = {"committed": int(m.group(1)) * 1024, "used": int(m.group(2)) * 1024, "start": int(m.group(3), 16), "end": int(m.group(4), 16)}
    m = re.search(r"region size (\d+)K, (\d+) young \((\d+)K\), (\d+) survivors \((\d+)K\)", text)
    if m:
        info.update({"region": int(m.group(1)) * 1024, "young": int(m.group(3)) * 1024, "survivors": int(m.group(5)) * 1024})
    return info


def kb(s):
    return int(s) * 1024


def parse_nmt(text):
    categories, regions = {}, []
    current = None
    for line in text.splitlines():
        m = re.match(r"^-\s+(.+?) \(reserved=(\d+)KB, committed=(\d+)KB\)", line)
        if m:
            current = {"reserved": kb(m.group(2)), "committed": kb(m.group(3)), "malloc": 0, "mmap_committed": 0, "arena": 0, "stack_committed": 0}
            categories[m.group(1)] = current
            continue
        if line.startswith("Virtual memory map:") or line.startswith("Details:"):
            current = None
        if current is not None:
            m = re.search(r"\(malloc=(\d+)KB", line)
            if m:
                current["malloc"] = kb(m.group(1))
            m = re.search(r"\(mmap: reserved=(\d+)KB, committed=(\d+)KB", line)
            if m:
                current["mmap_committed"] = kb(m.group(2))
            m = re.search(r"\(arena=(\d+)KB", line)
            if m:
                current["arena"] = kb(m.group(1))
            m = re.search(r"\(stack: reserved=(\d+)KB, committed=(\d+)KB", line)
            if m:
                current["stack_committed"] = kb(m.group(2))
            m = re.search(r"\(tracking overhead=(\d+)KB", line)
            if m:
                current["tracking_overhead"] = kb(m.group(1))
        # memReporter.cpp: "[base - end] reserved[ and committed] <size> for <category>[ from]", a stack following " from"
        m = re.match(r"^\[0x([0-9a-f]+) - 0x([0-9a-f]+)\] reserved(?: and committed)? \d+[KMG]?B for (.+?)(?: from)?\s*$", line)
        if m:
            regions.append((int(m.group(1), 16), int(m.group(2), 16), m.group(3)))
    total = re.search(r"Total: reserved=(\d+)KB, committed=(\d+)KB", text)
    return {"categories": categories, "regions": sorted(regions), "total_committed": kb(total.group(2)) if total else None}


def parse_threads(text):
    threads = []
    for line in text.splitlines():
        parts = line.split("\t")
        if len(parts) >= 3:
            fields = parts[2].split()
            sp = int(fields[-2], 16) if len(fields) >= 3 and fields[-2].startswith("0x") else None
            threads.append({"tid": parts[0], "name": parts[1], "sp": sp})
    return threads


def file_category(path):
    base = os.path.basename(path.replace(" (deleted)", ""))
    if path.startswith(("/SYSV", "/memfd:", "/dev/shm", "/dev/zero")):
        return "shared memory"
    if base.startswith("simplex_v1_"):
        return "files: databases"
    if "/lib/app/resources/" in path and (base.startswith(("libsimplex", "libHS", "libffi")) or base.startswith("libapp-lib")):
        return "files: core library and GHC runtime"
    if "skiko" in base:
        return "files: Skia (skiko)"
    if "vlc" in path.lower():
        return "files: VLC"
    if "/lib/runtime/" in path:
        return "files: JVM (libjvm, JDK libraries, modules, CDS)"
    if base.endswith(".jar"):
        return "files: app jars"
    if base.endswith((".ttf", ".otf", ".ttc", ".pcf", ".cache-9", ".cache-8")) or "/fonts/" in path or "fontconfig" in path:
        return "files: fonts"
    if path.startswith(("/usr/lib", "/lib", "/usr/share")):
        return "files: system libraries and data"
    return "files: other"


class Intervals:
    def __init__(self, items):
        self.items = sorted(items)

    def find(self, addr):
        lo, hi = 0, len(self.items)
        while lo < hi:
            mid = (lo + hi) // 2
            if self.items[mid][1] <= addr:
                lo = mid + 1
            else:
                hi = mid
        if lo < len(self.items) and self.items[lo][0] <= addr < self.items[lo][1]:
            return self.items[lo]
        return None


def split_run(start, length, intervals):
    """Splits the run [start, start + length) by the intervals, yielding (bytes, label or None)."""
    pos, end = start, start + length
    items = intervals.items
    while pos < end:
        hit = intervals.find(pos)
        if hit:
            stop = min(end, hit[1])
            yield stop - pos, hit[2]
        else:
            nxt = next((it[0] for it in items if it[0] > pos), end)
            stop = min(end, nxt)
            yield stop - pos, None
        pos = stop


def is_arena(vmas, i):
    v = vmas[i]
    if v["path"] or v["perms"][:2] != "rw" or v["start"] % ARENA_SIZE:
        return False
    if v["end"] - v["start"] == ARENA_SIZE:
        return True
    return i + 1 < len(vmas) and vmas[i + 1]["perms"].startswith("---") and vmas[i + 1]["start"] == v["end"] and vmas[i + 1]["end"] - v["start"] == ARENA_SIZE


def breakdown(snap, heap_events):
    smaps = parse_smaps(read(os.path.join(snap, "smaps.txt")))
    residency = json.load(open(os.path.join(snap, "residency.json")))
    heap = parse_heap_info(read(os.path.join(snap, "heap-info.txt"))) if os.path.exists(os.path.join(snap, "heap-info.txt")) else None
    nmt_path = os.path.join(snap, "nmt.txt")
    nmt = parse_nmt(read(nmt_path)) if os.path.exists(nmt_path) else {"categories": {}, "regions": [], "total_committed": None}
    threads = parse_threads(read(os.path.join(snap, "threads.txt"))) if os.path.exists(os.path.join(snap, "threads.txt")) else []
    meta = json.load(open(os.path.join(snap, "meta.json")))

    rows = {}

    def add(name, value):
        rows[name] = rows.get(name, 0) + value

    total_rss = sum(v.get("Rss", 0) for v in smaps)
    total_swap = sum(v.get("Swap", 0) for v in smaps)
    # the GHC runtime returns memory with MADV_FREE (rts/posix/OSMem.c, osDecommitMemory): such pages stay resident,
    # counted as LazyFree, until the kernel needs them
    ghc_lazyfree = sum(v.get("LazyFree", 0) for v in smaps if GHC_HEAP_START <= v["start"] < GHC_HEAP_END)
    lazyfree = sum(v.get("LazyFree", 0) for v in smaps)
    files = {}
    for v in smaps:
        p = v["path"]
        if p and not p.startswith("["):
            cat = file_category(p)
            add(cat, v.get("Rss", 0))
            if cat.startswith("files"):
                files.setdefault(cat, {})
                key = os.path.basename(p)
                files[cat][key] = files[cat].get(key, 0) + v.get("Rss", 0)

    ranges = []
    if heap:
        ranges.append((heap["start"], heap["end"], "JVM heap"))
    ranges.append((GHC_HEAP_START, GHC_HEAP_END, "GHC heap"))
    for start, end, cat in nmt["regions"]:
        if cat == "Java Heap":
            continue
        ranges.append((start, end, "JVM mmap: " + cat))
    jvm_ranges = Intervals(ranges)

    vma_index = {(v["start"], v["end"]): i for i, v in enumerate(smaps)}
    jvm_stack_regions = Intervals([r for r in nmt["regions"] if r[2] == "Thread Stack"])
    native_stacks = {}
    for t in threads:
        if t["sp"] is None or jvm_stack_regions.find(t["sp"]):
            continue
        for v in smaps:
            if v["start"] <= t["sp"] < v["end"] and not (v["path"] and not v["path"].startswith("[")):
                native_stacks.setdefault((v["start"], v["end"]), []).append(t["name"])
                break

    swapped = 0
    resident_anon = 0
    zero_pages = 0
    for r in residency:
        i = vma_index.get((r["start"], r["end"]))
        if r["path"] == "[heap]":
            base = "malloc: main arena ([heap])"
        elif i is not None and is_arena(smaps, i):
            base = "malloc: thread arenas"
        elif (r["start"], r["end"]) in native_stacks:
            base = "native thread stacks"
        elif r["path"] == "[stack]":
            base = "native thread stacks"
        else:
            base = "other anonymous"
        for start, npages, kind in r["runs"]:
            if kind == "s":
                swapped += npages * PAGE
                continue
            if kind == "z":
                zero_pages += npages * PAGE
                continue
            resident_anon += npages * PAGE
            for size, label in split_run(start, npages * PAGE, jvm_ranges):
                add(label or base, size)

    cats = nmt["categories"]
    jvm_malloc = sum(c["malloc"] + c["arena"] for c in cats.values())
    nmt_mmap = {name: c["mmap_committed"] for name, c in cats.items() if c["mmap_committed"]}
    ghc = ghc_at(heap_events, meta["epoch"]) if heap_events else None
    thread_names = {}
    for names in native_stacks.values():
        for n in names:
            thread_names[n] = thread_names.get(n, 0) + 1
    return {
        "label": meta["label"],
        "epoch": meta["epoch"],
        "rss": total_rss,
        "status_rss": meta.get("status_rss"),
        "swap": total_swap,
        "lazyfree": lazyfree,
        "ghc_lazyfree": ghc_lazyfree,
        "anon_resident_from_pagemap": resident_anon,
        "anon_swapped_from_pagemap": swapped,
        "anon_zero_page_from_pagemap": zero_pages,
        "rows": rows,
        "jvm_malloc": jvm_malloc,
        "jvm_heap": heap,
        "nmt_mmap_committed": nmt_mmap,
        "nmt_categories": cats,
        "nmt_total_committed": nmt["total_committed"],
        "ghc": ghc,
        "native_stack_threads": thread_names,
        "files": {cat: dict(sorted(v.items(), key=lambda kv: -kv[1])[:12]) for cat, v in files.items()},
    }


def ghc_at(heap_events, epoch):
    events = [e for e in heap_events["events"] if e["epoch"] is not None and e["epoch"] <= epoch]
    last = {}
    for e in events:
        last[e["type"]] = e
    census, last_mark = [], None
    for e in events:
        if e["type"] == "mark_end":
            last_mark = e["ts"]
    if last_mark is not None:
        census = [e for e in events if e["type"] == "nonmoving_census" and e["ts"] >= last_mark]
    segments = sum(c["active_segments"] + c["filled_segments"] for c in census)
    live_block_bytes = sum(c["live_blocks"] * c["block_size"] for c in census)
    major = [e for e in events if e["type"] == "heap_live"]
    return {
        "heap_size": last.get("heap_size", {}).get("bytes"),
        "blocks_size": last.get("blocks_size", {}).get("bytes"),
        "heap_live": last.get("heap_live", {}).get("bytes"),
        "heap_live_age_s": epoch - major[-1]["epoch"] if major else None,
        "max_heap_live": max((e["bytes"] for e in major), default=None),
        "max_heap_size": max((e["bytes"] for e in events if e["type"] == "heap_size"), default=None),
        "gcs": sum(1 for e in events if e["type"] == "gc_end"),
        "major_gcs": len(major),
        "nonmoving_segments_bytes": segments * 32768 if census else None,
        "nonmoving_live_block_bytes": live_block_bytes if census else None,
        "mem_return": last.get("mem_return"),
        "alloc_area": next((e["alloc_area"] for e in events if e["type"] == "heap_info"), None),
    }


def main():
    snap = sys.argv[1]
    heap_events = json.load(open(sys.argv[2])) if len(sys.argv) > 2 and os.path.exists(sys.argv[2]) else None
    json.dump(breakdown(snap, heap_events), sys.stdout, indent=1)


if __name__ == "__main__":
    main()
