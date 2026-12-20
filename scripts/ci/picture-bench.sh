#!/usr/bin/env bash

set -euo pipefail

prefix=("$@")

build() {
  ${prefix[@]+"${prefix[@]}"} "$@" < /dev/null
}

sizes() {
  echo "Sizes $1:"
  find dist-newstyle \( -path '*/cbits/media-sandbox/module.o' -o -name 'libHSsimplex-chat-*.a' \) -exec ls -l {} +
  find dist-newstyle -path '*/cbits/media-sandbox/module.o' -exec size {} +
}

if [ "${BENCH_QUALITY:-}" = true ] && [ -e scripts/ci/png-settings.txt ]; then
  quality=$RUNNER_TEMP/picture-quality
  python3 -I scripts/ci/picture-quality.py fetch scripts/ci/picture-quality.tsv "$quality/corpus"
  cp tests/fixtures/logo-large-rgba.png "$quality/corpus/fixture-logo-large-rgba.png"
  sudo apt-get install -y cmake ninja-build libpng-dev libgif-dev libjpeg-dev > /dev/null
  git clone --quiet --depth 1 --branch v0.11.1 https://github.com/libjxl/libjxl "$quality/libjxl"
  git -C "$quality/libjxl" submodule update --init --quiet third_party/brotli third_party/highway third_party/skcms
  cmake -S "$quality/libjxl" -B "$quality/libjxl-build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF \
    -DJPEGXL_ENABLE_DEVTOOLS=ON -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF -DJPEGXL_ENABLE_MANPAGES=OFF \
    -DJPEGXL_ENABLE_SJPEG=OFF -DJPEGXL_ENABLE_JPEGLI=OFF -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_DOXYGEN=OFF > /dev/null
  cmake --build "$quality/libjxl-build" --target ssimulacra2 > /dev/null
  python3 -m venv "$quality/venv"
  "$quality/venv/bin/pip" install --quiet pillow==11.0.0
  mode=--quality
  corpus=$quality/corpus
  while IFS='|' read -r label flags rounds scored; do
    [ -n "$label" ] || continue
    build rm -f cbits/media-sandbox/generated/inputs
    build env SANDBOX_PREPARE_FLAGS="$flags" cbits/media-sandbox/tools/prepare.sh
    build touch cbits/media-sandbox/module.c
    rm -rf "$quality/outputs"
    build env BENCH_OUTPUTS="image preview" BENCH_ROUNDS="$rounds" BENCH_SENDS=false cabal bench picture-bench --enable-tests "--benchmark-options=$mode $corpus $quality/outputs"
    python3 -I scripts/ci/png-bytes.py "$label" "$quality/outputs/outputs.tsv" | tee -a "$RUNNER_TEMP/png-bytes.tsv"
    if [ -n "$scored" ]; then
      echo "SCORES $label"
      "$quality/venv/bin/python" -I scripts/ci/picture-quality.py score "$quality/libjxl-build/tools/ssimulacra2" "$corpus" "$quality/outputs" 2>&1 > /dev/null | grep -E "^[a-z0-9-]+ \{" || true
    fi
    if [ "$mode" = --quality ]; then
      mkdir -p "$quality/png-corpus"
      for name in $(awk -F'\t' '$4 ~ /\.png$/ {print $1}' "$quality/outputs/outputs.tsv" | sort -u); do
        cp "$quality/corpus/$name".* "$quality/png-corpus/"
      done
      corpus=$quality/png-corpus
      mode=--quality-branch
    fi
  done < scripts/ci/png-settings.txt
  cat "$RUNNER_TEMP/png-bytes.tsv"
  exit 0
fi

if [ "${BENCH_QUALITY:-}" = true ]; then
  quality=$RUNNER_TEMP/picture-quality
  python3 -I scripts/ci/picture-quality.py fetch scripts/ci/picture-quality.tsv "$quality/corpus"
  build cbits/media-sandbox/tools/prepare.sh
  build cabal bench picture-bench --enable-tests "--benchmark-options=--quality $quality/corpus $quality/outputs"
  sudo apt-get install -y cmake ninja-build libpng-dev libgif-dev libjpeg-dev > /dev/null
  git clone --quiet --depth 1 --branch v0.11.1 https://github.com/libjxl/libjxl "$quality/libjxl"
  git -C "$quality/libjxl" submodule update --init --quiet third_party/brotli third_party/highway third_party/skcms
  cmake -S "$quality/libjxl" -B "$quality/libjxl-build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF \
    -DJPEGXL_ENABLE_DEVTOOLS=ON -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF -DJPEGXL_ENABLE_MANPAGES=OFF \
    -DJPEGXL_ENABLE_SJPEG=OFF -DJPEGXL_ENABLE_JPEGLI=OFF -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_DOXYGEN=OFF > /dev/null
  cmake --build "$quality/libjxl-build" --target ssimulacra2 > /dev/null
  python3 -m venv "$quality/venv"
  "$quality/venv/bin/pip" install --quiet pillow==11.0.0
  "$quality/venv/bin/python" -I scripts/ci/picture-quality.py score "$quality/libjxl-build/tools/ssimulacra2" "$quality/corpus" "$quality/outputs" > picture-quality.md
  cat picture-quality.md >> "$GITHUB_STEP_SUMMARY"
  exit 0
fi

build cbits/media-sandbox/tools/prepare.sh
build cabal bench picture-bench --enable-tests --benchmark-options=picture-bench.md
cat picture-bench.md >> "$GITHUB_STEP_SUMMARY"
if [ -n "${BENCH_CC:-}" ]; then
  sizes "before the C options"
  printf 'package simplex-chat\n    ghc-options:%s\n' "$(printf ' -optc%s' $BENCH_CC)" >> cabal.project.local
  build cbits/media-sandbox/tools/prepare.sh
  touch cbits/media-sandbox/module.c
  build cabal build lib:simplex-chat --enable-tests -v2 > bench-cc.log || { tail -n 60 bench-cc.log; exit 1; }
  grep -m1 -E -- "-optc-O.*cbits/media-sandbox/module\.c|cbits/media-sandbox/module\.c.*-optc-O" bench-cc.log | tr ' ' '\n' | grep -- "^-optc-O" || { echo "::error::no compile of module.c with the C options"; tail -n 60 bench-cc.log; exit 1; }
  sizes "with $BENCH_CC"
  build cabal bench picture-bench --enable-tests --benchmark-options=picture-bench.md
  { echo "#### C options: \`$BENCH_CC\`"; cat picture-bench.md; } >> "$GITHUB_STEP_SUMMARY"
fi
