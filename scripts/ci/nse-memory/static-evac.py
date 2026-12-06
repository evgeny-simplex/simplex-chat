import struct
import sys

MEMBERS = {"Evac.thr_o", "Evac_thr.thr_o"}
LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x2
ARM64_RELOC_PAGE21 = 3
LDRB_W8 = (0xFFFFFC1F, 0x39400008)
BRANCHES = {"b.ne": (0xFF00001F, 0x54000001), "cbz w8": (0xFF00001F, 0x34000008)}


def members(data):
    p = 8
    while p + 60 <= len(data):
        name = data[p:p + 16].decode("ascii", "replace").strip()
        size = int(data[p + 48:p + 58].decode().strip())
        body = p + 60
        if name.startswith("#1/"):
            n = int(name[3:])
            name = data[body:body + n].rstrip(b"\0").decode("ascii", "replace")
            body += n
        yield name, body
        p = p + 60 + size + (size & 1)


def symbols(data, base, symoff, nsyms, stroff):
    names = []
    for i in range(nsyms):
        strx = struct.unpack_from("<I", data, base + symoff + 16 * i)[0]
        end = data.index(b"\0", base + stroff + strx)
        names.append(data[base + stroff + strx:end].decode())
    return names


def text_section(data, base):
    _, _, _, _, ncmds, _, _, _ = struct.unpack_from("<IiiIIIII", data, base)
    p = base + 32
    text = symtab = None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, p)
        if cmd == LC_SEGMENT_64:
            nsects = struct.unpack_from("<I", data, p + 64)[0]
            for s in range(nsects):
                q = p + 72 + 80 * s
                sect = data[q:q + 16].rstrip(b"\0").decode()
                seg = data[q + 16:q + 32].rstrip(b"\0").decode()
                if (seg, sect) == ("__TEXT", "__text"):
                    offset, _, reloff, nreloc = struct.unpack_from("<IIII", data, q + 48)
                    text = (offset, reloff, nreloc)
        elif cmd == LC_SYMTAB:
            symtab = struct.unpack_from("<IIII", data, p + 8)
        p += size
    return text, symtab


def patch_member(data, base):
    (offset, reloff, nreloc), (symoff, nsyms, stroff, _) = text_section(data, base)
    names = symbols(data, base, symoff, nsyms, stroff)
    page21 = {}
    for i in range(nreloc):
        addr, info = struct.unpack_from("<iI", data, base + reloff + 8 * i)
        if info >> 28 == ARM64_RELOC_PAGE21 and (info >> 27) & 1:
            page21[addr] = names[info & 0xFFFFFF]
    patched = []
    for addr, name in page21.items():
        unload = next((addr + d for d in (12, 16) if page21.get(addr + d) == "_unload_mark_needed"), None)
        if name != "_major_gc" or unload is None:
            continue
        ldrb = struct.unpack_from("<I", data, base + offset + addr + 4)[0]
        branch = struct.unpack_from("<I", data, base + offset + unload - 4)[0]
        if ldrb & LDRB_W8[0] != LDRB_W8[1] or not any(branch & m == v for m, v in BRANCHES.values()):
            sys.exit(f"unexpected instructions at {addr:#x}: {ldrb:#x}, {branch:#x}")
        imm19 = (branch >> 5) & 0x7FFFF
        delta = imm19 - (1 << 19) if imm19 & (1 << 18) else imm19
        struct.pack_into("<I", data, base + offset + unload - 4, 0x14000000 | (delta & 0x3FFFFFF))
        patched.append(unload - 4)
    return patched


def main():
    path = sys.argv[1]
    data = bytearray(open(path, "rb").read())
    found = {}
    for name, body in members(data):
        if name in MEMBERS:
            found[name] = patch_member(data, body)
    if set(found) != MEMBERS or any(len(v) != 1 for v in found.values()):
        sys.exit(f"{path}: expected one static path branch in each of {sorted(MEMBERS)}, found {found}")
    open(path, "wb").write(data)
    print(f"{path}: " + ", ".join(f"{n} branch at {v[0]:#x} made unconditional" for n, v in sorted(found.items())))


main()
