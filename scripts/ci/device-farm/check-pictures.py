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


folder = pathlib.Path(sys.argv[1])
for path in sorted(folder.iterdir()):
    data = path.read_bytes()
    if path.suffix == ".jpg":
        kind = "%s JPEG %dx%d" % jpeg_frame(data)
    elif path.suffix == ".png":
        width, height = struct.unpack(">II", data[16:24])
        kind = f"PNG {width}x{height}"
    else:
        kind = f"TIFF, compression {tiff_compression(data)}"
    print(f"{path.name}: {len(data)} bytes ({len(data) / 1048576:.1f} MiB), {kind}")
