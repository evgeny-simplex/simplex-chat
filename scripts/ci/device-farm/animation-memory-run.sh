#!/bin/bash

set -euo pipefail

package=$(cd "$1" && pwd)
remote=/data/local/tmp/animation-memory

for property in ro.product.model ro.build.version.release ro.build.version.sdk ro.product.cpu.abilist ro.product.cpu.abilist32 ro.dalvik.vm.native.bridge; do
  echo "$property: $(adb shell getprop "$property" | tr -d '\r')"
done
adb shell "grep -E 'MemTotal|MemAvailable' /proc/meminfo"
density=$(adb shell wm density | tr -d '\r' | awk '{density = $NF} END {print density}')
read -r width height < <(awk -v density="$density" 'BEGIN {scale = density / 160; printf "%d %d\n", int(500 * scale + 0.5), int(1165 * scale + 0.5)}')
echo "density $density, picture box ${width}x${height}"

adb shell rm -rf "$remote"
adb shell mkdir -p "$remote"
adb push "$package"/*.so "$package/animation-memory" "$package/small-file.gif" "$package/large-file.gif" "$remote" > /dev/null
adb shell chmod 755 "$remote/animation-memory"
adb shell file "$remote/animation-memory" || true
for gif in small-file large-file; do
  echo "animation $gif.gif, $(stat -c %s "$package/$gif.gif") bytes, box ${width}x${height}"
  adb shell "cd $remote && ./animation-memory $gif.gif $width $height 1 2 3 4 5; echo exit status \$?" 2>&1
done
adb shell rm -rf "$remote"
