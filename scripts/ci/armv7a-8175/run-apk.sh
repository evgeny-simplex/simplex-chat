#!/bin/bash

# Installs one APK in the running emulator, starts it from its launcher and, 60 s later, saves the logcat since the
# start, the app's process, its focused window, its database files and a screenshot; then uninstalls it.
# Usage: scripts/ci/armv7a-8175/run-apk.sh <apk> <package> <out dir>
# A failed step is recorded in the output and does not stop the script.

set -uo pipefail

apk=$1
package=$2
out=$3
mkdir -p "$out"

echo "== $package from $apk"
sha256sum "$apk" | tee "$out/apk.sha256"
adb install -r -t "$apk" 2>&1 | tee "$out/install.txt"
adb shell dumpsys package "$package" | grep -E 'versionName|primaryCpuAbi|nativeLibraryRootDir' | tee "$out/package.txt"

adb logcat -c
date -u +%FT%TZ | tee "$out/started-at.txt"
adb shell monkey -p "$package" -c android.intent.category.LAUNCHER 1 2>&1 | tee "$out/start.txt"
sleep 60

echo "== after 60 s"
adb shell pidof "$package" 2>&1 | tee "$out/pid.txt"
adb shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp' | tee "$out/window.txt"
# without a window the emulator composes the screen on the host, where the guest's screencap can't read it
mkdir -p "$out/screenshot"
adb emu screenrecord screenshot "$out/screenshot" > /dev/null
sleep 5
ls -la "$out/screenshot"
adb logcat -d -v threadtime > "$out/logcat.txt"
adb shell run-as "$package" find . -maxdepth 2 -name '*.db' 2>&1 | tee "$out/database-files.txt"

echo "== load and crash lines"
grep -E 'UnsatisfiedLinkError|dlopen|cannot locate symbol|FATAL EXCEPTION|AndroidRuntime|Fatal signal|SIMPLEX|libsimplex|libsupport|libapp-lib' "$out/logcat.txt" | head -n 300 | tee "$out/load-lines.txt"

adb uninstall "$package" 2>&1 | tee "$out/uninstall.txt"
exit 0
