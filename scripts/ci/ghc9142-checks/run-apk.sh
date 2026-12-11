#!/bin/bash

set -uo pipefail

apk=$1
package=$2
mkdir -p "$3"
out=$(cd "$3" && pwd)
here=$(cd "$(dirname "$0")" && pwd)

echo "== $package from $apk"
sha256sum "$apk" | tee "$out/apk.sha256"
adb install -r -t "$apk" 2>&1 | tee "$out/install.txt"
adb shell dumpsys package "$package" | grep -E 'versionName|primaryCpuAbi|nativeLibraryRootDir' | tee "$out/package.txt"

adb logcat -c
adb shell monkey -p "$package" -c android.intent.category.LAUNCHER 1 2>&1 | tee "$out/start.txt"
sleep 60

pid=$(adb shell pidof "$package" | tr -d '\r')
echo "pid: ${pid:-none}" | tee "$out/pid.txt"
adb shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp' | tee "$out/window.txt"
mkdir -p "$out/screenshot"
adb emu screenrecord screenshot "$out/screenshot" > /dev/null
sleep 5
adb logcat -d -v threadtime > "$out/logcat.txt"
grep -E 'UnsatisfiedLinkError|dlopen|cannot locate symbol|FATAL EXCEPTION|AndroidRuntime|Fatal signal|libsimplex|HandleNoExec' "$out/logcat.txt" | head -n 200 | tee "$out/load-lines.txt"

status=0
if [ -z "$pid" ]; then
  echo "error: $package is not running after 60 s"
  status=1
else
  adb shell run-as "$package" cat "/proc/$pid/maps" | tr -d '\r' > "$out/maps.txt"
  if [ ! -s "$out/maps.txt" ]; then
    adb root
    adb wait-for-device
    adb shell cat "/proc/$pid/maps" | tr -d '\r' > "$out/maps.txt"
  fi
  if [ -s "$out/maps.txt" ]; then
    python3 "$here/maps.py" "$out/maps.txt" | tee "$out/prot-none.txt"
  else
    echo "error: the mappings of process $pid cannot be read"
    status=1
  fi
fi

adb uninstall "$package" 2>&1 | tee "$out/uninstall.txt"
exit "$status"
