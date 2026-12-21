#!/bin/bash

# Runs ScrollBenchTest of android/src/androidTest for the branch's app, #8538's head's and master's, alternating, in one emulator,
# and writes its tables to the given file and to the job summary.
# Usage: scripts/ci/android/scroll-bench.sh <report file> <branch app> <branch tests> <base app> <base tests> <master app> <master tests>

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

drop_caches() {
  adb shell "su 0 sh -c 'sync; echo 3 > /proc/sys/vm/drop_caches'" > /dev/null 2>&1 || echo "the page cache was not dropped" >&2
}

measure() {
  local app=$1 tests=$2 variant=$3
  adb uninstall chat.simplex.app > /dev/null 2>&1 || true
  adb uninstall chat.simplex.app.test > /dev/null 2>&1 || true
  adb install -r -t "$app"
  adb install -r -t "$tests"
  run -e case prepare
  if [[ $variant == *cold* ]]; then
    drop_caches
  fi
  run -e case scroll -e variant "$variant"
}

for pass in 1 2; do
  measure "$2" "$3" "media-$pass"
  measure "$4" "$5" "base-$pass"
  measure "$6" "$7" "master-$pass"
  measure "$2" "$3" "media-cold-$pass"
  measure "$4" "$5" "base-cold-$pass"
  measure "$6" "$7" "master-cold-$pass"
done

{
  echo "## Scrolling a chat of 200 rows: items with media, #8538's head 6f30152929 and master, in one emulator"
  echo
  echo "Down and back up, 3 rounds at 1500 dp/s, twice per app, alternating; debug builds, as the test APK drives only an app without R8."
  echo "media: items with the size the core measures, the file's for pictures and the preview's for links; base: #8538's head; master: Dec 19 master."
  echo "A cold variant drops the page cache after the chat's files are written."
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
  echo "Size reads in a box of 0 x 0, of files and of previews' data URIs:"
  echo
  echo "| App | Source | Reads | On the main thread | First, ms | Median, ms | p95, ms | Max, ms | Read ahead, ms |"
  echo "|---|---|---|---|---|---|---|---|---|"
  sed -n 's/^READS //p' "$lines"
} > "$report"

cat "$report"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$report" >> "$GITHUB_STEP_SUMMARY"
fi
