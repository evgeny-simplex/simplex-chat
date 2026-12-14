#!/usr/bin/env python3

import re
import struct
import sys
from collections import defaultdict

MH_MAGIC_64 = 0xFEEDFACF
MH_SUBSECTIONS_VIA_SYMBOLS = 0x2000
LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x2
N_STAB = 0xE0
N_TYPE = 0x0E
N_SECT = 0x0E
N_ALT_ENTRY = 0x0200

Z_CODES = {"zm": "-", "zi": ".", "zu": "_", "zz": "z", "zp": "+", "zh": "^", "zd": "$", "ZZ": "Z"}
HASKELL_SYMBOL = re.compile(r"^_([A-Za-z0-9]+)_[A-Za-z0-9]+.*_(info|closure)$")
UNIT_NAME = re.compile(r"^(.*?)-[0-9]+(\.[0-9]+)*(-[A-Za-z0-9]+)?$")


def members(data):
    if data[:8] != b"!<arch>\n":
        raise ValueError("not an ar archive")
    pos = 8
    while pos + 60 <= len(data):
        header = data[pos:pos + 60]
        name = header[:16].decode().strip()
        size = int(header[48:58].decode().strip())
        body = data[pos + 60:pos + 60 + size]
        if name.startswith("#1/"):
            name_len = int(name[3:])
            name = body[:name_len].rstrip(b"\0").decode()
            body = body[name_len:]
        if not name.startswith("__.SYMDEF"):
            yield name, body
        pos += 60 + size + (size % 2)


def z_decode(s):
    out = []
    i = 0
    while i < len(s):
        pair = s[i:i + 2]
        if pair in Z_CODES:
            out.append(Z_CODES[pair])
            i += 2
        else:
            out.append(s[i])
            i += 1
    return "".join(out)


def package_of(symbol):
    m = HASKELL_SYMBOL.match(symbol)
    if not m:
        return None
    unit = z_decode(m.group(1))
    name = UNIT_NAME.match(unit)
    return name.group(1) if name else unit


def inspect(obj):
    magic, _, _, _, ncmds, _, flags, _ = struct.unpack_from("<IiiIIIII", obj, 0)
    if magic != MH_MAGIC_64:
        return None
    text = 0
    symtab = None
    pos = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", obj, pos)
        if cmd == LC_SEGMENT_64:
            nsects = struct.unpack_from("<I", obj, pos + 64)[0]
            for s in range(nsects):
                sect = pos + 72 + 80 * s
                sectname = obj[sect:sect + 16].rstrip(b"\0").decode()
                segname = obj[sect + 16:sect + 32].rstrip(b"\0").decode()
                size = struct.unpack_from("<Q", obj, sect + 40)[0]
                if segname == "__TEXT" and sectname == "__text":
                    text += size
        elif cmd == LC_SYMTAB:
            symtab = struct.unpack_from("<IIII", obj, pos + 8)
        pos += cmdsize
    packages = defaultdict(int)
    alt_entries = 0
    ltmps = 0
    if symtab:
        symoff, nsyms, stroff, _ = symtab
        for i in range(nsyms):
            n_strx, n_type, _, n_desc, _ = struct.unpack_from("<IBBHQ", obj, symoff + 16 * i)
            if n_type & N_STAB or n_type & N_TYPE != N_SECT:
                continue
            end = obj.index(b"\0", stroff + n_strx)
            name = obj[stroff + n_strx:end].decode(errors="replace")
            if n_desc & N_ALT_ENTRY:
                alt_entries += 1
            if name.startswith("ltmp"):
                ltmps += 1
            package = package_of(name)
            if package:
                packages[package] += 1
    package = max(packages, key=packages.get) if packages else None
    return package, bool(flags & MH_SUBSECTIONS_VIA_SYMBOLS), text, alt_entries, ltmps


def main():
    data = open(sys.argv[1], "rb").read()
    rows = defaultdict(lambda: [0, 0, 0, 0, 0, 0])
    for _, body in members(data):
        result = inspect(body)
        if result is None:
            continue
        package, flagged, text, alt_entries, ltmps = result
        row = rows[package or "(objects without Haskell symbols)"]
        row[0] += 1
        row[1] += flagged
        row[2] += text
        row[3] += text if flagged else 0
        row[4] += alt_entries
        row[5] += ltmps
    print("objects\tflagged\ttext_bytes\tflagged_text_bytes\talt_entry_symbols\tltmp_symbols\tpackage")
    totals = [0] * 6
    for package, row in sorted(rows.items(), key=lambda kv: -kv[1][2]):
        print("\t".join(map(str, row)) + "\t" + package)
        totals = [a + b for a, b in zip(totals, row)]
    print("\t".join(map(str, totals)) + "\ttotal")


if __name__ == "__main__":
    main()
