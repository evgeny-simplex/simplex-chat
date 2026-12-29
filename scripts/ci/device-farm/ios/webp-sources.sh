#!/bin/bash

set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 <output directory>" >&2
  exit 2
fi
mkdir -p "$1"
out=$(cd "$1" && pwd)
tools=$(mktemp -d)

cmake -S cbits/media-sandbox/libwebp -B "$tools/libwebp" -DCMAKE_BUILD_TYPE=Release \
  -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=ON -DWEBP_BUILD_DWEBP=OFF -DWEBP_BUILD_GIF2WEBP=OFF \
  -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_LIBWEBPMUX=OFF \
  -DWEBP_BUILD_WEBPMUX=OFF -DWEBP_BUILD_EXTRAS=OFF > "$tools/cmake.log"
cmake --build "$tools/libwebp" --target cwebp -j "$(sysctl -n hw.ncpu)" > "$tools/build.log"
cwebp=$tools/libwebp/cwebp

xcrun swiftc -O -D PICTURE_BENCH -o "$tools/webp-sources" \
  apps/ios/SimpleXChat/PictureExperimentPixels.swift scripts/ci/device-farm/ios/webp-sources/main.swift
"$tools/webp-sources" pixels "$tools/pixels"
shasum -a 256 "$tools"/pixels/*.ppm
for ppm in "$tools"/pixels/*.ppm; do
  "$cwebp" -quiet -q 75 "$ppm" -o "${ppm%.ppm}.webp"
done
"$tools/webp-sources" animate "$tools/pixels"

find "$tools/pixels" -name 'webp-*.webp' ! -name '*-frame-*' -exec cp {} "$out/" \;
echo "cwebp $("$cwebp" -version | head -n 1) -q 75 of libwebp $(git rev-parse HEAD:cbits/media-sandbox/libwebp), from PPM of the runner's pixels" > "$out/manifest.txt"
ls -la "$out"
cat "$out/manifest.txt"
