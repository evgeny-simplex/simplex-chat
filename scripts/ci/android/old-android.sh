#!/bin/bash

# Runs debug APKs on older Android emulator images and saves logcat.
# Usage: old-android.sh sdk <sdk dir> <emulator url> <sha1> <platform-tools url> <sha1> <image url> <sha1> <api> <abi>
#        old-android.sh boot <sdk dir> <api> <abi> <accel> <boot secs> <log dir>
#        old-android.sh run <apk> <label> <log dir> [<abi>]

set -euo pipefail

get() {
  local dest=$1 url=$2 sha1=$3 zip
  zip=$(mktemp --suffix .zip 2> /dev/null || mktemp -t pkg).zip
  curl --proto '=https' --tlsv1.2 -sSfL --retry 3 -o "$zip" "$url"
  echo "$sha1  $zip" | shasum -a 1 -c
  mkdir -p "$dest"
  unzip -q "$zip" -d "$dest"
  rm "$zip"
}

sdk() {
  local sdk=$1 api=$8 abi=$9
  mkdir -p "$sdk"
  get "$sdk" "$2" "$3"
  get "$sdk" "$4" "$5"
  get "$sdk/system-images/android-$api/google_apis" "$6" "$7"
  mkdir -p "$sdk/avd/old.avd"
  printf 'avd.ini.encoding=UTF-8\npath=%s\ntarget=android-%s\n' "$sdk/avd/old.avd" "$api" > "$sdk/avd/old.ini"
  cat > "$sdk/avd/old.avd/config.ini" << EOF
avd.ini.encoding=UTF-8
AvdId=old
abi.type=$abi
hw.cpu.arch=$([ "$abi" = arm64-v8a ] && echo arm64 || echo x86_64)
hw.cpu.ncore=4
hw.ramSize=4096
disk.dataPartition.size=6G
hw.lcd.width=1080
hw.lcd.height=2400
hw.lcd.density=420
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader_indirect
image.sysdir.1=system-images/android-$api/google_apis/$abi/
tag.id=google_apis
PlayStore.enabled=false
EOF
  grep -E '^ro.(build.version.(sdk|release)|product.cpu.abilist)' "$sdk/system-images/android-$api/google_apis/$abi/build.prop" || true
}

boot() {
  local sdk=$1 accel=$4 secs=$5 log=$6/emulator.log deadline
  mkdir -p "$6"
  export ANDROID_SDK_ROOT=$sdk ANDROID_HOME=$sdk ANDROID_AVD_HOME=$sdk/avd
  "$sdk/emulator/emulator" -accel-check || true
  nohup "$sdk/emulator/emulator" -avd old -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics -gpu swiftshader_indirect \
    -accel "$accel" -memory 4096 -cores 4 < /dev/null > "$log" 2>&1 &
  deadline=$((SECONDS + secs))
  local next=$((SECONDS + 60))
  until [ "$("$sdk/platform-tools/adb" shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" = 1 ]; do
    if ! pgrep -f -- '-avd old' > /dev/null; then
      echo "error: the emulator exited after $SECONDS s"
      cat "$log"
      return 1
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "error: no boot in $secs s"
      tail -n 50 "$log"
      return 1
    fi
    if [ "$SECONDS" -ge "$next" ]; then
      echo "$SECONDS s: $("$sdk/platform-tools/adb" devices | sed -n 2p) boot animation: $("$sdk/platform-tools/adb" shell getprop init.svc.bootanim 2> /dev/null | tr -d '\r')"
      tail -n 3 "$log"
      next=$((SECONDS + 60))
    fi
    sleep 5
  done
  echo "booted after $SECONDS s"
  "$sdk/platform-tools/adb" shell getprop | grep -E 'ro.build.version.(sdk|release)|ro.product.cpu.abilist|native.bridge' || true
  "$sdk/platform-tools/adb" shell svc power stayon true || true
  "$sdk/platform-tools/adb" shell wm dismiss-keyguard || true
}

run() {
  local apk=$1 label=$2 dir=$3 abi=${4:-} adb pkg pid
  adb=${ADB:-adb}
  mkdir -p "$dir"
  if [ -n "$abi" ]; then "$adb" install -r -t --abi "$abi" "$apk"; else "$adb" install -r -t "$apk"; fi
  pkg=$("$adb" shell pm list packages | tr -d '\r' | sed -n 's/^package://p' | grep '^chat\.simplex' | head -n 1)
  echo "package $pkg"
  "$adb" shell dumpsys package "$pkg" | grep -E 'primaryCpuAbi|versionName' || true
  "$adb" logcat -c || true
  "$adb" shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1
  sleep 90
  pid=$("$adb" shell pidof "$pkg" | tr -d '\r' || true)
  echo "$label: process ${pid:-not running} after 90 s"
  "$adb" exec-out screencap -p > "$dir/$label.png" || true
  "$adb" logcat -d > "$dir/$label-logcat.txt" || true
  "$adb" logcat -d -b crash > "$dir/$label-crash.txt" || true
  echo "== crash buffer"
  cat "$dir/$label-crash.txt"
  echo "== app and linker lines"
  grep -E "FATAL|AndroidRuntime|UnsatisfiedLinkError|CANNOT LINK|cannot locate|libsimplex|DEBUG  :|SIGSEGV|SIGILL|SIGABRT|SimplexApp|SIMPLEX" "$dir/$label-logcat.txt" | head -n 200 || true
  "$adb" uninstall "$pkg" || true
}

cmd=$1
shift
"$cmd" "$@"
