import os
import random
import subprocess
import sys

import numpy as np
from PIL import Image, ImageDraw

SIZES = [(1600, 1200), (4032, 3024)]


def synthetic(width, height, seed):
    rnd = random.Random(seed)
    start = np.array([rnd.randrange(256), 90, 160], dtype=np.float64)
    end = np.array([230, rnd.randrange(256), 90], dtype=np.float64)
    x = np.arange(width, dtype=np.float64)[None, :]
    y = np.arange(height, dtype=np.float64)[:, None]
    t = np.clip((x * width + y * height) / (width * width + height * height), 0, 1)
    image = Image.fromarray(np.round(start + (end - start) * t[:, :, None]).astype(np.uint8), "RGB")
    draw = ImageDraw.Draw(image)
    for _ in range(400):
        colour = (rnd.randrange(256), rnd.randrange(256), rnd.randrange(256))
        left, top = rnd.randrange(width), rnd.randrange(height)
        draw.ellipse([left, top, left + rnd.randrange(width // 40, width // 4), top + rnd.randrange(height // 40, height // 4)], fill=colour)
    return image


def cropped(image, width, height):
    ratio = width / height
    if image.width / image.height > ratio:
        crop = round(image.height * ratio)
        left = (image.width - crop) // 2
        image = image.crop((left, 0, left + crop, image.height))
    else:
        crop = round(image.width / ratio)
        top = (image.height - crop) // 2
        image = image.crop((0, top, image.width, top + crop))
    return image.resize((width, height), Image.LANCZOS)


def pictures(corpus, out):
    os.makedirs(out, exist_ok=True)
    for width, height in SIZES:
        synthetic(width, height, 7).save(os.path.join(out, f"synthetic-{width}.jpg"), "JPEG", quality=90, subsampling=2)
    for name in sorted(os.listdir(corpus)):
        source = Image.open(os.path.join(corpus, name)).convert("RGB")
        for width, height in SIZES:
            cropped(source, width, height).save(os.path.join(out, f"{os.path.splitext(name)[0]}-{width}.jpg"), "JPEG", quality=90, subsampling=2)


def score(tool, pictures_dir, shots, out):
    os.makedirs(out, exist_ok=True)
    print("| Picture | Shown at | Today: halved box, then the GPU | D2: DCT eighths of the row's width, then the GPU |")
    print("|---|---|---|---|")
    for name in sorted(n for n in os.listdir(pictures_dir) if n.endswith(".jpg")):
        stem = os.path.splitext(name)[0]
        shot_paths = [os.path.join(shots, f"{stem}-{variant}.png") for variant in ["today", "d2"]]
        if not all(os.path.exists(p) for p in shot_paths):
            print(f"| {stem} | missing screenshots | | |")
            continue
        shot = Image.open(shot_paths[0]).convert("RGB")
        reference = os.path.join(out, f"{stem}-reference.png")
        Image.open(os.path.join(pictures_dir, name)).convert("RGB").resize(shot.size, Image.LANCZOS).save(reference)
        scores = []
        for path in shot_paths:
            candidate = os.path.join(out, os.path.basename(path))
            Image.open(path).convert("RGB").save(candidate)
            process = subprocess.run([tool, reference, candidate], capture_output=True, text=True)
            if process.returncode:
                sys.exit(f"ssimulacra2 exit {process.returncode}: {(process.stderr or process.stdout).strip()[:300]}")
            scores.append(float(process.stdout.split()[-1]))
        print(f"| {stem} | {shot.width} x {shot.height} | {scores[0]:.2f} | {scores[1]:.2f} |")


if sys.argv[1] == "pictures":
    pictures(*sys.argv[2:])
else:
    score(*sys.argv[2:])
