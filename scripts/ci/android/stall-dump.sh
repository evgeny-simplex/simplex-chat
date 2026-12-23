#!/bin/bash

# Diagnosis: runs the rows test of PictureSandboxTest, then the deadline-signal storm in a new process. When the storm
# reports a stall, it saves the native backtraces of the app's threads (debuggerd -b) and prints them.
# Usage: scripts/ci/android/stall-dump.sh <instrumentation runner> <output dir>

set -uo pipefail

runner=$1
out=$2
test=chat.simplex.app.PictureSandboxTest
rows="$out/picture-rows.txt"
storm="$out/picture-storm.txt"
dump="$out/stall-dump.txt"

adb shell am instrument -w -e class "$test#deadlineSignalsOfRows" "$runner" | tee "$rows"
: > "$storm"
(
  for _ in $(seq 1 200); do
    if grep -q "stall:" "$storm"; then
      sleep 2
      for pid in $(adb shell pidof chat.simplex.app.debug chat.simplex.app); do
        echo "== debuggerd -b $pid" >> "$dump"
        adb shell debuggerd -b "$pid" >> "$dump" 2>&1
      done
      break
    fi
    if grep -q "^OK (\|^Tests run\|INSTRUMENTATION_FAILED\|Process crashed" "$storm"; then
      break
    fi
    sleep 5
  done
) &
watcher=$!
adb shell am instrument -w -e class "$test#decodesCompleteWhileTheirWorkersReceiveTheDeadlineSignalFromElsewhere" "$runner" | tee "$storm"
wait "$watcher"
if [ -s "$dump" ]; then
  cat "$dump"
fi
grep -q "^OK (" "$storm"
