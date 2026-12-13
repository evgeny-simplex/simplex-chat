import struct
from pathlib import Path

VARIABLE = 0xFFFF
GC_START, GC_END, WALL_CLOCK, HEAP_SIZE, HEAP_LIVE, GC_STATS, MEM_RETURN, BLOCKS_SIZE = 9, 10, 43, 50, 51, 53, 90, 91


class Reader:
    def __init__(self, data):
        self.data, self.pos = data, 0

    def take(self, fmt):
        size = struct.calcsize(fmt)
        if self.pos + size > len(self.data):
            raise EOFError
        values = struct.unpack_from(fmt, self.data, self.pos)
        self.pos += size
        return values if len(values) > 1 else values[0]

    def skip(self, n):
        if self.pos + n > len(self.data):
            raise EOFError
        self.pos += n


def parse(path):
    r = Reader(Path(path).read_bytes())
    assert r.take(">I") == 0x68647262 and r.take(">I") == 0x68657462
    sizes = {}
    while True:
        marker = r.take(">I")
        if marker == 0x68657465:
            break
        assert marker == 0x65746200
        num, size, desc_len = r.take(">HHI")
        r.skip(desc_len)
        r.skip(r.take(">I"))
        assert r.take(">I") == 0x65746500
        sizes[num] = size
    assert r.take(">I") == 0x68647265 and r.take(">I") == 0x64617462
    events = []
    try:
        while True:
            kind = r.take(">H")
            if kind == 0xFFFF:
                break
            ts = r.take(">Q")
            size = sizes[kind]
            if size == VARIABLE:
                size = r.take(">H")
            start = r.pos
            r.skip(size)
            events.append((ts, kind, r.data[start:start + size]))
    except EOFError:
        pass
    events.sort(key=lambda e: e[0])
    return events


def gcs(events):
    out = []
    for ts, kind, payload in events:
        if kind == GC_START:
            out.append({"ts": ts})
        elif not out:
            continue
        elif kind == GC_STATS:
            _, gen, copied, slop, frag = struct.unpack_from(">IHQQQ", payload)
            out[-1].update(gen=gen, copied=copied, slop=slop, frag=frag)
        elif kind == HEAP_SIZE:
            out[-1]["heap"] = struct.unpack(">IQ", payload)[1]
        elif kind == BLOCKS_SIZE:
            out[-1]["blocks"] = struct.unpack(">IQ", payload)[1]
        elif kind == HEAP_LIVE:
            out[-1]["live"] = struct.unpack(">IQ", payload)[1]
        elif kind == MEM_RETURN:
            _, got, need, returned = struct.unpack(">IIII", payload)
            out[-1].update(got=got, need=need, returned=returned)
        elif kind == GC_END:
            out[-1]["end"] = ts
    return out
