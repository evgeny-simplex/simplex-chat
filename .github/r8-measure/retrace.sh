#!/bin/bash

set -euo pipefail

dir=$RUNNER_TEMP/r8
out=$RUNNER_TEMP/retrace
here=$(cd "$(dirname "$0")" && pwd)
package=chat.simplex.app
prefs=/data/data/$package/shared_prefs
mkdir -p "$out/map"
gunzip -c "$dir/simplex-android-foss-mapping.txt.gz" > "$out/map/mapping.txt"
sha256sum "$out/map/mapping.txt"
ls "$RUNNER_SDK/cmdline-tools"
retrace=$(find "$RUNNER_SDK/cmdline-tools" -path '*/bin/retrace' | sort -V | tail -n 1)
echo "retrace: $retrace"
cat "$(dirname "$(dirname "$retrace")")/source.properties" || true

scripts/ci/android/smoke-test.sh "$dir/simplex.apk" "$out/smoke" onboarding

pid=$(adb shell pidof "$package" | tr -d '\r')
adb shell kill -3 "$pid"
sleep 10
adb shell ls -l /data/anr
trace=$(adb shell ls -t /data/anr | head -n 1 | tr -d '\r')
adb shell cat "/data/anr/$trace" > "$out/threads.txt"
echo "frames: $(grep -c '^  at ' "$out/threads.txt")"
"$retrace" "$out/map/mapping.txt" "$out/threads.txt" > "$out/threads-retraced.txt"
echo "::group::threads with frames of the app, as dumped"
python3 "$here/blocks.py" "$out/threads.txt" "CoreKt" 3
echo "::endgroup::"
echo "::group::the same threads retraced"
python3 "$here/blocks.py" "$out/threads-retraced.txt" "at chat.simplex" 6
echo "::endgroup::"
echo "::group::main thread, as dumped and retraced"
python3 "$here/blocks.py" "$out/threads.txt" "android.app.ActivityThread.main" 1
python3 "$here/blocks.py" "$out/threads-retraced.txt" "android.app.ActivityThread.main" 1
echo "::endgroup::"

adb shell am force-stop "$package"
printf '%s\n' "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>" '<map>' \
  '    <string name="SIMPLEX_SERVICE_STATE">BOGUS</string>' '</map>' > "$out/service-prefs.xml"
file=$prefs/chat.simplex.app.SIMPLEX_SERVICE_PREFS.xml
adb shell "cat > $file && chown \$(stat -c %u:%g /data/data/$package) $file && restorecon -F $file" < "$out/service-prefs.xml"
adb shell cat "$file"
adb logcat -c
adb shell "am broadcast -f 32 -n '$package/.SimplexService\$AutoRestartReceiver'"
sleep 30
adb logcat -d -v threadtime > "$out/worker.log"
"$retrace" "$out/map/mapping.txt" "$out/worker.log" > "$out/worker-retraced.log"
echo "::group::the worker's exception, as logged"
grep -n -B 2 -A 25 'IllegalArgumentException' "$out/worker.log" | head -n 60 || true
echo "::endgroup::"
echo "::group::the worker's exception, retraced"
grep -n -B 2 -A 40 'IllegalArgumentException' "$out/worker-retraced.log" | head -n 90 || true
echo "::endgroup::"
grep -c 'IllegalArgumentException' "$out/worker.log"
