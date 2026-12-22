#!/usr/bin/env bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
work=$1
sandbox=$repo/cbits/media-sandbox
out=$work/results
summary=${GITHUB_STEP_SUMMARY:-$out/summary.md}
rounds=${ROUNDS:-60}
mkdir -p "$out" "$work/variants" "$work/bin" "$work/corpus"

report() {
  tee -a "$summary" "$out/report.md"
}

sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq clang python3-pil python3-numpy > "$out/apt.log" 2>&1
opt=-O2
[ "$(uname -m)" != x86_64 ] || opt=-O3
{
  echo "### Row decodes with DCT eighths, $(uname -m), $(nproc) CPUs, the host compiled with $opt"
  echo
  lscpu | grep -E "Model name" | sed 's/^/    /' || true
  echo
  echo "- powers: this branch, $(git -C "$repo" rev-parse --short HEAD): the power-of-two DCT scale that covers the box"
  echo "- eighths: this branch with patches/eighths.patch: the smallest DCT scale in eighths that covers the box"
  echo
} | report

"$sandbox/tools/prepare.sh" > "$out/prepare.log" 2>&1
host=$(uname -sm | tr ' ' -)
export WASI_SDK=$sandbox/generated/wasi-sdk-$(sed -n 1p "$sandbox/tools/wasi-sdk.txt")-$host
export WASM2C=$sandbox/generated/wasm2c-$(grep '"wabt' "$sandbox/tools/sources.json" | sha256sum | cut -c1-16)-$host/out/wasm2c
mkdir -p "$work/variants/powers" "$work/variants/eighths"
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$work/variants/powers/"
git -C "$repo" apply "$here/patches/eighths.patch"
"$sandbox/tools/generate.sh" > "$work/variants/generate-eighths.log" 2>&1
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$work/variants/eighths/"
git -C "$repo" apply -R "$here/patches/eighths.patch"

for name in powers eighths; do
  clang "$opt" -g -ffp-contract=off -DWASM_RT_STACK_DEPTH_COUNT=1 -DWASM_RT_MAX_CALL_STACK_DEPTH=128 -pthread \
    -I "$work/variants/$name" -I "$sandbox" -I "$sandbox/wabt/wasm2c" -I "$sandbox/wabt/third_party/simde" \
    "$here/split.c" "$sandbox/host.c" "$sandbox/module.c" "$sandbox/aeabi.c" "$sandbox/wabt/wasm2c/wasm-rt-mem-impl.c" -lm -o "$work/bin/split-$name" &
done
wait

grep -P "^(set|jpeg)\t" "$repo/scripts/ci/picture-quality.tsv" > "$work/jpeg.tsv"
python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$work/jpeg.tsv" "$work/corpus" > "$out/fetch.log" 2>&1
python3 -I "$here/images.py" "$work/corpus" "$work/pictures" "$sandbox/compact-icc-profiles/profiles/AdobeCompat-v4.icc" > "$out/images.log"
pictures=$work/pictures

run_split() {
  local variant=$1 label=$2 file=$3 width=$4 height=$5
  "$work/bin/split-$variant" "$label" "$file" "$width" "$height" "$rounds" | sed "s/^SPLIT | /| $variant | /" | report ||
    echo "| $variant | $label | failed | | | | | | |" | report
}

{
  echo
  echo "#### The module's calls, ms, median of $rounds rounds after 3 warm-up rounds"
  echo
  echo "Boxes: Android's row today (both sides halved while each stays at least 1000); 930 and 816 px wide, the rows of iOS (310 pt at 3x) and of Android at 1080 px (311 dp at 2.625x),"
  echo "which the module fits and resizes; the DCT eighths that cover those widths, which the module decodes unresized; the whole picture, as full screen decodes it."
  echo
  echo "| Variant | Picture, box | Frame | Open | Start | Next | Close | Total | Total, 90th percentile |"
  echo "|---|---|---|---|---|---|---|---|---|"
} | report
for name in synthetic harbour chamois gorge; do
  file=$pictures/$name-1600.jpg
  run_split powers "$name-1600, row today" "$file" 1600 1200
  run_split powers "$name-1600, 930 px" "$file" 930 698
  run_split eighths "$name-1600, 930 px" "$file" 930 698
  run_split powers "$name-1600, 816 px" "$file" 816 612
  run_split eighths "$name-1600, 816 px" "$file" 816 612
  run_split eighths "$name-1600, 5/8 covering both" "$file" 1000 750
  run_split powers "$name-1600, full screen" "$file" 1600 1200
  file=$pictures/$name-4032.jpg
  run_split powers "$name-4032, row today" "$file" 2016 1512
  run_split powers "$name-4032, 930 px" "$file" 930 698
  run_split eighths "$name-4032, 930 px" "$file" 930 698
  run_split powers "$name-4032, 816 px" "$file" 816 612
  run_split eighths "$name-4032, 816 px" "$file" 816 612
  run_split eighths "$name-4032, 2/8 covering both" "$file" 1008 756
  run_split powers "$name-4032, full screen" "$file" 4032 3024
done
