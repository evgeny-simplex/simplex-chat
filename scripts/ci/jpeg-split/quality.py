import os
import subprocess
import sys

import numpy as np
from PIL import Image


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
    out = subprocess.run([tool, reference, candidate], capture_output=True, text=True, check=True).stdout
    return float(out.split()[-1])


def main():
    tool, dumps, out = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    print("| Picture | Shown at | Today: decoded, then scaled by the GPU | DCT eighths, resized in the module | DCT eighths, scaled by the GPU | Master: inSampleSize, scaled by the GPU |")
    print("|---|---|---|---|---|---|")
    for stem in ["synthetic", "harbour", "chamois", "gorge"]:
        for size in ["1600", "4032"]:
            name = f"{stem}-{size}"
            paths = {kind: os.path.join(dumps, f"{kind}-{name}.rgba") for kind in ["full", "today", "resized", "eighths", "master"]}
            if not all(os.path.exists(p) for p in paths.values()):
                print(f"| {name} | missing dumps | | | | |")
                continue
            resized = load(paths["resized"])
            height, width = resized.shape[:2]
            reference = png(lanczos(load(paths["full"]), width, height), os.path.join(out, f"{name}-reference.png"))
            today = png(bilinear(load(paths["today"]), width, height), os.path.join(out, f"{name}-today.png"))
            module = png(resized, os.path.join(out, f"{name}-resized.png"))
            eighths = png(bilinear(load(paths["eighths"]), width, height), os.path.join(out, f"{name}-eighths.png"))
            master = png(bilinear(load(paths["master"]), width, height), os.path.join(out, f"{name}-master.png"))
            scores = [score(tool, reference, candidate) for candidate in [today, module, eighths, master]]
            print(f"| {name} | {width} x {height} | " + " | ".join(f"{s:.2f}" for s in scores) + " |")


main()
