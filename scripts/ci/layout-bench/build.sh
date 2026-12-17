#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
YOGA_MAIN=b38f93241eed496eeceeec049f4f9da6c4b86a86
AMOEBA=9b1aacd47cdcea5d5af1bf2a960f3ab3be8ffaec
KIWI=898d5cf9aa1b3a2ffa9019feaa6f51c25feacd56
ENGINES=" $(tr -d '\r' < "$here/engines.txt" | tr '\n' ' ') "

wanted() {
  case "$ENGINES" in
    *" $1 "*) return 0 ;;
    *) return 1 ;;
  esac
}

checkout() {
  mkdir -p "$1"
  git -C "$1" init -q
  git -C "$1" fetch -q --depth 1 "$2" "$3"
  git -C "$1" checkout -q FETCH_HEAD
  echo "$2 $(git -C "$1" rev-parse HEAD)"
}

sources() {
  checkout "$1/yoga-main-cache64" https://github.com/react/yoga.git "$YOGA_MAIN"
  perl -pi -e 's/MaxCachedMeasurements = 8;/MaxCachedMeasurements = 64;/' "$1/yoga-main-cache64/yoga/node/LayoutResults.h"
  grep -n 'MaxCachedMeasurements = 64;' "$1/yoga-main-cache64/yoga/node/LayoutResults.h"
  checkout "$1/amoeba" https://github.com/starwing/amoeba.git "$AMOEBA"
  checkout "$1/kiwi" https://github.com/nucleic/kiwi.git "$KIWI"
}

windows() {
  case "$(uname -s)" in
    MINGW* | MSYS* | CYGWIN*) return 0 ;;
    *) return 1 ;;
  esac
}

exe() {
  if windows; then
    echo "$1.exe"
  else
    echo "$1"
  fi
}

native() {
  if windows; then
    cygpath -m "$1"
  else
    echo "$1"
  fi
}

unix() {
  if windows; then
    cygpath -u "$1"
  else
    echo "$1"
  fi
}

configure() {
  local source=$1 build=$2
  shift 2
  cmake -S "$(native "$source")" -B "$(native "$build")" -DCMAKE_BUILD_TYPE=Release "$@"
  cmake --build "$(native "$build")" --config Release --parallel
}

found() {
  local f
  f=$(find "$1" -name "$2" -type f | head -n 1)
  if [ -z "$f" ]; then
    echo "error: $2 not built under $1" >&2
    return 1
  fi
  echo "$f"
}

f1() {
  local src=$1 build=$2
  shift 2
  configure "$here/f1" "$build/f1" -DAMOEBA_DIR="$(native "$src/amoeba")" -DKIWI_DIR="$(native "$src/kiwi")" "$@"
}

f3() {
  local src=$1 build=$2
  shift 2
  configure "$here/f3" "$build/f3" -DYOGA_DIR="$(native "$src/yoga-main-cache64")" -DKIWI_DIR="$(native "$src/kiwi")" -DF1_DIR="$(native "$here/f1")" "$@"
}

box() {
  local build=$1
  shift
  configure "$here/box-constraints" "$build/box-constraints" "$@"
}

host() {
  local src=$1 build=$2 bin=$3 failed=""
  mkdir -p "$bin"
  if wanted f1 || wanted f1-kiwi || wanted f1-yoga || wanted f1-css; then
    (f1 "$src" "$build" && cp "$(found "$build/f1" "$(exe f1-bench)")" "$bin/$(exe f1-bench)" \
      && cp "$(found "$build/f1" "$(exe f1-kiwi-bench)")" "$bin/$(exe f1-kiwi-bench)" \
      && cp "$(found "$build/f1" "$(exe f1-yoga-bench)")" "$bin/$(exe f1-yoga-bench)" \
      && cp "$(found "$build/f1" "$(exe f1-css-bench)")" "$bin/$(exe f1-css-bench)" \
      && find "$build/f1" -maxdepth 2 -type f -name "$(exe 'f1-css-*-bench')" -exec cp {} "$bin/" \;) || failed="$failed f1"
  fi
  if wanted f3; then
    (f3 "$src" "$build" && cp "$(found "$build/f3" "$(exe f3-bench)")" "$bin/$(exe f3-bench)" \
      && cp "$(found "$build/f3" "$(exe f3-none-bench)")" "$bin/$(exe f3-none-bench)") || failed="$failed f3"
  fi
  if wanted f2; then
    (RUSTFLAGS="$(windows && echo "-C link-arg=/STACK:8388608")" \
      cargo build --release --manifest-path "$(native "$here/f2/Cargo.toml")" --target-dir "$(native "$build/f2")" \
      && cp "$build/f2/release/$(exe f2-bench)" "$bin/$(exe f2-bench)") || failed="$failed f2"
  fi
  if wanted box-constraints; then
    (box "$build" && cp "$(found "$build/box-constraints" "$(exe box-constraints-bench)")" "$bin/$(exe box-constraints-bench)") || failed="$failed box-constraints"
  fi
  ls -l "$bin"
  if [ -n "$failed" ]; then
    echo "::error::builds failed:$failed"
  fi
}

armhf() {
  local src=$1 build=$2 bin=$3
  local flags="-mthumb -mfpu=neon"
  local cross=(-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=arm
    -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
    -DCMAKE_C_COMPILER_TARGET=armv7a-linux-gnueabihf -DCMAKE_CXX_COMPILER_TARGET=armv7a-linux-gnueabihf
    -DCMAKE_C_FLAGS="$flags" -DCMAKE_CXX_FLAGS="$flags" -DCMAKE_EXE_LINKER_FLAGS="-static -fuse-ld=lld")
  mkdir -p "$bin"
  clang --version
  f1 "$src" "$build" "${cross[@]}"
  cp "$build/f1/f1-bench" "$build/f1/f1-kiwi-bench" "$build/f1/f1-yoga-bench" "$build/f1/f1-css-bench" "$build"/f1/f1-css-*-bench "$bin/"
  if wanted f3; then
    f3 "$src" "$build" "${cross[@]}"
    cp "$build/f3/f3-bench" "$build/f3/f3-none-bench" "$bin/"
  fi
  box "$build" "${cross[@]}"
  cp "$build/box-constraints/box-constraints-bench" "$bin/box-constraints-bench"
  if wanted f2; then
    rustup target add armv7-unknown-linux-gnueabihf
    CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER=arm-linux-gnueabihf-gcc RUSTFLAGS="-C target-feature=+crt-static" \
      cargo build --release --manifest-path "$here/f2/Cargo.toml" --target-dir "$build/f2" --target armv7-unknown-linux-gnueabihf
    cp "$build/f2/armv7-unknown-linux-gnueabihf/release/f2-bench" "$bin/f2-bench"
  fi
  arm-linux-gnueabihf-gcc -O2 -static -o "$bin/probe32" "$here/probe32.c"
  file "$bin"/*
}

ndk_clang() {
  echo "$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/armv7a-linux-androideabi26-clang"
}

android_cmake() {
  "$@" -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_LATEST_HOME/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI=armeabi-v7a -DANDROID_PLATFORM=android-26 -DANDROID_STL=c++_static
}

android() {
  local src=$1 build=$2 bin=$3
  mkdir -p "$bin"
  cat "$ANDROID_NDK_LATEST_HOME/source.properties"
  android_cmake f1 "$src" "$build"
  cp "$build/f1/f1-bench" "$build/f1/f1-kiwi-bench" "$build/f1/f1-yoga-bench" "$build/f1/f1-css-bench" "$bin/"
  if wanted f3; then
    android_cmake f3 "$src" "$build"
    cp "$build/f3/f3-bench" "$build/f3/f3-none-bench" "$bin/"
  fi
  android_cmake box "$build"
  cp "$build/box-constraints/box-constraints-bench" "$bin/box-constraints-bench"
  if wanted f2; then
    rustup target add armv7-linux-androideabi
    CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER=$(ndk_clang) \
      cargo build --release --manifest-path "$here/f2/Cargo.toml" --target-dir "$build/f2" --target armv7-linux-androideabi
    cp "$build/f2/armv7-linux-androideabi/release/f2-bench" "$bin/f2-bench"
  fi
  file "$bin"/*
}

measure() {
  local strip=$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip
  "$strip" --strip-all -o "$3" "$2"
  printf '"%s": {"bytes": %d, "gzip": %d}' "$1" "$(wc -c < "$3")" "$(gzip -9 -c "$3" | wc -c)"
}

sizes() {
  local src=$1 build=$2 out=$3 opt variant entries=()
  mkdir -p "$build/stripped"
  for variant in speed size; do
    opt=$([ "$variant" = speed ] && echo -O2 || echo -Os)
    android_cmake f1 "$src" "$build/$variant" -DLB_PROBES=ON -DLB_OPT="$opt"
    entries+=("$(measure "f1.$variant" "$build/$variant/f1/libf1-probe.so" "$build/stripped/f1.$variant.so")")
    entries+=("$(measure "f1-kiwi.$variant" "$build/$variant/f1/libf1-kiwi-probe.so" "$build/stripped/f1-kiwi.$variant.so")")
    if wanted f3; then
      android_cmake f3 "$src" "$build/$variant" -DLB_PROBES=ON -DLB_OPT="$opt"
      entries+=("$(measure "f3.$variant" "$build/$variant/f3/libf3-probe.so" "$build/stripped/f3.$variant.so")")
    fi
    android_cmake box "$build/$variant" -DLB_PROBES=ON -DLB_OPT="$opt"
    entries+=("$(measure "box-constraints.$variant" "$build/$variant/box-constraints/libbox-constraints-probe.so" "$build/stripped/box-constraints.$variant.so")")
    entries+=("$(measure "stub.$variant" "$build/$variant/f1/libstub-probe.so" "$build/stripped/stub.$variant.so")")
  done
  if wanted f2; then
    rustup target add armv7-linux-androideabi
    local profile
    for variant in speed size; do
      profile=$([ "$variant" = size ] && echo release-size || echo release)
      CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER=$(ndk_clang) \
        cargo build --profile "$profile" --manifest-path "$here/f2/Cargo.toml" --lib \
        --target-dir "$build/f2" --target armv7-linux-androideabi
      entries+=("$(measure "f2.$variant" "$build/f2/armv7-linux-androideabi/$profile/libf2.so" "$build/stripped/f2.$variant.so")")
    done
  fi
  (IFS=,; echo "{${entries[*]}}") > "$out"
  cat "$out"
  file "$build/stripped"/*
}

case "${1:-}" in
  sources) sources "$(unix "$2")" ;;
  host) host "$(unix "$2")" "$(unix "$3")" "$(unix "$4")" ;;
  armhf) armhf "$2" "$3" "$4" ;;
  android) android "$2" "$3" "$4" ;;
  sizes) sizes "$2" "$3" "$4" ;;
  *)
    echo "usage: $0 sources <dir> | host|armhf|android <sources> <build dir> <bin dir> | sizes <sources> <build dir> <sizes.json>"
    exit 1
    ;;
esac
