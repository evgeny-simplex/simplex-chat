import bisect
import collections
import pathlib
import struct
import sys

NEWER = {
    "LSE atomic (ARMv8.1)": lambda w: (w & 0x3F200C00) == 0x38200000 and (w & 0x3FFFFC00) != 0x38BFC000,
    "CAS (ARMv8.1)": lambda w: (w & 0x3FA07C00) == 0x08A07C00 or (w & 0xBFA07C00) == 0x08207C00,
    "LDAPR (ARMv8.3)": lambda w: (w & 0x3FFFFC00) == 0x38BFC000,
}


def text_and_symbols(data):
    ncmds = struct.unpack_from("<I", data, 16)[0]
    offset, text, symtab = 32, None, None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, offset)
        if cmd == 0x19:
            for i in range(struct.unpack_from("<I", data, offset + 64)[0]):
                s = offset + 72 + 80 * i
                if data[s:s + 16].rstrip(b"\0") == b"__text" and data[s + 16:s + 32].rstrip(b"\0") == b"__TEXT":
                    text = struct.unpack_from("<QQ", data, s + 32) + (struct.unpack_from("<I", data, s + 48)[0],)
        elif cmd == 0x2:
            symtab = struct.unpack_from("<IIII", data, offset + 8)
        offset += size
    symbols = []
    if text and symtab:
        symoff, nsyms, stroff, _ = symtab
        for i in range(nsyms):
            strx, ntype, _, _, value = struct.unpack_from("<IBBHQ", data, symoff + 16 * i)
            if ntype & 0xE0 == 0 and ntype & 0x0E == 0x0E and text[0] <= value < text[0] + text[1]:
                symbols.append((value, data[stroff + strx:data.index(b"\0", stroff + strx)].decode(errors="replace")))
    return text, sorted(symbols)


def check(path):
    data = path.read_bytes()
    if data[:4] != b"\xcf\xfa\xed\xfe":
        return 0
    text, symbols = text_and_symbols(data)
    if not text:
        return 0
    addresses = [a for a, _ in symbols]
    found = collections.Counter()
    for i, (word,) in enumerate(struct.iter_unpack("<I", data[text[2]:text[2] + text[1] - text[1] % 4])):
        for kind, matches in NEWER.items():
            if matches(word):
                j = bisect.bisect_right(addresses, text[0] + 4 * i) - 1
                found[(kind, symbols[j][1] if j >= 0 else "?")] += 1
    outside_haskell = {k: n for k, n in found.items() if not k[1].endswith("_info")}
    print(f"{path.name}: {text[1] // 4} instructions, {sum(found.values())} newer than ARMv8.0, {sum(outside_haskell.values())} outside Haskell info tables")
    for (kind, symbol), n in sorted(outside_haskell.items(), key=lambda kv: -kv[1])[:30]:
        print(f"  {n} {kind} in {symbol}")
    return sum(outside_haskell.values())


app = pathlib.Path(sys.argv[1])
total = sum(check(path) for path in sorted(app.rglob("*")) if path.is_file() and path.stat().st_size > 4096)
if total:
    print(f"::warning::{total} instructions newer than ARMv8.0 outside Haskell info tables; the A10 of the iPhone 7 stops at them")
