import hashlib
import pathlib
import struct
import sys


def jpeg_frame(data):
    pos = 2
    while pos + 4 <= len(data):
        if data[pos] != 0xFF:
            raise ValueError(f"no marker at {pos}")
        marker = data[pos + 1]
        if marker in (0xC0, 0xC1, 0xC2):
            height, width = struct.unpack(">HH", data[pos + 5:pos + 9])
            return {0xC0: "baseline", 0xC1: "extended", 0xC2: "progressive"}[marker], width, height
        pos += 2 + struct.unpack(">H", data[pos + 2:pos + 4])[0]
    raise ValueError("no frame header")


def tiff_compression(data):
    order = "<" if data[:2] == b"II" else ">"
    ifd = struct.unpack(order + "I", data[4:8])[0]
    count = struct.unpack(order + "H", data[ifd:ifd + 2])[0]
    for i in range(count):
        tag, kind, _, value = struct.unpack(order + "HHII", data[ifd + 2 + 12 * i:ifd + 14 + 12 * i])
        if tag == 259:
            return value & 0xFFFF if order == "<" or kind != 3 else value >> 16
    return 1


EXPECTED = {
    "baseline-48mp.jpg": "baseline JPEG 8000x6000",
    "progressive-24mp.jpg": "progressive JPEG 6000x4000",
    "noise-20mb.png": "PNG 2600x2600",
    "uncompressed-24mp.tiff": "TIFF, compression 1",
}

folder = pathlib.Path(sys.argv[1])
names = sorted(path.name for path in folder.iterdir())
if names != sorted(EXPECTED):
    sys.exit(f"pictures {names}, expected {sorted(EXPECTED)}")
for name in names:
    data = (folder / name).read_bytes()
    if name.endswith(".jpg"):
        kind = "%s JPEG %dx%d" % jpeg_frame(data)
    elif name.endswith(".png"):
        kind = "PNG %dx%d" % struct.unpack(">II", data[16:24])
    else:
        kind = f"TIFF, compression {tiff_compression(data)}"
    print(f"{name}: {len(data)} bytes ({len(data) / 1048576:.1f} MiB), {kind}, sha256 {hashlib.sha256(data).hexdigest()}")
    if kind != EXPECTED[name]:
        sys.exit(f"{name}: {kind}, expected {EXPECTED[name]}")
