#!/bin/bash

set -euo pipefail

mkdir -p "$1"
sdk=$(cd "$1" && pwd)
repo=https://dl.google.com/android/repository
api=30

install() {
  local dest=$1 url=$2 sha1=$3 zip
  zip=$sdk/downloads/$(basename "$url")
  mkdir -p "$sdk/downloads" "$dest"
  curl --proto '=https' --tlsv1.2 -sSfL --retry 3 -o "$zip" "$url"
  echo "$sha1  $zip" | sha1sum -c
  sha256sum "$zip"
  unzip -q "$zip" -d "$dest"
  rm "$zip"
}

install "$sdk" "$repo/emulator-linux_x64-16428233.zip" cd7362ea55dfb86a418958138dc396e74165dd01
install "$sdk" "$repo/platform-tools_r37.0.1-linux.zip" 477254aa5f903c15cf51001717bdf347fb6b53e0
install "$sdk/system-images/android-$api/google_apis" "$repo/sys-img/google_apis/x86_64-${api}_r16.zip" 6ae21030eaadc041078444d3798e4b399f3e787d
grep -E '^(ro.build.version.sdk|ro.product.cpu.abilist|ro.dalvik.vm.native.bridge|ro.enable.native.bridge.exec)' "$sdk/system-images/android-$api/google_apis/x86_64/build.prop" || true

avd_home=$sdk/avd
mkdir -p "$avd_home/ci.avd"
cat > "$avd_home/ci.ini" << EOF
avd.ini.encoding=UTF-8
path=$avd_home/ci.avd
target=android-$api
EOF
cat > "$avd_home/ci.avd/config.ini" << EOF
avd.ini.encoding=UTF-8
AvdId=ci
abi.type=x86_64
hw.cpu.arch=x86_64
hw.cpu.ncore=4
hw.ramSize=4096
disk.dataPartition.size=6G
hw.lcd.width=1080
hw.lcd.height=2400
hw.lcd.density=420
hw.keyboard=yes
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader_indirect
image.sysdir.1=system-images/android-$api/google_apis/x86_64/
tag.id=google_apis
PlayStore.enabled=false
EOF

export ANDROID_SDK_ROOT=$sdk ANDROID_HOME=$sdk ANDROID_AVD_HOME=$avd_home PATH=$sdk/emulator:$sdk/platform-tools:$PATH
scripts/ci/android/emulator.sh start "$2"
{
  echo "ANDROID_SDK_ROOT=$sdk"
  echo "ANDROID_HOME=$sdk"
  echo "ANDROID_AVD_HOME=$avd_home"
} >> "$GITHUB_ENV"
echo "$sdk/platform-tools" >> "$GITHUB_PATH"
