import struct
import sys

LC_VERSION_MIN_MACOSX = 0x24
LC_VERSION_MIN_IPHONEOS = 0x25
LC_SOURCE_VERSION = 0x2A
LC_BUILD_VERSION = 0x32
PLATFORM_MACOS = 1
PLATFORM_IOSSIMULATOR = 7
MH_MAGIC_64 = 0xFEEDFACF


def patch_object(data, offset, counts, target):
    magic, _, _, _, ncmds, _, _, _ = struct.unpack_from("<IiiIIIII", data, offset)
    if magic != MH_MAGIC_64:
        counts["not mach-o"] += 1
        return
    p = offset + 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, p)
        if cmd in (LC_VERSION_MIN_MACOSX, LC_VERSION_MIN_IPHONEOS) and cmdsize == 16:
            struct.pack_into("<I", data, p, LC_SOURCE_VERSION if target == "sim" else LC_VERSION_MIN_MACOSX)
            counts["version min"] += 1
        elif cmd == LC_BUILD_VERSION:
            struct.pack_into("<I", data, p + 8, PLATFORM_IOSSIMULATOR if target == "sim" else PLATFORM_MACOS)
            counts["build version"] += 1
        p += cmdsize


def patch_archive(path, target):
    data = bytearray(open(path, "rb").read())
    if data[:8] != b"!<arch>\n":
        sys.exit(f"{path}: not an archive")
    counts = {"not mach-o": 0, "version min": 0, "build version": 0}
    p = 8
    while p + 60 <= len(data):
        name = data[p:p + 16].decode("ascii", "replace").strip()
        size = int(data[p + 48:p + 58].decode().strip())
        body = p + 60
        if name.startswith("#1/"):
            body += int(name[3:])
        if p + 60 + size - body >= 32:
            patch_object(data, body, counts, target)
        p = p + 60 + size + (size & 1)
    open(path, "wb").write(data)
    print(f"{path} ({target}): {counts}")


target = sys.argv[1]
if target not in ("sim", "mac"):
    sys.exit("usage: sim-platform.py sim|mac <archive> ...")
for path in sys.argv[2:]:
    patch_archive(path, target)
