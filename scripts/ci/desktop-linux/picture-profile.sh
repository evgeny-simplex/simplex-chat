#!/bin/bash

set -euo pipefail

mkdir -p "$1"
out=$(cd "$1" && pwd)
libs=$PWD/apps/multiplatform/common/src/commonMain/cpp/desktop/libs/linux-$(uname -m)
rounds=${PROFILE_ROUNDS:-20}
harness=$out/picture-profile
report=$out/profile.md

python3 -I - "$out/screenshot.ppm" << 'EOF'
import sys
w, h = 5120, 2880
def hash_(x, y):
    z = ((x * 73856093) ^ (y * 19349663))
    return ((z ^ (z >> 13)) * 1274126177) >> 20
rows = []
for y in range(h):
    if y % 360 < 72:
        rows.append(bytes((236, 239, 244)) * w)
        continue
    row = bytearray()
    for x in range(w):
        if y % 24 < 14 and x % 640 < 520 and hash_(x // 3, y // 3) & 3 == 0:
            row += b"\x1e\x20\x24"
        elif (x // 640) % 3 == 1:
            row += b"\xf7\xf8\xfa"
        else:
            row += b"\xff\xff\xff"
    rows.append(bytes(row))
with open(sys.argv[1], "wb") as f:
    f.write(b"P6\n%d %d\n255\n" % (w, h))
    f.writelines(rows)
EOF
convert "$out/screenshot.ppm" "$out/palette.png"
convert "$out/screenshot.ppm" -define png:compression-filter=5 -define png:compression-level=6 "PNG24:$out/truecolor.png"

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
print("rows by filter type (0 none, 1 sub, 2 up, 3 average, 4 paeth):", dict(sorted(counts.items())))
EOF
}

gcc -O2 -o "$harness" scripts/ci/picture-profile.c "$libs"/libHSrts*_thr-*.so -L"$libs" -lsimplex -Wl,-rpath,"$libs"
sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0
perf=
if sudo apt-get install -y "linux-tools-$(uname -r)" linux-tools-common > "$out/apt-perf.log" 2>&1; then
  perf=1
fi

: > "$report"
for name in palette truecolor; do
  picture=$out/$name.png
  "$harness" "$picture" "$rounds" > "$out/phases-$name.txt"
  {
    echo "### The 5120 x 2880 screenshot as a $name PNG written by ImageMagick, $rounds rounds"
    echo
    describe "$picture" | sed 's/^/    /'
    echo
    echo "| Source | Phase | Median, µs | 90th percentile, µs | Max, µs |"
    echo "|---|---|---|---|---|"
    sed -n 's/^PROFILE //p' "$out/phases-$name.txt"
    echo
  } >> "$report"
  if [ -n "$perf" ]; then
    sudo perf record -F 20000 -o "$out/perf-$name.data" -- "$harness" "$picture" 30 box > /dev/null 2> "$out/perf-record-$name.log"
    {
      echo "perf record of the $name PNG within 1080 x 1920, 50 rounds with the warm-up, after one prepare:"
      echo
      echo '```'
      sudo perf report -i "$out/perf-$name.data" --no-children --sort dso,sym --stdio --percent-limit 0.3 2> /dev/null | grep -v '^#' | grep -v '^$' | head -n 40
      echo '```'
      echo
    } >> "$report"
  fi
done

cat "$report"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$report" >> "$GITHUB_STEP_SUMMARY"
fi
