#!/bin/bash

set -euo pipefail

mkdir -p "$1"
out=$(cd "$1" && pwd)
rounds=${PROFILE_ROUNDS:-30}
report=$out/profile.md

harness_with() {
  docker exec builder env SANDBOX_PATCHES="$1" cbits/media-sandbox/tools/prepare.sh < /dev/null
  docker exec builder cabal build lib:simplex-chat --enable-tests < /dev/null
  docker exec builder cabal exec --enable-tests -- ghc -no-hs-main -threaded -O2 -optc-O2 -fforce-recomp scripts/ci/picture-profile.c -package simplex-chat -o "${2#"$PWD"/}" < /dev/null
  ldd "$2"
}
harness_with "mozjpeg/* stb/* hs-jpeg-turbo/0001-* hs-jpeg-turbo/0002-* hs-jpeg-turbo/9001-*" "$out/picture-profile-without"
harness_with "*" "$out/picture-profile-with"
cp tests/fixtures/preview-issue1.png tests/fixtures/logo-large-rgba.png "$out/"
sudo apt-get update > "$out/apt.log" 2>&1
sudo apt-get install -y imagemagick "linux-tools-$(uname -r)" linux-tools-common >> "$out/apt.log" 2>&1 || sudo apt-get install -y imagemagick linux-tools-generic linux-tools-common >> "$out/apt.log" 2>&1

python3 -I - "$out" << 'EOF'
import sys
out = sys.argv[1]

def write(path, w, h, row):
    with open(path, "wb") as f:
        f.write(b"P6\n%d %d\n255\n" % (w, h))
        f.writelines(row(y) for y in range(h))

w, h = 1179, 2556
white, grey = b"\xff\xff\xff", b"\x44\x44\x44"
def phone(y):
    pixels = bytearray(white * w)
    if y >= 40 and (y - 40) % 48 < 18:
        for x in range(30, w - 200, 37):
            pixels[x * 3:(x + 24) * 3] = grey * 24
    return bytes(pixels)
write(f"{out}/phone.ppm", w, h, phone)

w, h = 5120, 2880
def hash_(x, y):
    z = ((x * 73856093) ^ (y * 19349663))
    return ((z ^ (z >> 13)) * 1274126177) >> 20
def screen(y):
    if y % 360 < 72:
        return bytes((236, 239, 244)) * w
    pixels = bytearray()
    for x in range(w):
        if y % 24 < 14 and x % 640 < 520 and hash_(x // 3, y // 3) & 3 == 0:
            pixels += b"\x1e\x20\x24"
        elif (x // 640) % 3 == 1:
            pixels += b"\xf7\xf8\xfa"
        else:
            pixels += b"\xff\xff\xff"
    return bytes(pixels)
write(f"{out}/screen.ppm", w, h, screen)
EOF
filters="-define png:compression-filter=5 -define png:compression-level=6"
convert "$out/phone.ppm" $filters "PNG32:$out/phone-truecolor.png"
convert "$out/phone.ppm" "PNG8:$out/phone-palette.png"
convert "$out/screen.ppm" $filters "PNG24:$out/screen-truecolor.png"
convert "$out/screen.ppm" "PNG8:$out/screen-palette.png"

describe() {
  python3 -I - "$1" << 'EOF'
import struct, sys, zlib
data = open(sys.argv[1], "rb").read()
pos, idat, width, height = 8, b"", 0, 0
while pos < len(data):
    n, kind = struct.unpack(">I4s", data[pos:pos + 8])
    body = data[pos + 8:pos + 8 + n]
    if kind == b"IHDR":
        width, height, depth, colour = struct.unpack(">IIBB", body[:10])
        print(f"{width} x {height}, depth {depth}, colour type {colour}, {len(data)} bytes")
    elif kind == b"IDAT":
        idat += body
    pos += 12 + n
raw = zlib.decompress(idat)
stride = len(raw) // height
counts = {}
for y in range(height):
    counts[raw[y * stride]] = counts.get(raw[y * stride], 0) + 1
print(f"{len(raw)} bytes inflated")
print("rows by filter type (0 none, 1 sub, 2 up, 3 average, 4 paeth):", dict(sorted(counts.items())))
EOF
}

sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0
perf=$(ls /usr/lib/linux-tools/*/perf | head -n 1)
"$perf" --version

: > "$report"
for name in phone-truecolor phone-palette screen-truecolor screen-palette preview-issue1; do
  picture=$out/$name.png
  {
    echo "### $name.png at full size within 4320 x 4320, $rounds rounds after 20"
    echo
    describe "$picture" | sed 's/^/    /'
    echo
  } >> "$report"
  for variant in without with; do
    harness=$out/picture-profile-$variant
    "$harness" "$picture" "$rounds" full > "$out/phases-$name-$variant.txt"
    sudo "$perf" record -F 10000 -o "$out/perf-$name-$variant.data" -- "$harness" "$picture" 30 full > /dev/null 2> "$out/perf-record-$name-$variant.log"
    {
      echo "#### $variant the SIMD defilter, with the inflate patch and the opaque skip"
      echo
      echo "| Source | Phase | Median, µs | 90th percentile, µs | Max, µs |"
      echo "|---|---|---|---|---|"
      sed -n 's/^PROFILE //p' "$out/phases-$name-$variant.txt"
      echo
      echo "perf record, 50 rounds with the warm-up, no prepare:"
      echo
      echo '```'
      sudo "$perf" report -i "$out/perf-$name-$variant.data" --no-children --sort dso,sym --stdio --percent-limit 0.3 2> /dev/null | grep -v '^#' | grep -v '^$' | head -n 25
      echo '```'
      echo
    } >> "$report"
  done
done

cat "$report"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$report" >> "$GITHUB_STEP_SUMMARY"
fi
