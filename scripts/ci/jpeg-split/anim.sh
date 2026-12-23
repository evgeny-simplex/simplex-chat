#!/usr/bin/env bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
work=$1
sandbox=$repo/cbits/media-sandbox
out=$work/results
mkdir -p "$out" "$work/corpus"

sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq clang python3-pil > "$out/apt.log" 2>&1

"$sandbox/tools/prepare.sh" > "$out/prepare.log" 2>&1
clang -O2 -ffp-contract=off -DWASM_RT_STACK_DEPTH_COUNT=1 -DWASM_RT_MAX_CALL_STACK_DEPTH=128 -pthread \
  -I "$sandbox/generated" -I "$sandbox" -I "$sandbox/wabt/wasm2c" -I "$sandbox/wabt/third_party/simde" \
  "$here/anim.c" "$sandbox/host.c" "$sandbox/module.c" "$sandbox/aeabi.c" "$sandbox/wabt/wasm2c/wasm-rt-mem-impl.c" -lm -o "$work/anim"

grep -P "^(set|jpeg)\t" "$repo/scripts/ci/picture-quality.tsv" | grep -P "^set|\tharbour\t" > "$work/jpeg.tsv"
python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$work/jpeg.tsv" "$work/corpus" > "$out/fetch.log" 2>&1
python3 -I "$here/anim.py" "$work/corpus" "$work/animations" | tee "$out/animations.log"

{
  echo "### Animations played at their canvas (box 4320 x 4320, today) and at a row's width (930 and 816 px), $(lscpu | sed -n 's/^Model name: *//p')"
  echo
  echo "| Animation | Canvas | Frame | Frame, ms, median of 48 | 90th percentile | Two frames' bitmaps, MB |"
  echo "|---|---|---|---|---|---|"
  for file in "$work/animations"/*; do
    for box in "4320 4320" "930 4320" "816 4320"; do
      "$work/anim" "$(basename "$file"), box ${box% *}" "$file" $box 48
    done
  done
} | tee "$out/report.md" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
