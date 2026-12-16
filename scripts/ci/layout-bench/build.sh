#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
YOGA_321=042f5013152eb81c1552dec945b88f7b95ca350f
YOGA_MAIN=b38f93241eed496eeceeec049f4f9da6c4b86a86
TAFFY=d0ab9cf7344d702d2d24774d31e5237bde989c14
VERSIONS=(3.2.1 main)

commit() {
  case $1 in
    3.2.1) echo "$YOGA_321" ;;
    main) echo "$YOGA_MAIN" ;;
  esac
}

checkout() {
  mkdir -p "$1"
  git -C "$1" init -q
  git -C "$1" fetch -q --depth 1 "$2" "$3"
  git -C "$1" checkout -q FETCH_HEAD
  echo "$2 $(git -C "$1" rev-parse HEAD)"
}

replay_reads_undefined() {
  local f=$1/benchmark/Benchmark.cpp
  perl -pi -e 's/= layoutInputs\["(available-(?:width|height))"\];/= layoutInputs["$1"].is_null() ? YGUndefined : layoutInputs["$1"].get<float>();/' "$f"
  grep -n 'layoutInputs\["available' "$f"
  test "$(grep -c 'is_null() ? YGUndefined' "$f")" = 2
}

sources() {
  local v
  for v in "${VERSIONS[@]}"; do
    checkout "$1/yoga-$v" https://github.com/react/yoga.git "$(commit "$v")"
    replay_reads_undefined "$1/yoga-$v"
  done
  cp -R "$1/yoga-main" "$1/yoga-main-cache64"
  perl -pi -e 's/MaxCachedMeasurements = 8;/MaxCachedMeasurements = 64;/' "$1/yoga-main-cache64/yoga/node/LayoutResults.h"
  grep -n 'MaxCachedMeasurements = 64;' "$1/yoga-main-cache64/yoga/node/LayoutResults.h"
  checkout "$1/taffy" https://github.com/DioxusLabs/taffy.git "$TAFFY"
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

yoga() {
  local src=$1 build=$2 v=$3
  shift 3
  configure "$here/yoga" "$build/yoga-$v" -DYOGA_DIR="$(native "$src/yoga-$v")" -DYOGA_NAME="yoga-$v" "$@"
}

box() {
  local build=$1
  shift
  configure "$here/box-constraints" "$build/box-constraints" "$@"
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

host() {
  local src=$1 build=$2 bin=$3 v
  mkdir -p "$bin"
  for v in "${VERSIONS[@]}" main-cache64; do
    yoga "$src" "$build" "$v"
    cp "$(found "$build/yoga-$v" "$(exe yoga-bench)")" "$bin/$(exe "yoga-$v-bench")"
    cp "$(found "$build/yoga-$v" "$(exe yoga-replay)")" "$bin/$(exe "yoga-$v-replay")"
  done
  local variant features
  for variant in full flex; do
    features=$([ "$variant" = flex ] && echo --no-default-features || true)
    cargo build --release $features --manifest-path "$(native "$here/taffy/Cargo.toml")" --target-dir "$(native "$build/taffy-$variant")"
  done
  cp "$build/taffy-full/release/$(exe taffy-bench)" "$bin/$(exe taffy-0.16.1-bench)"
  cp "$build/taffy-flex/release/$(exe taffy-bench)" "$bin/$(exe taffy-0.16.1-flex-bench)"
  box "$build"
  cp "$(found "$build/box-constraints" "$(exe box-constraints-bench)")" "$bin/$(exe box-constraints-bench)"
  ls -l "$bin"
}

armhf() {
  local src=$1 build=$2 bin=$3 v variant features
  local flags="-mthumb -mfpu=neon"
  local cross=(-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=arm
    -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
    -DCMAKE_C_COMPILER_TARGET=armv7a-linux-gnueabihf -DCMAKE_CXX_COMPILER_TARGET=armv7a-linux-gnueabihf
    -DCMAKE_C_FLAGS="$flags" -DCMAKE_CXX_FLAGS="$flags" -DCMAKE_EXE_LINKER_FLAGS="-static -fuse-ld=lld")
  mkdir -p "$bin"
  clang --version
  for v in "${VERSIONS[@]}"; do
    yoga "$src" "$build" "$v" "${cross[@]}"
    cp "$build/yoga-$v/yoga-bench" "$bin/yoga-$v-bench"
    cp "$build/yoga-$v/yoga-replay" "$bin/yoga-$v-replay"
  done
  box "$build" "${cross[@]}"
  cp "$build/box-constraints/box-constraints-bench" "$bin/box-constraints-bench"
  rustup target add armv7-unknown-linux-gnueabihf
  for variant in full flex; do
    features=$([ "$variant" = flex ] && echo --no-default-features || true)
    CARGO_TARGET_ARMV7_UNKNOWN_LINUX_GNUEABIHF_LINKER=arm-linux-gnueabihf-gcc RUSTFLAGS="-C target-feature=+crt-static" \
      cargo build --release $features --manifest-path "$here/taffy/Cargo.toml" --target-dir "$build/taffy-$variant" --target armv7-unknown-linux-gnueabihf
  done
  cp "$build/taffy-full/armv7-unknown-linux-gnueabihf/release/taffy-bench" "$bin/taffy-0.16.1-bench"
  cp "$build/taffy-flex/armv7-unknown-linux-gnueabihf/release/taffy-bench" "$bin/taffy-0.16.1-flex-bench"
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
  local src=$1 build=$2 bin=$3 v
  mkdir -p "$bin"
  cat "$ANDROID_NDK_LATEST_HOME/source.properties"
  for v in "${VERSIONS[@]}"; do
    android_cmake yoga "$src" "$build" "$v" -DLB_TOOLS=OFF
    cp "$build/yoga-$v/yoga-bench" "$bin/yoga-$v-bench"
  done
  android_cmake box "$build"
  cp "$build/box-constraints/box-constraints-bench" "$bin/box-constraints-bench"
  rustup target add armv7-linux-androideabi
  CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER=$(ndk_clang) \
    cargo build --release --manifest-path "$here/taffy/Cargo.toml" --target-dir "$build/taffy" --target armv7-linux-androideabi
  cp "$build/taffy/armv7-linux-androideabi/release/taffy-bench" "$bin/taffy-0.16.1-bench"
  file "$bin"/*
}

measure() {
  local strip=$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip
  "$strip" --strip-all -o "$3" "$2"
  printf '"%s": {"bytes": %d, "gzip": %d}' "$1" "$(wc -c < "$3")" "$(gzip -9 -c "$3" | wc -c)"
}

sizes() {
  local src=$1 build=$2 out=$3 v opt variant entries=()
  mkdir -p "$build/stripped"
  for variant in speed size; do
    opt=$([ "$variant" = speed ] && echo -O2 || echo -Os)
    for v in "${VERSIONS[@]}"; do
      android_cmake yoga "$src" "$build/$variant" "$v" -DLB_TOOLS=OFF -DLB_PROBES=ON -DLB_OPT="$opt"
      entries+=("$(measure "yoga-$v.$variant" "$build/$variant/yoga-$v/libyoga-probe.so" "$build/stripped/yoga-$v.$variant.so")")
    done
    android_cmake box "$build/$variant" -DLB_PROBES=ON -DLB_OPT="$opt"
    entries+=("$(measure "box-constraints.$variant" "$build/$variant/box-constraints/libbox-constraints-probe.so" "$build/stripped/box-constraints.$variant.so")")
    entries+=("$(measure "stub.$variant" "$build/$variant/yoga-main/libstub-probe.so" "$build/stripped/stub.$variant.so")")
  done
  rustup target add armv7-linux-androideabi
  local profile name features
  for variant in speed size; do
    profile=$([ "$variant" = size ] && echo release-size || echo release)
    for name in taffy-0.16.1 taffy-0.16.1-flex taffy-0.16.1-flex-grid; do
      case $name in
        taffy-0.16.1) features="" ;;
        taffy-0.16.1-flex) features="--no-default-features" ;;
        taffy-0.16.1-flex-grid) features="--no-default-features --features grid" ;;
      esac
      CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER=$(ndk_clang) \
        cargo build --profile "$profile" $features --manifest-path "$here/taffy-probe/Cargo.toml" \
        --target-dir "$build/$name" --target armv7-linux-androideabi
      entries+=("$(measure "$name.$variant" "$build/$name/armv7-linux-androideabi/$profile/libtaffy_probe.so" "$build/stripped/$name.$variant.so")")
    done
  done
  (IFS=,; echo "{${entries[*]}}") > "$out"
  cat "$out"
  file "$build/stripped"/*
}

harness() {
  local src=$1 out=$2 entries="{}" f id median
  (cd "$src/taffy/benches" && cargo bench --bench flexbox --features yoga,yoga-super-deep,small -- 'super deep/(Taffy main /|Yoga /50)')
  while IFS= read -r -d '' f; do
    id=$(jq -r .full_id "$f")
    median=$(jq .median.point_estimate "$(dirname "$f")/estimates.json")
    entries=$(jq -c --arg id "$id" --argjson median "$median" '. + {($id): $median}' <<< "$entries")
  done < <(find "$src/taffy" -path '*/criterion/*/new/benchmark.json' -print0)
  echo "$entries" > "$out"
  cat "$out"
}

case "${1:-}" in
  sources) sources "$(unix "$2")" ;;
  harness) harness "$2" "$3" ;;
  host) host "$(unix "$2")" "$(unix "$3")" "$(unix "$4")" ;;
  armhf) armhf "$2" "$3" "$4" ;;
  android) android "$2" "$3" "$4" ;;
  sizes) sizes "$2" "$3" "$4" ;;
  *)
    echo "usage: $0 sources <dir> | host|armhf|android <sources> <build dir> <bin dir> | sizes <sources> <build dir> <sizes.json>"
    exit 1
    ;;
esac
