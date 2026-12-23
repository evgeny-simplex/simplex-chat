#!/bin/bash

set -euo pipefail

rows=$1
sudo apt-get update -qq > /dev/null
sudo apt-get install -y -qq python3-pil cmake ninja-build libpng-dev > "$rows/apt.log" 2>&1
quality=$rows/ssimulacra2
git clone --quiet --depth 1 --branch v0.11.1 https://github.com/libjxl/libjxl "$quality/libjxl"
git -C "$quality/libjxl" submodule update --init --quiet third_party/brotli third_party/highway third_party/skcms
cmake -S "$quality/libjxl" -B "$quality/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF \
  -DJPEGXL_ENABLE_DEVTOOLS=ON -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF -DJPEGXL_ENABLE_MANPAGES=OFF \
  -DJPEGXL_ENABLE_SJPEG=OFF -DJPEGXL_ENABLE_JPEGLI=OFF -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_DOXYGEN=OFF > "$rows/libjxl.log" 2>&1
cmake --build "$quality/build" --target ssimulacra2 >> "$rows/libjxl.log" 2>&1
{
  echo "### iOS rows in the simulator: screenshots scored by SSIMULACRA 2 against the photo's whole decode resized by Lanczos to the screenshot's size"
  echo
  echo "- today: the frame of today's module, the power-of-two DCT scale resized to the row in the module"
  echo "- remedy: D2 resized in the module when the cover is within 1.25 times the row"
  echo "- D2: the frame of this build's module, the DCT eighths covering the row, unresized"
  echo
  grep -h "ROWS |" "$rows/ios/rows.log" | sed -n '1p' | sed 's/^.*| scale /Screen scale: /'
  echo
  python3 -I scripts/ci/ios-sim/rows-score.py "$quality/build/tools/ssimulacra2" "$rows"
} | tee "$rows/report.md" >> "$GITHUB_STEP_SUMMARY"
cat "$rows/report.md"
