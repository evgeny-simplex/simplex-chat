#!/bin/bash

set -euo pipefail

src=scripts/ci/i386-stat.c
out=$(mktemp -d)

sizes() {
  local cc=$1 nm=$2
  shift 2
  for flags in "" -D_FILE_OFFSET_BITS=64; do
    "$cc" "$@" ${flags:+"$flags"} -c -o "$out/stat.o" "$src"
    echo "$cc $* $flags"
    "$nm" -S -t d "$out/stat.o" | grep -E 'stat_bytes|fstatat'
  done
}

case ${1:-} in
  ndk)
    bin=$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin
    sizes "$bin/clang" "$bin/llvm-nm" --target=armv7a-linux-androideabi26
    ;;
  glibc)
    for prefix in "" aarch64-linux-gnu- arm-linux-gnueabihf-; do
      sizes "${prefix}gcc" "${prefix}nm"
    done
    ;;
  musl)
    sizes musl-gcc nm
    ;;
  headers)
    for header in $(find "$(ghc --print-libdir)" -name ghcautoconf.h); do
      echo "$header"
      grep -nE '_FILE_OFFSET_BITS|_LARGE_FILES|_TIME_BITS' "$header" || echo "no large file definitions"
    done
    gcc -c -o "$out/gcc.o" "$src"
    echo "gcc"
    nm -S -t d "$out/gcc.o" | grep -E 'stat_bytes|fstatat'
    ghc -c -optc-DWITH_RTS -o "$out/rts.o" "$src"
    echo "ghc with Rts.h"
    nm -S -t d "$out/rts.o" | grep -E 'stat_bytes|fstatat'
    ;;
  boot)
    ghc-pkg --global latest directory
    ghc -outputdir "$out" -o "$out/stat" scripts/ci/i386-stat.hs
    "$out/stat"
    find "$(ghc --print-libdir)" -name 'libHSdirectory-*.a' -exec nm -A {} + | grep fstatat
    ;;
  plan)
    cabal exec --enable-tests "--ghc-options=$GHC_OPTIONS" -- ghc -outputdir "$out" -o "$out/stat" scripts/ci/i386-stat.hs
    "$out/stat"
    grep -oE '"type":"[a-z-]+","id":"directory-[^"]+"' dist-newstyle/cache/plan.json | sort -u
    for id in $(grep -oE '"id":"directory-[^"]+"' dist-newstyle/cache/plan.json | cut -d '"' -f 4 | sort -u); do
      for lib in "$CABAL_DIR/store/ghc-$GHC_VERSION/$id/lib/libHS$id.a" $(find dist-newstyle -name "libHS$id.a"); do
        if [ -f "$lib" ]; then
          echo "$lib"
          nm -A "$lib" | grep fstatat
        fi
      done
    done
    ;;
  *)
    echo "usage: $0 ndk|glibc|musl|headers|boot|plan" >&2
    exit 1
    ;;
esac
