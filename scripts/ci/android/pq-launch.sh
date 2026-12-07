#!/bin/bash

# Starts the app, which sends /debug pq 100 at launch, waits for the response in logcat, saves it to
# <out dir>/debug-pq.json with the logcat, and stops the app. The app is installed when it is missing.
# Usage: pq-launch.sh <apk> <out dir> <seconds to wait>

set -euo pipefail

apk=$1
out=$2
wait=$3
package=chat.simplex.app.debug
mkdir -p "$out"

finish() {
  adb logcat -d > "$out/logcat.txt" || true
  adb shell am force-stop "$package" || true
}
trap finish EXIT

echo "device: $(adb shell getprop ro.product.model | tr -d '\r'), Android $(adb shell getprop ro.build.version.release | tr -d '\r'), ABIs $(adb shell getprop ro.product.cpu.abilist | tr -d '\r')"
if adb shell pm path "$package" | grep -q '^package:'; then
  echo "installed already"
else
  started=$SECONDS
  adb install -t -g "$apk"
  echo "installed in $((SECONDS - started)) s"
fi
adb shell dumpsys package "$package" | grep -E 'primaryCpuAbi|versionName'
activity=$(adb shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$package" | tr -d '\r' | tail -n 1)
adb logcat -c
started=$SECONDS
adb shell am start -W -n "$activity"
until adb logcat -d -s SIMPLEX:W | grep -q 'debugPQ response'; do
  if ! adb shell pidof "$package" > /dev/null; then
    echo "error: the app is not running"
    adb logcat -d | grep -E 'FATAL EXCEPTION|AndroidRuntime|Fatal signal|UnsatisfiedLinkError|SIMPLEX' | tail -n 40
    exit 1
  fi
  if [ $((SECONDS - started)) -ge "$wait" ]; then
    echo "error: no response in $wait s"
    exit 1
  fi
  sleep 2
done
echo "response $((SECONDS - started)) s after the start"
adb logcat -d -s SIMPLEX:W | grep -m 1 -o 'debugPQ response .*' | sed 's/^debugPQ response //' > "$out/debug-pq.json"
cat "$out/debug-pq.json"
grep -q '"type":"debugPQ"' "$out/debug-pq.json"
