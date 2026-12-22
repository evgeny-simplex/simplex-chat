#!/usr/bin/env bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
work=$1
sandbox=$repo/cbits/media-sandbox
out=$work/results
summary=${GITHUB_STEP_SUMMARY:-$out/summary.md}
rounds=${ROUNDS:-60}
profiles=$sandbox/compact-icc-profiles/profiles
mkdir -p "$out" "$work/variants" "$work/bin" "$work/corpus" "$work/profiled"

report() {
  tee -a "$summary" "$out/report.md"
}

sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq clang python3-pil python3-numpy > "$out/apt.log" 2>&1
perf=
if sudo apt-get install -y -qq "linux-tools-$(uname -r)" linux-tools-common >> "$out/apt.log" 2>&1; then
  sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0 > /dev/null
  perf=perf
fi
opt=-O2
[ "$(uname -m)" != x86_64 ] || opt=-O3
{
  echo "### Colour conversion through tables, $(uname -m), $(nproc) CPUs, the host compiled with $opt"
  echo
  lscpu | grep -E "Model name" | sed 's/^/    /' || true
  echo
  echo "- floats: this branch, $(git -C "$repo" rev-parse --short HEAD): float tables, interpolated"
  echo "- integers: this branch with patches/colour-tables.patch: integer tables"
  echo
} | report

"$sandbox/tools/prepare.sh" > "$out/prepare.log" 2>&1
host=$(uname -sm | tr ' ' -)
export WASI_SDK=$sandbox/generated/wasi-sdk-$(sed -n 1p "$sandbox/tools/wasi-sdk.txt")-$host
export WASM2C=$sandbox/generated/wasm2c-$(grep '"wabt' "$sandbox/tools/sources.json" | sha256sum | cut -c1-16)-$host/out/wasm2c
mkdir -p "$work/variants/floats" "$work/variants/integers"
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$work/variants/floats/"
git -C "$repo" apply "$here/patches/colour-tables.patch"
"$sandbox/tools/generate.sh" > "$work/variants/generate-integers.log" 2>&1
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$work/variants/integers/"
git -C "$repo" apply -R "$here/patches/colour-tables.patch"

for name in floats integers; do
  clang "$opt" -g -ffp-contract=off -DWASM_RT_STACK_DEPTH_COUNT=1 -DWASM_RT_MAX_CALL_STACK_DEPTH=128 -pthread \
    -I "$work/variants/$name" -I "$sandbox" -I "$sandbox/wabt/wasm2c" -I "$sandbox/wabt/third_party/simde" \
    "$here/split.c" "$sandbox/host.c" "$sandbox/module.c" "$sandbox/aeabi.c" "$sandbox/wabt/wasm2c/wasm-rt-mem-impl.c" -lm -o "$work/bin/split-$name" &
done
wait

printf 'set\tname\twidth\theight\tlicence\turl\tsha1\n' > "$work/harbour.tsv"
grep -P "^jpeg\tharbour\t" "$repo/scripts/ci/picture-quality.tsv" >> "$work/harbour.tsv"
python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$work/harbour.tsv" "$work/corpus" > "$out/fetch.log" 2>&1
python3 -I "$here/images.py" "$work/corpus" "$work/pictures" "$profiles/AdobeCompat-v4.icc" > "$out/images.log"
for profile in AdobeCompat-v4 ProPhoto-v4 Rec2020-v4 Rec709-v4; do
  python3 -I -c "
import sys
from PIL import Image
image = Image.open(sys.argv[1])
with open(sys.argv[2], 'rb') as f:
    image.save(sys.argv[3], 'JPEG', quality=90, subsampling=2, icc_profile=f.read())
" "$work/pictures/harbour-1600.jpg" "$profiles/$profile.icc" "$work/profiled/harbour-$profile.jpg"
done

{
  echo
  echo "#### The module's calls, ms, median of $rounds rounds after 3 warm-up rounds, 1600 x 1200 at 1/1"
  echo
  echo "| Variant | Picture | Frame | Open | Start | Next | Close | Total | Total, 90th percentile |"
  echo "|---|---|---|---|---|---|---|---|---|"
} | report
for file in "$work/pictures/harbour-1600.jpg" "$work/profiled"/*.jpg; do
  for name in floats integers; do
    "$work/bin/split-$name" "$(basename "$file" .jpg)" "$file" 1600 1200 "$rounds" | sed "s/^SPLIT | /| $name | /" | report
  done
done

if [ -n "$perf" ]; then
  for name in floats integers; do
    sudo perf record -F 20000 -o "$work/perf.data" -- "$work/bin/split-$name" adobe "$work/profiled/harbour-AdobeCompat-v4.jpg" 1600 1200 100 > /dev/null 2> "$work/perf-record.log"
    {
      echo
      echo "#### perf: $name, harbour-AdobeCompat-v4, CPU time by symbol"
      echo
      echo '```'
      sudo perf report -i "$work/perf.data" --no-children --sort sym --stdio --percent-limit 0.4 2> /dev/null | grep -v '^#' | grep -v '^$' |
        sed 's/0x5F/_/g' | head -n 20
      echo '```'
    } | report
  done
fi
