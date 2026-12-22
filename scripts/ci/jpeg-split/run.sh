#!/usr/bin/env bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
sandbox=$repo/cbits/media-sandbox
mozjpeg=$sandbox/hs-jpeg-turbo/jpeg-turbo/cbits
work=$1
out=$work/results
summary=${GITHUB_STEP_SUMMARY:-$out/summary.md}
rounds=${ROUNDS:-60}
mkdir -p "$out" "$work/variants" "$work/bin" "$work/dumps" "$work/corpus"

report() {
  tee -a "$summary" "$out/report.md"
}

sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq clang lld libjpeg-turbo8-dev python3-pil python3-numpy cmake ninja-build libpng-dev libgif-dev libjpeg-dev > "$out/apt.log" 2>&1
perf=
if sudo apt-get install -y -qq "linux-tools-$(uname -r)" linux-tools-common >> "$out/apt.log" 2>&1; then
  sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0 > /dev/null
  perf=perf
fi
{
  echo "### JPEG decode split, $(uname -m), $(nproc) CPUs"
  echo
  lscpu | grep -E "Model name|Vendor ID|MHz" | sed 's/^/    /' || true
  echo
  clang --version | head -n 1
  echo
} | report

"$sandbox/tools/prepare.sh" > "$out/prepare.log" 2>&1
host=$(uname -sm | tr ' ' -)
export WASI_SDK=$sandbox/generated/wasi-sdk-$(sed -n 1p "$sandbox/tools/wasi-sdk.txt")-$host
export WASM2C=$sandbox/generated/wasm2c-$(grep '"wabt' "$sandbox/tools/sources.json" | sha256sum | cut -c1-16)-$host/out/wasm2c
mkdir -p "$work/variants/base"
cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$work/variants/base/"

patch_tree() {
  local name=$1
  shift
  if [ "$name" = huff64 ]; then
    git -C "$mozjpeg/mozjpeg" apply "$@" "$here/patches/$name.patch"
  else
    git -C "$repo" apply "$@" "$here/patches/$name.patch"
  fi
}

variant() {
  local name=$1 dir=$work/variants/$1
  mkdir -p "$dir"
  patch_tree "$name"
  if "$sandbox/tools/generate.sh" > "$dir/generate.log" 2>&1; then
    cp "$sandbox/generated/image-wasm.c" "$sandbox/generated/image-wasm.h" "$dir/"
  else
    echo "variant $name: the module was not generated" | report
    tail -n 30 "$dir/generate.log"
  fi
  patch_tree "$name" -R
}

for name in no-ports no-simd huff64 eighths; do
  variant "$name"
done

build_split() {
  local name=$1 dir=$2 opt=$3
  [ -e "$dir/image-wasm.c" ] || return 0
  clang "$opt" -g -ffp-contract=off -DWASM_RT_STACK_DEPTH_COUNT=1 -DWASM_RT_MAX_CALL_STACK_DEPTH=128 -pthread \
    -I "$dir" -I "$sandbox" -I "$sandbox/wabt/wasm2c" -I "$sandbox/wabt/third_party/simde" \
    "$here/split.c" "$sandbox/host.c" "$sandbox/module.c" "$sandbox/aeabi.c" "$sandbox/wabt/wasm2c/wasm-rt-mem-impl.c" -lm \
    -o "$work/bin/split-$name" > "$work/bin/split-$name.log" 2>&1 || { echo "split-$name: not built"; tail -n 30 "$work/bin/split-$name.log"; }
}

build_split base "$work/variants/base" -O2 &
build_split base-O3 "$work/variants/base" -O3 &
build_split no-ports "$work/variants/no-ports" -O2 &
build_split no-simd "$work/variants/no-simd" -O2 &
wait
build_split huff64 "$work/variants/huff64" -O2 &
build_split eighths "$work/variants/eighths" -O2 &

library_sources() {
  local file
  for file in $(tr -d '\r' < "$sandbox/module/mozjpeg.txt"); do
    echo "$sandbox/$file"
  done
  ls "$mozjpeg"/wrapper/j*.c
}

build_native() {
  local name=$1 flags=$2 objects=$work/obj-$1 source
  shift 2
  mkdir -p "$objects"
  for source in $(library_sources) "$@"; do
    clang -O2 -g $flags -DNO_GETENV -DNO_PUTENV -I "$mozjpeg" -I "$mozjpeg/mozjpeg" -c "$source" -o "$objects/$(basename "$source").o" \
      >> "$objects.log" 2>&1 || { echo "native-$name: $source not built"; tail -n 20 "$objects.log"; return 0; }
  done
  ar rcs "$work/lib-$name.a" "$objects"/*.o
  clang -O2 -g -I "$mozjpeg" -I "$mozjpeg/mozjpeg" "$here/native.c" "$work/lib-$name.a" -o "$work/bin/native-$name" >> "$objects.log" 2>&1 ||
    { echo "native-$name: not linked"; tail -n 20 "$objects.log"; }
}

mkdir -p "$work/shim"
printf '#define SIMDE_ENABLE_NATIVE_ALIASES\n#include <simde/wasm/simd128.h>\n' > "$work/shim/wasm_simd128.h"
neon=$mozjpeg/mozjpeg/simd/arm
build_native neon "-DNEON_INTRINSICS" "$neon/aarch64/jsimd.c" "$neon/aarch64/jchuff-neon.c" "$neon"/jccolor-neon.c "$neon"/jcgray-neon.c \
  "$neon"/jcphuff-neon.c "$neon"/jcsample-neon.c "$neon"/jdcolor-neon.c "$neon"/jdmerge-neon.c "$neon"/jdsample-neon.c "$neon"/jfdctfst-neon.c \
  "$neon"/jfdctint-neon.c "$neon"/jidctfst-neon.c "$neon"/jidctint-neon.c "$neon"/jidctred-neon.c "$neon"/jquanti-neon.c &
build_native ports "-I $work/shim -I $sandbox/wabt/third_party/simde" "$sandbox/module/jsimd.c" "$sandbox"/module/j*-wasm.c &
wait
clang -O2 -g "$here/native.c" -ljpeg -o "$work/bin/native-system" > "$work/bin/native-system.log" 2>&1 || { echo "native-system: not built"; cat "$work/bin/native-system.log"; }
ls -la "$work/bin" | report

python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$here/photos.tsv" "$work/corpus" > "$out/fetch.log" 2>&1 || { echo "the photos were not fetched" | report; tail -n 20 "$out/fetch.log"; }
python3 -I "$here/images.py" "$work/corpus" "$work/pictures" "$sandbox/compact-icc-profiles/profiles/AdobeCompat-v4.icc" | report
pictures=$work/pictures

box_of() {
  case "$1" in
    *-1600) echo "1600 1200" ;;
    *-4032) echo "2016 1512" ;;
  esac
}

scale_of() {
  case "$1" in
    *-1600) echo "1 1" ;;
    *-4032) echo "1 2" ;;
  esac
}

eighths_of() {
  case "$1" in
    *-1600) echo "1000 750" ;;
    *-4032) echo "1008 756" ;;
  esac
}

names=(synthetic-1600 harbour-1600 chamois-1600 gorge-1600 synthetic-4032 harbour-4032 chamois-4032 gorge-4032)

{
  echo
  echo "#### The module's calls, ms, median of $rounds rounds after 3 warm-up rounds, in the box of the chat row"
  echo
  echo "| Build | Picture | Frame | Open | Start | Next | Close | Total | Total, 90th percentile |"
  echo "|---|---|---|---|---|---|---|---|---|"
} | report
run_split() {
  local build=$1 name=$2 file=$3 width=$4 height=$5 dump=${6:-}
  [ -x "$work/bin/split-$build" ] || return 0
  "$work/bin/split-$build" "$name" "$file" "$width" "$height" "$rounds" $dump | sed "s/^SPLIT | /| $build | /" | report ||
    echo "| $build | $name | failed | | | | | | |" | report
}
for build in base base-O3 no-ports no-simd huff64; do
  run_split "$build" tiny "$pictures/tiny.png" 1 1
  for name in "${names[@]}" harbour-adobe-1600; do
    run_split "$build" "$name" "$pictures/$name.jpg" $(box_of "$name") $([ "$build" = base ] && echo "$work/dumps/today-$name.rgba")
  done
done

{
  echo
  echo "#### Native libjpeg-turbo decodes at master's inSampleSize, ms, median of $rounds rounds"
  echo
  echo "| Build | Picture | Frame | Decode | Decode, 90th percentile |"
  echo "|---|---|---|---|---|"
} | report
for build in system neon ports; do
  [ -x "$work/bin/native-$build" ] || continue
  for name in "${names[@]}"; do
    "$work/bin/native-$build" "$name" "$pictures/$name.jpg" $(scale_of "$name") "$rounds" $([ "$build" = system ] && echo "$work/dumps/master-$name.rgba") |
      sed "s/^NATIVE | /| $build | /" | report || echo "| $build | $name | failed | | |" | report
  done
done
for name in "${names[@]}"; do
  "$work/bin/native-system" "$name" "$pictures/$name.jpg" 1 1 3 "$work/dumps/full-$name.rgba" > /dev/null
done

wait
{
  echo
  echo "#### DCT eighths: the module's calls, ms, median of $rounds rounds, shown at 910 px wide (scripts/ci/picture-quality.py, preview)"
  echo
  echo "| Build | Picture | Frame | Open | Start | Next | Close | Total | Total, 90th percentile |"
  echo "|---|---|---|---|---|---|---|---|---|"
} | report
for name in "${names[@]}"; do
  run_split eighths "$name" "$pictures/$name.jpg" 910 683 "$work/dumps/resized-$name.rgba"
  run_split eighths "$name" "$pictures/$name.jpg" $(eighths_of "$name") "$work/dumps/eighths-$name.rgba"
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
      sudo perf report -i "$work/perf.data" --no-children --sort dso,sym --stdio --percent-limit 0.4 2> /dev/null | grep -v '^#' | grep -v '^$' |
        sed 's/0x5F/_/g' | head -n 45
      echo '```'
    } | report
  }
  for name in synthetic-1600 harbour-1600 synthetic-4032 harbour-4032 harbour-adobe-1600; do
    profile "module, $name" "$work/bin/split-base" "$name" "$pictures/$name.jpg" $(box_of "$name") 200
  done
  for name in synthetic-1600 harbour-1600 harbour-4032; do
    profile "native system libjpeg-turbo, $name" "$work/bin/native-system" "$name" "$pictures/$name.jpg" $(scale_of "$name") 200
    [ -x "$work/bin/native-ports" ] && profile "native, the module's SIMD ports through simde, $name" "$work/bin/native-ports" "$name" "$pictures/$name.jpg" $(scale_of "$name") 200
  done
  for name in harbour-1600 harbour-4032; do
    profile "module eighths, $name at 910 px" "$work/bin/split-eighths" "$name" "$pictures/$name.jpg" 910 683 200
  done
else
  echo "perf is not installable" | report
fi

quality=$work/ssimulacra2
git clone --quiet --depth 1 --branch v0.11.1 https://github.com/libjxl/libjxl "$quality/libjxl"
git -C "$quality/libjxl" submodule update --init --quiet third_party/brotli third_party/highway third_party/skcms
cmake -S "$quality/libjxl" -B "$quality/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF \
  -DJPEGXL_ENABLE_DEVTOOLS=ON -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF -DJPEGXL_ENABLE_MANPAGES=OFF \
  -DJPEGXL_ENABLE_SJPEG=OFF -DJPEGXL_ENABLE_JPEGLI=OFF -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_DOXYGEN=OFF > "$out/libjxl.log" 2>&1
cmake --build "$quality/build" --target ssimulacra2 >> "$out/libjxl.log" 2>&1
{
  echo
  echo "#### SSIMULACRA 2 against the source decoded at full size and resized by Lanczos to the shown size; the GPU's scaling as bilinear sampling without mipmaps"
  echo
  python3 -I "$here/quality.py" "$quality/build/tools/ssimulacra2" "$work/dumps" "$out/quality" || echo "the quality was not scored"
} | report
for variant in "$work"/variants/*/; do
  grep -E "objects|memory accesses" "$variant/generate.log" 2> /dev/null | sed "s|^|$(basename "$variant"): |" || true
done | report
