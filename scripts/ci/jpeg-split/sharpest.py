import os
import subprocess
import sys

import numpy as np
from PIL import Image

VARIANTS = ["powers", "min1", "min6", "min7", "min8"]


def load(path):
    with open(path, "rb") as f:
        width, height = map(int, f.readline().split())
        pixels = np.frombuffer(f.read(), dtype=np.uint8).reshape(height, width, 4)
    return pixels[:, :, :3]


def score(tool, reference, candidate):
    process = subprocess.run([tool, reference, candidate], capture_output=True, text=True)
    if process.returncode:
        sys.exit(f"ssimulacra2 exit {process.returncode}: {(process.stderr or process.stdout).strip()[:300]}")
    return float(process.stdout.split()[-1])


def main():
    tool, dumps, times_path, out = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    times = {}
    with open(times_path) as f:
        for line in f:
            variant, key, ms = line.split()
            times[(variant, key)] = float(ms)
    print("| Picture, row | " + " | ".join(f"{v}: score, ms" for v in VARIANTS) + " |")
    print("|---|" + "---|" * len(VARIANTS))
    for name in sorted(n[:-len("-full.rgba")] for n in os.listdir(dumps) if n.endswith("-full.rgba")):
        full = load(os.path.join(dumps, f"{name}-full.rgba"))
        for width in [930, 816]:
            cells = []
            for variant in VARIANTS:
                frame = load(os.path.join(dumps, f"{name}-{variant}-{width}.rgba"))
                height, frame_width = frame.shape[:2]
                reference = os.path.join(out, f"{name}-{width}-reference.png")
                Image.fromarray(full).resize((frame_width, height), Image.LANCZOS).save(reference)
                candidate = os.path.join(out, f"{name}-{variant}-{width}.png")
                Image.fromarray(np.ascontiguousarray(frame)).save(candidate)
                cells.append(f"{score(tool, reference, candidate):.2f}, {times[(variant, f'{name}-{width}')]:.1f}")
            print(f"| {name}, {width} | " + " | ".join(cells) + " |")


main()
