#!/usr/bin/env bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
work=$1
sandbox=$repo/cbits/media-sandbox
out=$work/results
mkdir -p "$out" "$work/bin" "$work/corpus" "$work/dumps"

sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq clang python3-pil python3-numpy cmake ninja-build libpng-dev > "$out/apt.log" 2>&1

"$sandbox/tools/prepare.sh" > "$out/prepare.log" 2>&1
host=$(uname -sm | tr ' ' -)
export WASI_SDK=$sandbox/generated/wasi-sdk-$(sed -n 1p "$sandbox/tools/wasi-sdk.txt")-$host
export WASM2C=$sandbox/generated/wasm2c-$(grep '"wabt' "$sandbox/tools/sources.json" | sha256sum | cut -c1-16)-$host/out/wasm2c
variants=merged
for variant in $variants; do
  mkdir -p "$work/variants/$variant"
  cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$sandbox/host.c" "$work/variants/$variant/"
done
for variant in $variants; do
  clang -O2 -ffp-contract=off -DWASM_RT_STACK_DEPTH_COUNT=1 -DWASM_RT_MAX_CALL_STACK_DEPTH=128 -pthread \
    -I "$work/variants/$variant" -I "$sandbox" -I "$sandbox/wabt/wasm2c" -I "$sandbox/wabt/third_party/simde" \
    "$here/split.c" "$work/variants/$variant/host.c" "$sandbox/module.c" "$sandbox/aeabi.c" "$sandbox/wabt/wasm2c/wasm-rt-mem-impl.c" -lm -o "$work/bin/split-$variant" &
done
wait

grep -P "^(set|jpeg)\t" "$repo/scripts/ci/picture-quality.tsv" | grep -P "^set|\t(harbour|chamois|gorge)\t" > "$work/jpeg.tsv"
python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$work/jpeg.tsv" "$work/corpus" > "$out/fetch.log" 2>&1
python3 -I "$here/images.py" "$work/corpus" "$work/pictures" "$sandbox/compact-icc-profiles/profiles/AdobeCompat-v4.icc" > "$out/images.log"

: > "$work/times.txt"
for name in synthetic harbour chamois gorge; do
  for size in 1600 4032; do
    file=$work/pictures/$name-$size.jpg
    if [ "$size" = 1600 ]; then full="1600 1200"; else full="4032 3024"; fi
    SPLIT_MEMORY_MB=512 "$work/bin/split-merged" full "$file" $full 1 "$work/dumps/$name-$size-full.rgba" > /dev/null
    for width in 930 816; do
      for variant in $variants; do
        ms=$(SPLIT_MEMORY_MB=512 "$work/bin/split-$variant" "$name-$size" "$file" "$width" 4320 40 "$work/dumps/$name-$size-$variant-$width.rgba" | cut -d'|' -f8 | tr -d ' ')
        echo "$variant $name-$size-$width $ms" >> "$work/times.txt"
      done
    done
  done
done

: > "$work/screen.txt"
for name in synthetic harbour chamois gorge; do
  for box in "1080 2400" "2400 1080" "65535 65535"; do
    SPLIT_MEMORY_MB=512 "$work/bin/split-merged" "$name-4032 in ${box/ /x}" "$work/pictures/$name-4032.jpg" $box 20 >> "$work/screen.txt"
  done
done

quality=$work/ssimulacra2
git clone --quiet --depth 1 --branch v0.11.1 https://github.com/libjxl/libjxl "$quality/libjxl"
git -C "$quality/libjxl" submodule update --init --quiet third_party/brotli third_party/highway third_party/skcms
cmake -S "$quality/libjxl" -B "$quality/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF \
  -DJPEGXL_ENABLE_DEVTOOLS=ON -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF -DJPEGXL_ENABLE_MANPAGES=OFF \
  -DJPEGXL_ENABLE_SJPEG=OFF -DJPEGXL_ENABLE_JPEGLI=OFF -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_DOXYGEN=OFF > "$out/libjxl.log" 2>&1
cmake --build "$quality/build" --target ssimulacra2 >> "$out/libjxl.log" 2>&1
{
  echo "### Rows of the merged module $(git -C "$repo" rev-parse --short HEAD~4): SSIMULACRA 2 against Lanczos, and the module's total ms (median of 40), $(lscpu | sed -n 's/^Model name: *//p')"
  echo
  python3 -I "$here/sharpest.py" "$quality/build/tools/ssimulacra2" "$work/dumps" "$work/times.txt" "$out/scored" $variants
  echo
  echo "### Full screen of 12 MP JPEGs (4032 x 3024) in the merged module: the frame, its RGBA MB, and the module's ms (median and p90 of 20)"
  echo
  echo "| Picture, box | frame | MB | open | start | next | close | total | p90 |"
  echo "|---|---|---|---|---|---|---|---|---|"
  awk -F'|' '{ split($3, s, " x "); printf "|%s|%s| %.1f |%s|%s|%s|%s|%s|%s|\n", $2, $3, s[1] * s[2] * 4 / 1e6, $4, $5, $6, $7, $8, $9 }' "$work/screen.txt"
} | tee "$out/report.md" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
cat "$out/report.md"
