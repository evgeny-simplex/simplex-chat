import io
import os
import random
import sys

from PIL import Image

MAX_BYTES = 9350
COUNT = 50


def largest_within(square):
    side = min(square.width, 640)
    square = square.resize((side, side), Image.LANCZOS)
    while side > 16:
        data = io.BytesIO()
        square.resize((side, side), Image.LANCZOS).save(data, "JPEG", quality=20)
        if data.tell() <= MAX_BYTES:
            return data.getvalue(), side
        side -= 8
    raise SystemExit("no avatar fits")


def main():
    corpus, out = sys.argv[1:]
    os.makedirs(out, exist_ok=True)
    sources = [Image.open(os.path.join(corpus, name)).convert("RGB") for name in sorted(os.listdir(corpus))]
    rnd = random.Random(50)
    for i in range(COUNT):
        source = sources[i % len(sources)]
        side = rnd.randrange(min(source.size) // 4, min(source.size))
        left, top = rnd.randrange(source.width - side + 1), rnd.randrange(source.height - side + 1)
        data, shown = largest_within(source.crop((left, top, left + side, top + side)))
        with open(os.path.join(out, f"avatar-{i:02}.jpg"), "wb") as f:
            f.write(data)
        print(f"avatar-{i:02}.jpg {shown} x {shown} {len(data)} bytes")


main()
