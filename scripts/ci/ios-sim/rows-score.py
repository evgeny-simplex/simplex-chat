import os
import subprocess
import sys

from PIL import Image

VARIANTS = ["today", "remedy", "d2"]


def score(tool, reference, candidate):
    process = subprocess.run([tool, reference, candidate], capture_output=True, text=True)
    if process.returncode:
        sys.exit(f"ssimulacra2 exit {process.returncode}: {(process.stderr or process.stdout).strip()[:300]}")
    return float(process.stdout.split()[-1])


def main():
    tool, rows = sys.argv[1:]
    shots = os.path.join(rows, "ios", "shots")
    scored = os.path.join(rows, "scored")
    os.makedirs(scored, exist_ok=True)
    keys = sorted({name.rsplit("-", 1)[0] for name in os.listdir(shots) if name.endswith(".png")})
    print("| Picture | Row, px | Screenshot | Today | Remedy | D2 | D2 against today |")
    print("|---|---|---|---|---|---|---|")
    for key in keys:
        stem, pixels = key.rsplit("-", 1)
        full = Image.open(os.path.join(rows, "rows", f"{stem}-full.png")).convert("RGB")
        values = []
        size = None
        for variant in VARIANTS:
            shot = Image.open(os.path.join(shots, f"{key}-{variant}.png")).convert("RGB")
            size = shot.size
            reference = os.path.join(scored, f"{key}-{variant}-reference.png")
            full.resize(shot.size, Image.LANCZOS).save(reference)
            candidate = os.path.join(scored, f"{key}-{variant}.png")
            shot.save(candidate)
            values.append(score(tool, reference, candidate))
        print(f"| {stem} | {pixels} | {size[0]} x {size[1]} | " + " | ".join(f"{v:.2f}" for v in values) + f" | {values[2] - values[0]:+.2f} |")


main()
