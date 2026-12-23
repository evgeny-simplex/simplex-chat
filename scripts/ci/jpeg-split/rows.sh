#!/usr/bin/env bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
work=$1
sandbox=$repo/cbits/media-sandbox
out=$work/results
summary=${GITHUB_STEP_SUMMARY:-$out/summary.md}
mkdir -p "$out" "$work/variants" "$work/bin" "$work/corpus" "$work/dumps"

report() {
  tee -a "$summary" "$out/report.md"
}

sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq clang python3-pil python3-numpy cmake ninja-build libpng-dev > "$out/apt.log" 2>&1

"$sandbox/tools/prepare.sh" > "$out/prepare.log" 2>&1
host=$(uname -sm | tr ' ' -)
export WASI_SDK=$sandbox/generated/wasi-sdk-$(sed -n 1p "$sandbox/tools/wasi-sdk.txt")-$host
export WASM2C=$sandbox/generated/wasm2c-$(grep '"wabt' "$sandbox/tools/sources.json" | sha256sum | cut -c1-16)-$host/out/wasm2c
mkdir -p "$work/variants/powers" "$work/variants/d2" "$work/variants/remedy"
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$sandbox/host.c" "$work/variants/powers/"
git -C "$repo" apply "$here/patches/d2.patch"
"$sandbox/tools/generate.sh" > "$work/variants/generate-d2.log" 2>&1
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$sandbox/host.c" "$work/variants/d2/"
git -C "$repo" apply "$here/patches/remedy.patch"
"$sandbox/tools/generate.sh" > "$work/variants/generate-remedy.log" 2>&1
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$sandbox/host.c" "$work/variants/remedy/"
git -C "$repo" apply -R "$here/patches/remedy.patch"
git -C "$repo" apply -R "$here/patches/d2.patch"

for name in powers d2 remedy; do
  clang -O2 -ffp-contract=off -DWASM_RT_STACK_DEPTH_COUNT=1 -DWASM_RT_MAX_CALL_STACK_DEPTH=128 -pthread \
    -I "$work/variants/$name" -I "$sandbox" -I "$sandbox/wabt/wasm2c" -I "$sandbox/wabt/third_party/simde" \
    "$here/split.c" "$work/variants/$name/host.c" "$sandbox/module.c" "$sandbox/aeabi.c" "$sandbox/wabt/wasm2c/wasm-rt-mem-impl.c" -lm -o "$work/bin/split-$name" &
done
wait

grep -P "^(set|jpeg)\t" "$repo/scripts/ci/picture-quality.tsv" | grep -P "^set|\t(harbour|chamois|gorge)\t" > "$work/jpeg.tsv"
python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$work/jpeg.tsv" "$work/corpus" > "$out/fetch.log" 2>&1
python3 -I "$here/images.py" "$work/corpus" "$work/pictures" "$sandbox/compact-icc-profiles/profiles/AdobeCompat-v4.icc" > "$out/images.log"
mkdir -p "$out/pictures"
for name in synthetic harbour chamois gorge; do
  cp "$work/pictures/$name-1600.jpg" "$work/pictures/$name-4032.jpg" "$out/pictures/"
done

dump() {
  local variant=$1 file=$2 width=$3 height=$4 output=$5
  SPLIT_MEMORY_MB=512 "$work/bin/split-$variant" "$(basename "$output")" "$file" "$width" "$height" 1 "$output" > /dev/null
}
for name in synthetic harbour chamois gorge; do
  for size in 1600 4032; do
    file=$work/pictures/$name-$size.jpg
    if [ "$size" = 1600 ]; then full="1600 1200" today="1600 1200"; else full="4032 3024" today="2016 1512"; fi
    dump powers "$file" $full "$work/dumps/$name-$size-full.rgba"
    dump powers "$file" $today "$work/dumps/$name-$size-android.rgba"
    for width in 930 816; do
      dump powers "$file" "$width" 4320 "$work/dumps/$name-$size-ios-$width.rgba"
      dump d2 "$file" "$width" 4320 "$work/dumps/$name-$size-d2-$width.rgba"
      dump remedy "$file" "$width" 4320 "$work/dumps/$name-$size-remedy-$width.rgba"
    done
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
  echo "### Rows' quality: SSIMULACRA 2 against the whole picture resized by Lanczos to the row's size; the GPU modelled as bilinear sampling without mipmaps"
  echo
  echo "- Android today: the box of master's halving (1600 x 1200 whole, 4032 x 3024 halved), scaled to the row"
  echo "- iOS today: the row's width as the box, the power-of-two DCT scale that covers it, resized in the module by stb_image_resize2"
  echo "- D2: the row's width as the box, the DCT eighths that cover it, unresized, scaled to the row"
  echo
  python3 -I "$here/rows.py" "$quality/build/tools/ssimulacra2" "$work/dumps" "$out/rows"
} | report

{
  echo
  echo "### The module's calls for a row's box, ms, median of 60 rounds after 3 warm-up rounds, $(lscpu | sed -n 's/^Model name: *//p')"
  echo
  echo "| Variant | Picture, row | Frame | Open | Start | Next | Close | Total | Total, 90th percentile |"
  echo "|---|---|---|---|---|---|---|---|---|"
  for name in synthetic harbour chamois gorge; do
    for size in 1600 4032; do
      for width in 930 816; do
        for variant in powers d2 remedy; do
          SPLIT_MEMORY_MB=512 "$work/bin/split-$variant" "$name-$size, $width px" "$work/pictures/$name-$size.jpg" "$width" 4320 60 | sed "s/^SPLIT | /| $variant | /"
        done
      done
    done
  done
} | report
