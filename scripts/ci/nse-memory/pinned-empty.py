import struct
import sys

from rts_archive import members, text_section

MEMBER = "Storage.thr_o"
BLOCKS_PER_MBLOCK = 252
MOV_X1_0 = 0xD2800001
MOVZ_W2 = 0x52800002
BL = (0xFC000000, 0x94000000)


def patch_member(data, base, blocks):
    (offset, _, _, size), _ = text_section(data, base)
    start = base + offset
    found = [at for at in range(start, start + size - 8, 4)
             if struct.unpack_from("<III", data, at)[:2] == (MOV_X1_0, MOVZ_W2 | BLOCKS_PER_MBLOCK << 5)
             and struct.unpack_from("<I", data, at + 8)[0] & BL[0] == BL[1]]
    if len(found) != 1:
        sys.exit(f"{MEMBER}: expected one allocNursery call with {BLOCKS_PER_MBLOCK} blocks, found {len(found)}")
    struct.pack_into("<I", data, found[0] + 4, MOVZ_W2 | blocks << 5)
    return found[0] + 4 - start


def main():
    path, blocks = sys.argv[1], int(sys.argv[2])
    data = bytearray(open(path, "rb").read())
    patched = [patch_member(data, body, blocks) for name, body in members(data) if name == MEMBER]
    if len(patched) != 1:
        sys.exit(f"{path}: expected one {MEMBER}, found {len(patched)}")
    open(path, "wb").write(data)
    print(f"{path}: {MEMBER} refills the empty pinned block list with {blocks} blocks (instruction at {patched[0]:#x})")


main()
