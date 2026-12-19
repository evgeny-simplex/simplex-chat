#!/bin/bash

# Runs ScrollBenchTest of android/src/androidTest for the branch's app and master's, alternating, in one emulator,
# and writes its tables to the given file and to the job summary.
# Usage: scripts/ci/android/scroll-bench.sh <report file> <branch app> <branch tests> <master app> <master tests>

set -euo pipefail

report=$1
log=$report.log
: > "$log"
lines=$(mktemp)

run() {
  local output
  output=$(adb shell am instrument -w -e class chat.simplex.app.ScrollBenchTest "$@" chat.simplex.app.test/androidx.test.runner.AndroidJUnitRunner)
  echo "$output" >> "$log"
  grep -q "^OK (1 test)" <<< "$output" || echo "case $* failed, see the log" >&2
  sed -n 's/^.*SCROLL //p' <<< "$output" >> "$lines"
}

measure() {
  local app=$1 tests=$2 variant=$3
  adb uninstall chat.simplex.app > /dev/null 2>&1 || true
  adb uninstall chat.simplex.app.test > /dev/null 2>&1 || true
  adb install -r -t "$app"
  adb install -r -t "$tests"
  run -e case prepare
  run -e case scroll -e variant "$variant"
}

for pass in 1 2; do
  measure "$2" "$3" "branch-$pass"
  measure "$4" "$5" "master-$pass"
done

{
  echo "## Scrolling a chat of 200 rows: the branch against master, in one emulator"
  echo
  echo "Down and back up, 3 rounds at 1500 dp/s, twice per app, alternating."
  echo "A time ends at the end of the frame that first draws the image,"
  echo "and starts at the row's first composition, or at the end of the frame that first draws the row."
  echo
  echo "| Shown | App | Appearances | From composition: median, ms | p95, ms | Max, ms | On screen | From on screen: median, ms | p95, ms | Max, ms | Never shown on screen |"
  echo "|---|---|---|---|---|---|---|---|---|---|---|"
  sed -n 's/^ROWS //p' "$lines"
  echo
  echo "| App | Frames | Seconds | Median frame, ms | p95 frame, ms | Max frame, ms | Median step, ms | p95 step, ms | Max step, ms | Janky frames | Metrics dropped | Peak RSS, MB | RSS at end, MB |"
  echo "|---|---|---|---|---|---|---|---|---|---|---|---|---|"
  sed -n 's/^FRAMES //p' "$lines"
} > "$report"

cat "$report"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$report" >> "$GITHUB_STEP_SUMMARY"
fi
