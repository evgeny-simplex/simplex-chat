import os
import sys

DROPPED = {0xE1, 0xE2}
FRAMES = {0xC0: "baseline", 0xC1: "sequential", 0xC2: "progressive", 0xC9: "arithmetic", 0xCA: "progressive arithmetic"}


def segments(jpeg):
    at = 2
    while at + 4 <= len(jpeg) and jpeg[at] == 0xFF and jpeg[at + 1] != 0xDA:
        length = int.from_bytes(jpeg[at + 2:at + 4], "big")
        yield at, jpeg[at + 1], length
        at += 2 + length


def stripped(jpeg):
    kept, end = [jpeg[:2]], 2
    for at, marker, length in segments(jpeg):
        if marker not in DROPPED:
            kept.append(jpeg[at:at + 2 + length])
        end = at + 2 + length
    return b"".join(kept) + jpeg[end:]


def frame(jpeg):
    for at, marker, _ in segments(jpeg):
        if marker in FRAMES:
            height = int.from_bytes(jpeg[at + 5:at + 7], "big")
            width = int.from_bytes(jpeg[at + 7:at + 9], "big")
            sampling = ",".join(f"{jpeg[at + 11 + 3 * i] >> 4}x{jpeg[at + 11 + 3 * i] & 15}" for i in range(jpeg[at + 9]))
            return width, height, FRAMES[marker], sampling
    return 0, 0, "unknown", ""


def main():
    corpus, out = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    for name in sorted(os.listdir(corpus)):
        if not name.endswith(".jpg"):
            continue
        with open(os.path.join(corpus, name), "rb") as f:
            jpeg = stripped(f.read())
        with open(os.path.join(out, name), "wb") as f:
            f.write(jpeg)
        width, height, kind, sampling = frame(jpeg)
        print(f"{name}\t{width}\t{height}\t{kind}\t{sampling}")


main()
