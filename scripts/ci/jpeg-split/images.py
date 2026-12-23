import os
import random
import sys

import numpy as np
from PIL import Image, ImageDraw

SIZES = [(1600, 1200), (4032, 3024)]
QUALITY = 90


def synthetic(width, height, seed):
    rnd = random.Random(seed)
    start = np.array([rnd.randrange(256), 90, 160], dtype=np.float64)
    end = np.array([230, rnd.randrange(256), 90], dtype=np.float64)
    x = np.arange(width, dtype=np.float64)[None, :]
    y = np.arange(height, dtype=np.float64)[:, None]
    t = np.clip((x * width + y * height) / (width * width + height * height), 0, 1)
    pixels = start + (end - start) * t[:, :, None]
    image = Image.fromarray(np.round(pixels).astype(np.uint8), "RGB")
    draw = ImageDraw.Draw(image)
    for _ in range(400):
        colour = (rnd.randrange(256), rnd.randrange(256), rnd.randrange(256))
        left, top = rnd.randrange(width), rnd.randrange(height)
        right = left + rnd.randrange(width // 40, width // 4)
        bottom = top + rnd.randrange(height // 40, height // 4)
        draw.ellipse([left, top, right, bottom], fill=colour)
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


def save(image, path, icc=None):
    options = {"quality": QUALITY, "subsampling": 2}
    if icc:
        options["icc_profile"] = icc
    image.save(path, "JPEG", **options)
    print(f"{os.path.basename(path)}: {image.width} x {image.height}, {os.path.getsize(path)} bytes")


def main():
    corpus, out, adobe = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    for width, height in SIZES:
        save(synthetic(width, height, 7), os.path.join(out, f"synthetic-{width}.jpg"))
    for name in sorted(os.listdir(corpus)):
        source = Image.open(os.path.join(corpus, name)).convert("RGB")
        stem = os.path.splitext(name)[0]
        for width, height in SIZES:
            save(cropped(source, width, height), os.path.join(out, f"{stem}-{width}.jpg"))
    if os.path.exists(os.path.join(out, "harbour-1600.jpg")):
        harbour = Image.open(os.path.join(out, "harbour-1600.jpg"))
        with open(adobe, "rb") as f:
            save(harbour, os.path.join(out, "harbour-adobe-1600.jpg"), f.read())
    Image.new("RGB", (1, 1), (255, 0, 0)).save(os.path.join(out, "tiny.png"))


main()
