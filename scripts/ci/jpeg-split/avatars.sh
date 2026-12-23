#!/usr/bin/env bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
work=$1
sandbox=$repo/cbits/media-sandbox
out=$work/results
mkdir -p "$out" "$work/variant" "$work/corpus"

sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq clang python3-pil > "$out/apt.log" 2>&1

"$sandbox/tools/prepare.sh" > "$out/prepare.log" 2>&1
host=$(uname -sm | tr ' ' -)
export WASI_SDK=$sandbox/generated/wasi-sdk-$(sed -n 1p "$sandbox/tools/wasi-sdk.txt")-$host
export WASM2C=$sandbox/generated/wasm2c-$(grep '"wabt' "$sandbox/tools/sources.json" | sha256sum | cut -c1-16)-$host/out/wasm2c
git -C "$repo" apply "$here/patches/d2.patch"
"$sandbox/tools/generate.sh" > "$out/generate.log" 2>&1
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$sandbox/host.c" "$work/variant/"
git -C "$repo" apply -R "$here/patches/d2.patch"
clang -O2 -ffp-contract=off -DWASM_RT_STACK_DEPTH_COUNT=1 -DWASM_RT_MAX_CALL_STACK_DEPTH=128 -pthread \
  -I "$work/variant" -I "$sandbox" -I "$sandbox/wabt/wasm2c" -I "$sandbox/wabt/third_party/simde" \
  "$here/split.c" "$work/variant/host.c" "$sandbox/module.c" "$sandbox/aeabi.c" "$sandbox/wabt/wasm2c/wasm-rt-mem-impl.c" -lm -o "$work/split"

grep -P "^(set|jpeg)\t" "$repo/scripts/ci/picture-quality.tsv" | grep -P "^set|\t(harbour|chamois|gorge)\t" > "$work/jpeg.tsv"
python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$work/jpeg.tsv" "$work/corpus" > "$out/fetch.log" 2>&1
python3 -I "$here/avatars.py" "$work/corpus" "$work/avatars" | tee "$out/avatars.log"

{
  echo "### 50 avatars of at most 12500 characters (JPEG quality 20, the largest square within 9350 bytes), decoded by the module, $(lscpu | sed -n 's/^Model name: *//p')"
  echo
  echo "| Box | Frames | Decode of all 50, ms (sum of medians of 20 rounds) | Bitmaps of all 50, MB |"
  echo "|---|---|---|---|"
  for box in 4320 180 108; do
    total=0
    bytes=0
    frames=""
    for file in "$work/avatars"/*.jpg; do
      line=$(SPLIT_MEMORY_MB=128 "$work/split" "$(basename "$file")" "$file" "$box" "$box" 20)
      size=$(cut -d'|' -f3 <<< "$line" | tr -d ' ')
      ms=$(cut -d'|' -f8 <<< "$line" | tr -d ' ')
      total=$(python3 -c "print($total + $ms)")
      bytes=$(python3 -c "w, h = '$size'.split('x'); print($bytes + int(w) * int(h) * 4)")
      frames="$frames $size"
    done
    echo "| $box x $box | $(tr ' ' '\n' <<< "$frames" | sort | uniq -c | sort -rn | head -3 | awk '{printf "%s×%s ", $1, $2}') | $(printf '%.1f' "$total") | $(python3 -c "print(f'{$bytes / 1048576:.2f}')") |"
  done
} | tee "$out/report.md" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
