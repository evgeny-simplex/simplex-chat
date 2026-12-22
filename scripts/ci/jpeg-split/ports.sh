#!/usr/bin/env bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
work=$1
today=$(cd "$2" && pwd)
sandbox=$repo/cbits/media-sandbox
out=$work/results
summary=${GITHUB_STEP_SUMMARY:-$out/summary.md}
rounds=${ROUNDS:-60}
variants=(today huffman ports all c)
mkdir -p "$out" "$work/variants" "$work/bin" "$work/dumps" "$work/corpus"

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
  echo "### JPEG decode with the ports after libjpeg-turbo's Neon code, $(uname -m), $(nproc) CPUs, the host compiled with $opt"
  echo
  lscpu | grep -E "Model name|Vendor ID" | sed 's/^/    /' || true
  echo
  clang --version | head -n 1
  echo
  echo "- today: $(git -C "$today" rev-parse --short HEAD), the head of #8538"
  echo "- huffman: today with mozjpeg's 64-bit Huffman buffer in WebAssembly"
  echo "- ports: this branch without that buffer"
  echo "- all: this branch, $(git -C "$repo" rev-parse --short HEAD)"
  echo "- c: this branch with each SIMD function of the decoder off, mozjpeg's C path"
  echo
} | report

"$sandbox/tools/prepare.sh" > "$out/prepare.log" 2>&1
host=$(uname -sm | tr ' ' -)
export WASI_SDK=$sandbox/generated/wasi-sdk-$(sed -n 1p "$sandbox/tools/wasi-sdk.txt")-$host
export WASM2C=$sandbox/generated/wasm2c-$(grep '"wabt' "$sandbox/tools/sources.json" | sha256sum | cut -c1-16)-$host/out/wasm2c

keep() {
  local name=$1 tree=$2 dir=$work/variants/$1
  mkdir -p "$dir"
  cp "$tree/cbits/media-sandbox/generated/image-wasm.c" "$tree/cbits/media-sandbox/generated/image-wasm.h" "$dir/"
  echo "$tree" > "$dir/tree"
}

generate() {
  local name=$1 tree=$2
  if "$tree/cbits/media-sandbox/tools/generate.sh" > "$work/variants/generate-$name.log" 2>&1; then
    keep "$name" "$tree"
  else
    echo "$name: the module was not generated" | report
    tail -n 30 "$work/variants/generate-$name.log"
  fi
}

mozjpeg_of() {
  echo "$1/cbits/media-sandbox/hs-jpeg-turbo/jpeg-turbo/cbits/mozjpeg"
}

keep all "$repo"
generate today "$today"
git -C "$(mozjpeg_of "$today")" apply "$here/patches/huff64.patch"
generate huffman "$today"
git -C "$(mozjpeg_of "$today")" apply -R "$here/patches/huff64.patch"
git -C "$(mozjpeg_of "$repo")" apply -R "$here/patches/huff64.patch"
generate ports "$repo"
git -C "$(mozjpeg_of "$repo")" apply "$here/patches/huff64.patch"
git -C "$repo" apply "$here/patches/c-path.patch"
generate c "$repo"
git -C "$repo" apply -R "$here/patches/c-path.patch"

build_split() {
  local name=$1 dir=$work/variants/$1 tree
  [ -e "$dir/image-wasm.c" ] || return 0
  tree=$(cat "$dir/tree")/cbits/media-sandbox
  clang "$opt" -g -ffp-contract=off -DWASM_RT_STACK_DEPTH_COUNT=1 -DWASM_RT_MAX_CALL_STACK_DEPTH=128 -pthread \
    -I "$dir" -I "$tree" -I "$tree/wabt/wasm2c" -I "$tree/wabt/third_party/simde" \
    "$here/split.c" "$tree/host.c" "$tree/module.c" "$tree/aeabi.c" "$tree/wabt/wasm2c/wasm-rt-mem-impl.c" -lm \
    -o "$work/bin/split-$name" > "$work/bin/split-$name.log" 2>&1 || { echo "split-$name: not built" | report; tail -n 30 "$work/bin/split-$name.log"; }
}
for name in "${variants[@]}"; do
  build_split "$name" &
done

neon=
if [ "$(uname -m)" = aarch64 ]; then
  jpeg=$sandbox/hs-jpeg-turbo/jpeg-turbo/cbits
  arm=$jpeg/mozjpeg/simd/arm
  mkdir -p "$work/obj-neon"
  for source in $(tr -d '\r' < "$sandbox/module/mozjpeg.txt" | sed "s|^|$sandbox/|") "$jpeg"/wrapper/j*.c "$arm/aarch64/jsimd.c" "$arm/aarch64/jchuff-neon.c" \
    "$arm"/jccolor-neon.c "$arm"/jcgray-neon.c "$arm"/jcphuff-neon.c "$arm"/jcsample-neon.c "$arm"/jdcolor-neon.c "$arm"/jdmerge-neon.c \
    "$arm"/jdsample-neon.c "$arm"/jfdctfst-neon.c "$arm"/jfdctint-neon.c "$arm"/jidctfst-neon.c "$arm"/jidctint-neon.c "$arm"/jidctred-neon.c \
    "$arm"/jquanti-neon.c; do
    clang -O2 -g -DNEON_INTRINSICS -DNO_GETENV -DNO_PUTENV -I "$jpeg" -I "$jpeg/mozjpeg" -c "$source" -o "$work/obj-neon/$(basename "$source").o"
  done
  ar rcs "$work/lib-neon.a" "$work/obj-neon"/*.o
  clang -O2 -g -I "$jpeg" -I "$jpeg/mozjpeg" "$here/native.c" "$work/lib-neon.a" -o "$work/bin/native-neon"
  neon=$work/bin/native-neon
fi
wait
ls -la "$work/bin" > "$out/bin.txt"

grep -P "^(set|jpeg)\t" "$repo/scripts/ci/picture-quality.tsv" > "$work/jpeg.tsv"
python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$work/jpeg.tsv" "$work/corpus" > "$out/fetch.log" 2>&1 ||
  { echo "the corpus was not fetched" | report; tail -n 20 "$out/fetch.log"; }
python3 -I "$here/images.py" "$work/corpus" "$work/pictures" "$sandbox/compact-icc-profiles/profiles/AdobeCompat-v4.icc" > "$out/images.log"
python3 -I "$here/strip.py" "$work/corpus" "$work/originals" > "$work/originals.tsv"
python3 -I "$here/strip.py" "$sandbox/hs-jpeg-turbo/jpeg-turbo/cbits/mozjpeg/testimages" "$work/conformance" > "$work/conformance.tsv"
pictures=$work/pictures
{
  echo
  echo "Corpus, without its EXIF and ICC segments:"
  echo
  echo "| File | Width | Height | Coding | Sampling |"
  echo "|---|---|---|---|---|"
  sed 's/^/| /; s/\t/ | /g; s/$/ |/' "$work/originals.tsv" "$work/conformance.tsv"
} | report

run_split() {
  local variant=$1 label=$2 file=$3 width=$4 height=$5
  [ -x "$work/bin/split-$variant" ] || return 0
  "$work/bin/split-$variant" "$label" "$file" "$width" "$height" "$rounds" | sed "s/^SPLIT | /| $variant | /" | report ||
    echo "| $variant | $label | failed | | | | | | |" | report
}

{
  echo
  echo "#### The module's calls, ms, median of $rounds rounds after 3 warm-up rounds"
  echo
  echo "| Variant | Picture | Frame | Open | Start | Next | Close | Total | Total, 90th percentile |"
  echo "|---|---|---|---|---|---|---|---|---|"
} | report
for name in synthetic harbour chamois gorge; do
  for variant in "${variants[@]}"; do
    run_split "$variant" "$name-1600 at 1/1" "$pictures/$name-1600.jpg" 1600 1200
  done
  for d in 2 4 8; do
    for variant in "${variants[@]}"; do
      run_split "$variant" "$name-4032 at 1/$d" "$pictures/$name-4032.jpg" $((4032 / d)) $((3024 / d))
    done
  done
done
for variant in "${variants[@]}"; do
  run_split "$variant" "harbour-adobe-1600 at 1/1" "$pictures/harbour-adobe-1600.jpg" 1600 1200
done

if [ -n "$neon" ]; then
  {
    echo
    echo "#### Native libjpeg-turbo with Neon, the same mozjpeg, ms, median of $rounds rounds"
    echo
    echo "| Build | Picture | Frame | Decode | Decode, 90th percentile |"
    echo "|---|---|---|---|---|"
  } | report
  for name in synthetic harbour chamois gorge; do
    "$neon" "$name-1600 at 1/1" "$pictures/$name-1600.jpg" 1 1 "$rounds" | sed "s/^NATIVE | /| neon | /" | report
    for d in 2 4 8; do
      "$neon" "$name-4032 at 1/$d" "$pictures/$name-4032.jpg" 1 "$d" "$rounds" | sed "s/^NATIVE | /| neon | /" | report
    done
  done
fi

compare() {
  local label=$1 file=$2 d=$3 width=$4 height=$5 box_width box_height variant frame row
  box_width=$(((width + d - 1) / d))
  box_height=$(((height + d - 1) / d))
  for variant in c today ports all; do
    SPLIT_MEMORY_MB=1024 "$work/bin/split-$variant" "$label" "$file" "$box_width" "$box_height" 1 "$work/dumps/$variant.rgba" > /dev/null 2> "$work/dumps/$variant.err" ||
      printf 'refused, %s\n' "$(tr '\n' ' ' < "$work/dumps/$variant.err")" > "$work/dumps/$variant.rgba"
  done
  frame=$(head -n 1 "$work/dumps/c.rgba")
  if [ "$frame" != "$box_width $box_height" ]; then
    row="| $label | 1/$d | $frame, the box $box_width x $box_height | not compared | | |"
  else
    row="| $label | 1/$d | $frame |"
    for variant in today ports all; do
      if cmp -s "$work/dumps/c.rgba" "$work/dumps/$variant.rgba"; then
        row+=" identical |"
      else
        row+=" $(cmp -l "$work/dumps/c.rgba" "$work/dumps/$variant.rgba" 2> /dev/null | wc -l) bytes differ |"
      fi
    done
  fi
  echo "$row" | report
  rm -f "$work/dumps"/*.rgba "$work/dumps"/*.err
}

{
  echo
  echo "#### Pixels against the C path (variant c) at each DCT scale; a frame the module resizes is not compared"
  echo
  echo "| Picture | Scale | Frame | today | ports | all |"
  echo "|---|---|---|---|---|---|"
} | report
while IFS=$'\t' read -r name width height _; do
  for d in 1 2 4 8; do
    compare "$name" "$work/conformance/$name" "$d" "$width" "$height"
  done
done < "$work/conformance.tsv"
while IFS=$'\t' read -r name width height _; do
  for d in 1 2 4 8; do
    compare "$name" "$work/originals/$name" "$d" "$width" "$height"
  done
done < "$work/originals.tsv"
for file in "$pictures"/*.jpg; do
  name=$(basename "$file" .jpg)
  case "$name" in
    *-4032) size="4032 3024" ;;
    *) size="1600 1200" ;;
  esac
  for d in 1 2 4 8; do
    compare "$name" "$file" "$d" $size
  done
done

if [ -n "$perf" ]; then
  profile() {
    local label=$1
    shift
    sudo perf record -F 20000 -o "$work/perf.data" -- "$@" > /dev/null 2> "$work/perf-record.log" || return 0
    {
      echo
      echo "#### perf: $label, CPU time by symbol"
      echo
      echo '```'
      sudo perf report -i "$work/perf.data" --no-children --sort sym --stdio --percent-limit 0.4 2> /dev/null | grep -v '^#' | grep -v '^$' |
        sed 's/0x5F/_/g' | head -n 32
      echo '```'
    } | report
  }
  for variant in today all; do
    profile "$variant, synthetic-1600 at 1/1" "$work/bin/split-$variant" synthetic-1600 "$pictures/synthetic-1600.jpg" 1600 1200 200
    profile "$variant, harbour-1600 at 1/1" "$work/bin/split-$variant" harbour-1600 "$pictures/harbour-1600.jpg" 1600 1200 200
    profile "$variant, harbour-4032 at 1/2" "$work/bin/split-$variant" harbour-4032 "$pictures/harbour-4032.jpg" 2016 1512 100
    profile "$variant, harbour-4032 at 1/4" "$work/bin/split-$variant" harbour-4032 "$pictures/harbour-4032.jpg" 1008 756 100
  done
  if [ -n "$neon" ]; then
    profile "native Neon, harbour-1600 at 1/1" "$neon" harbour-1600 "$pictures/harbour-1600.jpg" 1 1 300
    profile "native Neon, harbour-4032 at 1/2" "$neon" harbour-4032 "$pictures/harbour-4032.jpg" 1 2 100
  fi
else
  echo "perf is not installable" | report
fi
