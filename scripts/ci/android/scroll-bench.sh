#!/bin/bash

# Runs ScrollBenchTest of android/src/androidTest for the branch's app, master's and #8538's of 19 Dec, alternating,
# in one emulator, and writes its tables and those of scroll-decodes.py to the given file and to the job summary,
# and its lines to <report file>.lines. The branch's app and its tests stay installed.
# Usage: scripts/ci/android/scroll-bench.sh <report file> <branch app> <branch tests> <master app> <master tests> <19 Dec app> <19 Dec tests>

set -euo pipefail

report=$1
log=$report.log
: > "$log"
lines=$report.lines
: > "$lines"

run() {
  local output
  output=$(adb shell am instrument -w -e class chat.simplex.app.ScrollBenchTest "$@" chat.simplex.app.test/androidx.test.runner.AndroidJUnitRunner)
  echo "$output" >> "$log"
  grep -q "^OK (1 test)" <<< "$output" || echo "case $* failed, see the log" >&2
  sed -n 's/^.*SCROLL //p' <<< "$output" >> "$lines"
}

install_apps() {
  adb uninstall chat.simplex.app > /dev/null 2>&1 || true
  adb uninstall chat.simplex.app.test > /dev/null 2>&1 || true
  adb install -r -t "$1"
  adb install -r -t "$2"
}

measure() {
  local app=$1 tests=$2 variant=$3
  install_apps "$app" "$tests"
  run -e case prepare
  run -e case scroll -e variant "$variant"
}

for pass in 1 2; do
  measure "$2" "$3" "media-$pass"
  measure "$6" "$7" "dec19-$pass"
  measure "$4" "$5" "master-$pass"
done
install_apps "$2" "$3"

{
  echo "## Scrolling a chat of 200 rows: items with media, #8538 of 19 Dec and master, in one emulator"
  echo
  echo "Down and back up, 3 rounds at 1500 dp/s, twice per app, alternating; debug builds, as the test APK drives only an app without R8."
  echo "media: items with the size the core measures, the file's for pictures and the preview's for links;"
  echo "dec19: #8538's app of 19 Dec (run 50451642740), measured on the Galaxy A34 that day; master: Dec 19 master."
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
  echo
  python3 "$(dirname "$0")/scroll-decodes.py" "$lines" || echo "scroll-decodes.py failed"
} > "$report"

cat "$report"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$report" >> "$GITHUB_STEP_SUMMARY"
fi
