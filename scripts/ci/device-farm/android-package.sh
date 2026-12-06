#!/bin/bash

set -euo pipefail

core=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)
package=$out/package
libs=$(mktemp -d)
mkdir -p "$package"
tar -C "$libs" -xzf "$core"
ls -la "$libs"

"$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/armv7a-linux-androideabi26-clang" -O2 \
  -o "$package/animation-memory" scripts/ci/desktop-linux/animation-memory.c -L"$libs" -lsimplex -lsupport \
  -Wl,--allow-shlib-undefined -Wl,-rpath,/data/local/tmp/animation-memory
file "$package/animation-memory"
cp "$libs"/*.so scripts/ci/device-farm/animation-memory-run.sh "$package/"

convert -size 1920x1920 "xc:rgb(230,120,20)" "xc:rgb(20,120,230)" -set delay 10 -loop 0 "$package/small-file.gif"
for i in 1 2 3 4 5 6 7 8; do
  convert -size 1920x1920 -seed "$i" xc:gray +noise Random "$libs/noise-$i.png"
done
convert -delay 10 -loop 0 "$libs"/noise-*.png "$package/large-file.gif"
sha256sum "$package"/*.gif
echo '{"name": "animation-memory", "version": "1.0.0"}' > "$package/package.json"
ls -la "$package"

tar -C "$out" -czf "$out/animation-memory-1.0.0.tgz" package
(cd "$out" && zip -q animation-memory.zip animation-memory-1.0.0.tgz)
ls -la "$out"
