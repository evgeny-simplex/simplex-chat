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


def jpeg_details(data):
    pos, details = 2, []
    while pos + 4 <= len(data) and data[pos] == 0xFF and data[pos + 1] != 0xDA:
        marker, length = data[pos + 1], struct.unpack(">H", data[pos + 2:pos + 4])[0]
        segment = data[pos + 4:pos + 2 + length]
        if marker in (0xC0, 0xC1, 0xC2):
            details.append("sampling " + ",".join(f"{segment[7 + 3 * i] >> 4}x{segment[7 + 3 * i] & 15}" for i in range(segment[5])))
        elif marker == 0xE1 and segment.startswith(b"Exif\0\0"):
            details.append(f"orientation {tiff_tag(segment[6:], 0x0112)}")
        pos += 2 + length
    return ", ".join(details)


def tiff_tag(data, wanted):
    order = "<" if data[:2] == b"II" else ">"
    ifd = struct.unpack(order + "I", data[4:8])[0]
    count = struct.unpack(order + "H", data[ifd:ifd + 2])[0]
    for i in range(count):
        tag, kind, _, value = struct.unpack(order + "HHII", data[ifd + 2 + 12 * i:ifd + 14 + 12 * i])
        if tag == wanted:
            return value & 0xFFFF if order == "<" or kind != 3 else value >> 16
    return None


EXPECTED = {
    "baseline-48mp.jpg": "baseline JPEG 8000x6000",
    "progressive-24mp.jpg": "progressive JPEG 6000x4000",
    "noise-20mb.png": "PNG 2600x2600",
    "uncompressed-24mp.tiff": "TIFF, compression 1",
    "baseline-10mp.jpg": "baseline JPEG 3648x2736",
    "progressive-12mp.jpg": "progressive JPEG 4000x3000",
    "progressive-16mp.jpg": "progressive JPEG 4608x3456",
    "rotated-12mp.jpg": "baseline JPEG 4032x3024",
    "animation-1920.gif": "GIF 1920x1920",
}

folder = pathlib.Path(sys.argv[1])
names = sorted(path.name for path in folder.iterdir())
if names != sorted(EXPECTED):
    sys.exit(f"pictures {names}, expected {sorted(EXPECTED)}")
for name in names:
    data = (folder / name).read_bytes()
    details = ""
    if name.endswith(".jpg"):
        kind = "%s JPEG %dx%d" % jpeg_frame(data)
        details = f", {jpeg_details(data)}"
    elif name.endswith(".png"):
        kind = "PNG %dx%d" % struct.unpack(">II", data[16:24])
    elif name.endswith(".gif"):
        kind = "GIF %dx%d" % struct.unpack("<HH", data[6:10])
    else:
        kind = f"TIFF, compression {tiff_tag(data, 259) or 1}"
    print(f"{name}: {len(data)} bytes ({len(data) / 1048576:.1f} MiB), {kind}{details}, sha256 {hashlib.sha256(data).hexdigest()}")
    if kind != EXPECTED[name]:
        sys.exit(f"{name}: {kind}, expected {EXPECTED[name]}")
