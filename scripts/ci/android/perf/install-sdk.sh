#!/bin/bash

# Installs the pinned emulator, platform-tools and a Google APIs x86_64 system image, each checked against the SHA-1 its
# repository manifest lists and the SHA-256 recorded when it was pinned, and creates the AVD "perf" with the device's
# RAM, cores and screen. The image of API 30 translates armeabi-v7a and arm64-v8a code, that of API 34 arm64-v8a only
# (scripts/ci/armv7a-8175/install-sdk.sh on ep/8175-armv7a-emu).
# Usage: scripts/ci/android/perf/install-sdk.sh <sdk dir> <30|34> <ram MB> <cores> <width>x<height> <density>
# Puts ANDROID_SDK_ROOT, ANDROID_HOME and ANDROID_AVD_HOME in GITHUB_ENV and the emulator and adb on GITHUB_PATH.

set -euo pipefail

api=$2
ram=$3
cores=$4
width=${5%x*}
height=${5#*x}
density=$6
case "$api" in
  34) image=(x86_64-34_r14.zip e0f6c9a0691aa27bd597d0deb1bcfdc943ac8ca7 783a40134baf4f3012d4464fbe1571b1612a0dbd2e7a44d14bd8328923443833) ;;
  30) image=(x86_64-30_r16.zip 6ae21030eaadc041078444d3798e4b399f3e787d daae27654be74ae83a484daea4db2c0c77b4f4ad661a645bd5f36d96ce03e4d5) ;;
  *)
    echo "error: the system image is of API 34 or 30, not \"$api\""
    exit 1
    ;;
esac
mkdir -p "$1"
sdk=$(cd "$1" && pwd)
repo=https://dl.google.com/android/repository

install() {
  local dest=$1 url=$2 sha1=$3 sha256=$4 zip
  zip=$sdk/downloads/$(basename "$url")
  mkdir -p "$sdk/downloads"
  curl --proto '=https' --tlsv1.2 -sSfL --retry 3 -o "$zip" "$url"
  echo "$sha1  $zip" | sha1sum -c
  echo "$sha256  $zip" | sha256sum -c
  mkdir -p "$dest"
  unzip -q "$zip" -d "$dest"
  rm "$zip"
}

# emulator 37.2.12 and platform-tools 37.0.1, the stable channel on 2026-10-19
install "$sdk" "$repo/emulator-linux_x64-16428233.zip" \
  cd7362ea55dfb86a418958138dc396e74165dd01 b08fc43d8608d2955f607f1b287beb525041e730086bdca3af152accac3af9c1
install "$sdk" "$repo/platform-tools_r37.0.1-linux.zip" \
  477254aa5f903c15cf51001717bdf347fb6b53e0 d230f13842f60f782a8645f9c813f8f845bf36089ea7289f28c48f17979313f1
install "$sdk/system-images/android-$api/google_apis" "$repo/sys-img/google_apis/${image[0]}" "${image[1]}" "${image[2]}"

avd_home=$sdk/avd
mkdir -p "$avd_home/perf.avd"
cat > "$avd_home/perf.ini" << EOF
avd.ini.encoding=UTF-8
path=$avd_home/perf.avd
target=android-$api
EOF
cat > "$avd_home/perf.avd/config.ini" << EOF
avd.ini.encoding=UTF-8
AvdId=perf
abi.type=x86_64
hw.cpu.arch=x86_64
hw.cpu.ncore=$cores
hw.ramSize=$ram
disk.dataPartition.size=16G
hw.lcd.width=$width
hw.lcd.height=$height
hw.lcd.density=$density
hw.keyboard=yes
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader_indirect
image.sysdir.1=system-images/android-$api/google_apis/x86_64/
tag.id=google_apis
PlayStore.enabled=false
EOF
cat "$avd_home/perf.avd/config.ini"

if LD_LIBRARY_PATH=$(find "$sdk/emulator/lib64" -type d | paste -sd :) ldd "$sdk/emulator/qemu/linux-x86_64/qemu-system-x86_64" | grep 'not found'; then
  echo "error: the emulator needs these libraries"
  exit 1
fi
"$sdk/emulator/emulator" -version | head -n 1
"$sdk/platform-tools/adb" version | head -n 2
grep -E '^(ro.build.version.sdk|ro.product.cpu.abilist|ro.system.product.cpu.abilist|ro.build.type|ro.debuggable)=' "$sdk/system-images/android-$api/google_apis/x86_64/build.prop" || true

if [ -n "${GITHUB_ENV:-}" ]; then
  {
    echo "ANDROID_SDK_ROOT=$sdk"
    echo "ANDROID_HOME=$sdk"
    echo "ANDROID_AVD_HOME=$avd_home"
  } >> "$GITHUB_ENV"
  echo "$sdk/emulator" >> "$GITHUB_PATH"
  echo "$sdk/platform-tools" >> "$GITHUB_PATH"
fi
