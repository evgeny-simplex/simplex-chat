import os
import sys

from PIL import Image

FRAMES = 24
ANIMATIONS = [("webp", 1080, 1080), ("webp", 1920, 1080), ("webp", 720, 1280), ("gif", 480, 270), ("gif", 1080, 1080)]


def main():
    corpus, out = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    source = Image.open(os.path.join(corpus, sorted(os.listdir(corpus))[0])).convert("RGB")
    for kind, width, height in ANIMATIONS:
        scale = max(width / source.width, height / source.height) * 1.25
        big = source.resize((round(source.width * scale), round(source.height * scale)), Image.LANCZOS)
        frames = []
        for i in range(FRAMES):
            left = (big.width - width) * i // (FRAMES - 1)
            top = (big.height - height) * i // (FRAMES - 1)
            frames.append(big.crop((left, top, left + width, top + height)))
        path = os.path.join(out, f"{kind}-{width}x{height}.{kind}")
        if kind == "webp":
            frames[0].save(path, "WEBP", save_all=True, append_images=frames[1:], duration=40, loop=0, quality=75)
        else:
            frames = [f.quantize(256) for f in frames]
            frames[0].save(path, "GIF", save_all=True, append_images=frames[1:], duration=40, loop=0)
        print(path, os.path.getsize(path))


main()
