import struct
import sys

from rts_archive import members, symbols, text_section

MEMBERS = {"Evac.thr_o", "Evac_thr.thr_o"}
ARM64_RELOC_PAGE21 = 3
LDRB_W8 = (0xFFFFFC1F, 0x39400008)
BRANCHES = {"b.ne": (0xFF00001F, 0x54000001), "cbz w8": (0xFF00001F, 0x34000008)}


def patch_member(data, base):
    (offset, reloff, nreloc, _), (symoff, nsyms, stroff, _) = text_section(data, base)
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
