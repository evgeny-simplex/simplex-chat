import os
import subprocess
import sys

import numpy as np
from PIL import Image

WIDTHS = [930, 816]


def load(path):
    with open(path, "rb") as f:
        width, height = map(int, f.readline().split())
        pixels = np.frombuffer(f.read(), dtype=np.uint8).reshape(height, width, 4)
    return pixels[:, :, :3].astype(np.float64)


def bilinear(pixels, width, height):
    rows, columns = pixels.shape[:2]
    xs = (np.arange(width) + 0.5) * columns / width - 0.5
    ys = (np.arange(height) + 0.5) * rows / height - 0.5
    x0, y0 = np.floor(xs).astype(int), np.floor(ys).astype(int)
    fx, fy = (xs - x0)[None, :, None], (ys - y0)[:, None, None]
    x1, y1 = np.clip(x0 + 1, 0, columns - 1), np.clip(y0 + 1, 0, rows - 1)
    x0, y0 = np.clip(x0, 0, columns - 1), np.clip(y0, 0, rows - 1)
    top = pixels[np.ix_(y0, x0)] * (1 - fx) + pixels[np.ix_(y0, x1)] * fx
    bottom = pixels[np.ix_(y1, x0)] * (1 - fx) + pixels[np.ix_(y1, x1)] * fx
    return top * (1 - fy) + bottom * fy


def lanczos(pixels, width, height):
    image = Image.fromarray(np.round(pixels).astype(np.uint8), "RGB")
    return np.asarray(image.resize((width, height), Image.LANCZOS), dtype=np.float64)


def png(pixels, path):
    Image.fromarray(np.clip(np.round(pixels), 0, 255).astype(np.uint8), "RGB").save(path)
    return path


def score(tool, reference, candidate):
    process = subprocess.run([tool, reference, candidate], capture_output=True, text=True)
    if process.returncode:
        sys.exit(f"ssimulacra2 exit {process.returncode}: {(process.stderr or process.stdout).strip()[:300]}")
    return float(process.stdout.split()[-1])


def shown(pixels, width, height):
    return pixels if pixels.shape[:2] == (height, width) else bilinear(pixels, width, height)


def main():
    tool, dumps, out = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    print("| Picture | Shown at | Android today: halved, then the GPU | iOS today: resized in the module | D2: DCT eighths, then the GPU | D2's frame | Remedy: resized in the module within 1.25 times the row | Remedy's frame |")
    print("|---|---|---|---|---|---|---|---|")
    for stem in ["synthetic", "harbour", "chamois", "gorge"]:
        for size in ["1600", "4032"]:
            name = f"{stem}-{size}"
            full = load(os.path.join(dumps, f"{name}-full.rgba"))
            png(full, os.path.join(out, f"{name}-full.png"))
            for width in WIDTHS:
                height = round(full.shape[0] * width / full.shape[1])
                reference = png(lanczos(full, width, height), os.path.join(out, f"{name}-{width}-reference.png"))
                android = png(shown(load(os.path.join(dumps, f"{name}-android.rgba")), width, height), os.path.join(out, f"{name}-{width}-android.png"))
                ios_path = os.path.join(dumps, f"{name}-ios-{width}.rgba")
                ios = png(shown(load(ios_path), width, height), os.path.join(out, f"{name}-{width}-ios.png"))
                d2_pixels = load(os.path.join(dumps, f"{name}-d2-{width}.rgba"))
                d2 = png(shown(d2_pixels, width, height), os.path.join(out, f"{name}-{width}-d2.png"))
                remedy_pixels = load(os.path.join(dumps, f"{name}-remedy-{width}.rgba"))
                png(remedy_pixels, os.path.join(out, f"{name}-{width}-remedy-frame.png"))
                remedy = png(shown(remedy_pixels, width, height), os.path.join(out, f"{name}-{width}-remedy.png"))
                scores = [score(tool, reference, candidate) for candidate in [android, ios, d2]]
                remedy_score = score(tool, reference, remedy)
                print(f"| {name} | {width} x {height} | " + " | ".join(f"{s:.2f}" for s in scores) + f" | {d2_pixels.shape[1]} x {d2_pixels.shape[0]} | {remedy_score:.2f} | {remedy_pixels.shape[1]} x {remedy_pixels.shape[0]} |")


main()
