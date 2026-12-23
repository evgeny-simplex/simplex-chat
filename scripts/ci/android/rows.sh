#!/bin/bash

# Screenshots rows of 8 photos in the emulator, decoded in today's box and in D2's, and scores them with SSIMULACRA 2.
# The app and its test APK must be installed.
# Usage: scripts/ci/android/rows.sh <work directory>

set -euo pipefail

work=$1
out=$work/results
mkdir -p "$out" "$work/corpus" "$work/shots"
sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq python3-pil python3-numpy cmake ninja-build libpng-dev > "$out/apt.log" 2>&1
grep -P "^(set|jpeg)\t" scripts/ci/picture-quality.tsv | grep -P "^set|\t(harbour|chamois|gorge)\t" > "$work/jpeg.tsv"
python3 -I scripts/ci/picture-quality.py fetch "$work/jpeg.tsv" "$work/corpus" > "$out/fetch.log" 2>&1
python3 -I scripts/ci/android/rows.py pictures "$work/corpus" "$work/pictures"

adb shell run-as chat.simplex.app mkdir -p files/rows
for file in "$work/pictures"/*.jpg; do
  name=$(basename "$file")
  adb push "$file" "/data/local/tmp/$name" > /dev/null
  adb shell run-as chat.simplex.app cp "/data/local/tmp/$name" "files/rows/$name"
  adb shell rm "/data/local/tmp/$name"
done
adb shell am instrument -w -e class chat.simplex.app.PictureRowsTest chat.simplex.app.test/androidx.test.runner.AndroidJUnitRunner | tee "$out/instrument.txt"
for file in "$work/pictures"/*.jpg; do
  for variant in today d2; do
    shot="$(basename "$file" .jpg)-$variant.png"
    adb exec-out run-as chat.simplex.app cat "files/rows/$shot" > "$work/shots/$shot"
  done
done
adb shell wm size > "$out/screen.txt"
adb shell wm density >> "$out/screen.txt"

quality=$work/ssimulacra2
git clone --quiet --depth 1 --branch v0.11.1 https://github.com/libjxl/libjxl "$quality/libjxl"
git -C "$quality/libjxl" submodule update --init --quiet third_party/brotli third_party/highway third_party/skcms
cmake -S "$quality/libjxl" -B "$quality/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF \
  -DJPEGXL_ENABLE_DEVTOOLS=ON -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF -DJPEGXL_ENABLE_MANPAGES=OFF \
  -DJPEGXL_ENABLE_SJPEG=OFF -DJPEGXL_ENABLE_JPEGLI=OFF -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_DOXYGEN=OFF > "$out/libjxl.log" 2>&1
cmake --build "$quality/build" --target ssimulacra2 >> "$out/libjxl.log" 2>&1
{
  echo "### Android rows in the emulator: screenshots scored by SSIMULACRA 2 against the photo resized by Lanczos to the screenshot's size"
  echo
  sed 's/^/    /' "$out/screen.txt"
  echo
  python3 -I scripts/ci/android/rows.py score "$quality/build/tools/ssimulacra2" "$work/pictures" "$work/shots" "$out/scored"
} | tee "$out/report.md" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
cat "$out/report.md"
