#!/bin/bash

set -euo pipefail

src=scripts/ci/i386-stat.c
out=$(mktemp -d)

case ${1:-} in
  ndk)
    bin=$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin
    for flags in "" -D_FILE_OFFSET_BITS=64; do
      "$bin/clang" --target=armv7a-linux-androideabi26 ${flags:+"$flags"} -c -o "$out/ndk.o" "$src"
      echo "$ANDROID_NDK_LATEST_HOME armv7a-linux-androideabi26 $flags"
      "$bin/llvm-nm" -S -t d "$out/ndk.o" | grep -E 'stat_bytes|fstatat'
    done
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
  plan)
    cabal exec --enable-tests "--ghc-options=$GHC_OPTIONS" -- ghc -outputdir "$out" -o "$out/stat" scripts/ci/i386-stat.hs
    "$out/stat"
    for id in $(grep -oE '"id":"directory-[^"]+"' dist-newstyle/cache/plan.json | cut -d '"' -f 4 | sort -u); do
      lib=$CABAL_DIR/store/ghc-$GHC_VERSION/$id/lib/libHS$id.a
      if [ -f "$lib" ]; then
        echo "$id"
        nm -A "$lib" | grep fstatat
      fi
    done
    ;;
  *)
    echo "usage: $0 ndk|headers|plan" >&2
    exit 1
    ;;
esac
