import json
import struct
import sys

# Reads a GHC eventlog (rts/eventlog/EventLog.c of GHC 9.6.3: big-endian; a header of event types with their payload
# sizes, then events of a 16-bit type, a 64-bit timestamp in ns since the RTS started and the payload) and prints the
# heap events as JSON, each with its epoch time from the WALL_CLOCK_TIME event. A file cut off by a killed process is
# read up to its last whole event.
# Usage: python3 eventlog.py <file.eventlog> > heap-events.json

HEAP_INFO_GHC, GC_STATS_GHC, HEAP_SIZE, HEAP_LIVE, BLOCKS_SIZE, MEM_RETURN = 52, 53, 50, 51, 91, 90
WALL_CLOCK_TIME, GC_START, GC_END, CONC_MARK_BEGIN, CONC_MARK_END, NONMOVING_HEAP_CENSUS = 43, 9, 10, 200, 201, 207
# the census of -hT, which the RTS writes to the eventlog whenever it is enabled (rts/Trace.c, traceHeapProfSample*)
HEAP_PROF_SAMPLE_BEGIN, HEAP_PROF_SAMPLE_STRING = 162, 164
DESCRIPTIONS = {
    HEAP_SIZE: "Current heap size (number of allocated mblocks)",
    HEAP_LIVE: "Current heap live data",
    BLOCKS_SIZE: "Report the size of the heap in blocks",
    MEM_RETURN: "The RTS attempted to return heap memory to the OS",
    NONMOVING_HEAP_CENSUS: "Nonmoving heap census",
}


def parse(data):
    pos = 0

    def take(fmt):
        nonlocal pos
        values = struct.unpack_from(fmt, data, pos)
        pos += struct.calcsize(fmt)
        return values

    assert data[0:4] == b"hdrb" and data[4:8] == b"hetb", "not an eventlog"
    pos = 8
    sizes, descs = {}, {}
    while data[pos : pos + 4] == b"etb\0":
        pos += 4
        num, size, desc_len = take(">HHI")
        descs[num] = data[pos : pos + desc_len].decode()
        pos += desc_len
        (extra,) = take(">I")
        pos += extra
        assert data[pos : pos + 4] == b"ete\0"
        pos += 4
        sizes[num] = None if size == 0xFFFF else size
    assert data[pos : pos + 4] == b"hete" and data[pos + 4 : pos + 8] == b"hdre" and data[pos + 8 : pos + 12] == b"datb"
    pos += 12
    for num, desc in DESCRIPTIONS.items():
        assert descs.get(num) == desc, (num, descs.get(num))
    events = []
    while pos + 10 <= len(data):
        num, ts = struct.unpack_from(">HQ", data, pos)
        if num == 0xFFFF:
            break
        start = pos + 10
        size = sizes[num]
        if size is None:
            if start + 2 > len(data):
                break
            (size,) = struct.unpack_from(">H", data, start)
            start += 2
        if start + size > len(data):
            break
        p = data[start : start + size]
        pos = start + size
        if num in (HEAP_SIZE, HEAP_LIVE, BLOCKS_SIZE):
            _, value = struct.unpack(">IQ", p)
            events.append({"ts": ts, "type": {HEAP_SIZE: "heap_size", HEAP_LIVE: "heap_live", BLOCKS_SIZE: "blocks_size"}[num], "bytes": value})
        elif num == MEM_RETURN:
            _, current, needed, returned = struct.unpack(">IIII", p)
            events.append({"ts": ts, "type": "mem_return", "current_mblocks": current, "needed_mblocks": needed, "returned_mblocks": returned})
        elif num == GC_STATS_GHC:
            _, gen, copied, slop, frag, threads, max_copied, par_copied, balanced = struct.unpack(">IHQQQIQQQ", p)
            events.append({"ts": ts, "type": "gc_stats", "gen": gen, "copied": copied, "slop": slop, "fragmentation": frag})
        elif num == HEAP_INFO_GHC:
            _, gens, max_heap, alloc_area, mblock, block = struct.unpack(">IHQQQQ", p)
            events.append({"ts": ts, "type": "heap_info", "generations": gens, "max_heap": max_heap, "alloc_area": alloc_area, "mblock": mblock, "block": block})
        elif num == WALL_CLOCK_TIME:
            _, sec, nsec = struct.unpack(">IQI", p)
            events.append({"ts": ts, "type": "wall_clock", "epoch": sec + nsec / 1e9})
        elif num == NONMOVING_HEAP_CENSUS:
            log_size, active, filled, live = struct.unpack(">BIII", p)
            events.append({"ts": ts, "type": "nonmoving_census", "block_size": 1 << log_size, "active_segments": active, "filled_segments": filled, "live_blocks": live})
        elif num == HEAP_PROF_SAMPLE_BEGIN:
            (era,) = struct.unpack(">Q", p)
            events.append({"ts": ts, "type": "census_begin", "era": era})
        elif num == HEAP_PROF_SAMPLE_STRING:
            _, residency = struct.unpack_from(">BQ", p)
            events.append({"ts": ts, "type": "census", "label": p[9:].split(b"\0", 1)[0].decode(errors="replace"), "bytes": residency})
        elif num in (GC_START, GC_END, CONC_MARK_BEGIN, CONC_MARK_END):
            events.append({"ts": ts, "type": {GC_START: "gc_start", GC_END: "gc_end", CONC_MARK_BEGIN: "mark_begin", CONC_MARK_END: "mark_end"}[num]})
    events.sort(key=lambda e: e["ts"])
    clock = next((e for e in events if e["type"] == "wall_clock"), None)
    for e in events:
        e["epoch"] = clock["epoch"] + (e["ts"] - clock["ts"]) / 1e9 if clock else None
    return events, pos, len(data)


def main():
    with open(sys.argv[1], "rb") as f:
        data = f.read()
    events, read, total = parse(data)
    json.dump({"bytes_read": read, "bytes": total, "events": events}, sys.stdout)


if __name__ == "__main__":
    main()
