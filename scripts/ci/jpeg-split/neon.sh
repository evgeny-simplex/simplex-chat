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
mkdir -p "$out" "$work/bin" "$work/corpus"

report() {
  tee -a "$summary" "$out/report.md"
}

sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq clang python3-pil python3-numpy "linux-tools-$(uname -r)" linux-tools-common > "$out/apt.log" 2>&1
sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0 > /dev/null
{
  echo "### Native libjpeg-turbo with NEON, $(uname -m), $(nproc) CPUs"
  echo
  lscpu | grep -E "Model name" | sed 's/^/    /' || true
  echo
} | report

library_sources() {
  local file
  for file in $(tr -d '\r' < "$sandbox/module/mozjpeg.txt"); do
    echo "$sandbox/$file"
  done
  ls "$mozjpeg"/wrapper/j*.c
}

objects=$work/obj-neon
mkdir -p "$objects"
neon=$mozjpeg/mozjpeg/simd/arm
for source in $(library_sources) "$neon/aarch64/jsimd.c" "$neon/aarch64/jchuff-neon.c" "$neon"/jccolor-neon.c "$neon"/jcgray-neon.c "$neon"/jcphuff-neon.c \
  "$neon"/jcsample-neon.c "$neon"/jdcolor-neon.c "$neon"/jdmerge-neon.c "$neon"/jdsample-neon.c "$neon"/jfdctfst-neon.c "$neon"/jfdctint-neon.c \
  "$neon"/jidctfst-neon.c "$neon"/jidctint-neon.c "$neon"/jidctred-neon.c "$neon"/jquanti-neon.c; do
  clang -O2 -g -DNEON_INTRINSICS -DNO_GETENV -DNO_PUTENV -I "$mozjpeg" -I "$mozjpeg/mozjpeg" -c "$source" -o "$objects/$(basename "$source").o"
done
ar rcs "$work/lib-neon.a" "$objects"/*.o
clang -O2 -g -I "$mozjpeg" -I "$mozjpeg/mozjpeg" "$here/native.c" "$work/lib-neon.a" -o "$work/bin/native-neon"

python3 -I "$repo/scripts/ci/picture-quality.py" fetch "$here/photos.tsv" "$work/corpus" > "$out/fetch.log" 2>&1
python3 -I "$here/images.py" "$work/corpus" "$work/pictures" "$sandbox/compact-icc-profiles/profiles/AdobeCompat-v4.icc" > /dev/null
pictures=$work/pictures

{
  echo "#### Decodes by scale, ms, median of $rounds rounds"
  echo
  echo "| Build | Picture | Frame | Decode | Decode, 90th percentile |"
  echo "|---|---|---|---|---|"
} | report
for name in synthetic-1600 harbour-1600 gorge-1600; do
  for scale in "1 1" "5 8" "1 2"; do
    "$work/bin/native-neon" "$name" "$pictures/$name.jpg" $scale "$rounds" | sed "s/^NATIVE | /| neon $scale | /" | report
  done
done
for name in synthetic-4032 harbour-4032 gorge-4032; do
  for scale in "1 2" "1 4"; do
    "$work/bin/native-neon" "$name" "$pictures/$name.jpg" $scale "$rounds" | sed "s/^NATIVE | /| neon $scale | /" | report
  done
done

profile() {
  local label=$1
  shift
  sudo perf record -F 20000 -o "$work/perf.data" -- "$@" > /dev/null 2> "$work/perf-record.log"
  {
    echo
    echo "#### perf: $label, CPU time by symbol"
    echo
    echo '```'
    sudo perf report -i "$work/perf.data" --no-children --sort dso,sym --stdio --percent-limit 0.4 2> /dev/null | grep -v '^#' | grep -v '^$' | head -n 30
    echo '```'
  } | report
}
profile "native NEON, synthetic-1600 at 1/1" "$work/bin/native-neon" synthetic-1600 "$pictures/synthetic-1600.jpg" 1 1 300
profile "native NEON, harbour-1600 at 1/1" "$work/bin/native-neon" harbour-1600 "$pictures/harbour-1600.jpg" 1 1 300
profile "native NEON, harbour-4032 at 1/2" "$work/bin/native-neon" harbour-4032 "$pictures/harbour-4032.jpg" 1 2 100
profile "native NEON, harbour-1600 at 5/8" "$work/bin/native-neon" harbour-1600 "$pictures/harbour-1600.jpg" 5 8 300
profile "native NEON, harbour-4032 at 1/4" "$work/bin/native-neon" harbour-4032 "$pictures/harbour-4032.jpg" 1 4 100
