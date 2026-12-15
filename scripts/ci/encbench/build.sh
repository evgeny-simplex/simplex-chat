#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
target=${1:-}
if [ $# -ne 3 ] || { [ "$target" != android ] && [ "$target" != linux ]; }; then
  echo "usage: scripts/ci/encbench/build.sh android|linux <work dir> <out dir>" >&2
  exit 2
fi
mkdir -p "$2" "$3"
work=$(cd "$2" && pwd)
out=$(cd "$3" && pwd)
jobs=$(nproc)

fetch() {
  local url=$1 sha=$2 file
  file=$work/$(basename "$url")
  curl -fsSL --retry 3 -o "$file" "$url"
  echo "$sha  $file" | sha256sum -c -
  tar -xzf "$file" -C "$work"
}

fetch https://download.libsodium.org/libsodium/releases/libsodium-1.0.20.tar.gz ebb65ef6ca439333c2bb41a0c1990587288da07f6c7fd07cb3a18cc18d30ce19
fetch https://github.com/openssl/openssl/releases/download/openssl-3.0.15/openssl-3.0.15.tar.gz 23c666d0edf20f14249b3d8f0368acaee9ab585b09e1de82107c66e1f3ec9533
fetch https://hackage.haskell.org/package/crypton-0.34/crypton-0.34.tar.gz 4444846924ca55615fce104913a5a68675a180cfeadc350ab2b124fba1bc1ed6

if [ "$target" = android ]; then
  export ANDROID_NDK_ROOT=${ANDROID_NDK_LATEST_HOME:?the NDK of the runner}
  bin=$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin
  export PATH=$bin:$PATH
  cc=$bin/armv7a-linux-androideabi26-clang
  host=arm-linux-androideabi
  ar=$bin/llvm-ar
  ranlib=$bin/llvm-ranlib
  openssl_config=(android-arm -D__ANDROID_API__=26)
  libs=()
else
  cc=arm-linux-gnueabihf-gcc
  host=arm-linux-gnueabihf
  ar=arm-linux-gnueabihf-ar
  ranlib=arm-linux-gnueabihf-ranlib
  openssl_config=(linux-armv4 --cross-compile-prefix=arm-linux-gnueabihf-)
  libs=(-lpthread)
fi
cflags=(-O2 -march=armv7-a -mfpu=neon)
"$cc" --version | head -n 1

(
  cd "$work/libsodium-1.0.20"
  ./configure --host="$host" --prefix="$work/sodium" --disable-shared --enable-static \
    CC="$cc" AR="$ar" RANLIB="$ranlib" CFLAGS="${cflags[*]}" > "$work/sodium-configure.log"
  grep -iE "arm crypto|neon" "$work/sodium-configure.log" || true
  make -j"$jobs" install > /dev/null
)

(
  cd "$work/openssl-3.0.15"
  ./Configure "${openssl_config[@]}" no-shared no-tests no-dso no-engine
  make -j"$jobs" build_generated > /dev/null
  make -j"$jobs" libcrypto.a > /dev/null
)

cbits=$work/crypton-0.34/cbits
crypton=()
for source in crypton_aes.c aes/generic.c aes/gf.c crypton_salsa.c crypton_xsalsa.c crypton_poly1305.c; do
  object=$work/crypton-$(basename "$source" .c).o
  "$cc" "${cflags[@]}" -std=gnu99 -I"$cbits" -I"$cbits/include32" -c "$cbits/$source" -o "$object"
  crypton+=("$object")
done

"$cc" "${cflags[@]}" -Wall -static -I"$cbits" -I"$cbits/include32" -I"$work/sodium/include" -I"$work/openssl-3.0.15/include" \
  "$here/encbench.c" "${crypton[@]}" "$work/sodium/lib/libsodium.a" "$work/openssl-3.0.15/libcrypto.a" "${libs[@]}" -o "$out/encbench"
if [ "$target" = android ]; then
  "$cc" "${cflags[@]}" -Wall -fPIE -pie -I"$cbits" -I"$cbits/include32" "$here/corebench.c" -ldl -o "$out/corebench"
fi
file "$out"/*
