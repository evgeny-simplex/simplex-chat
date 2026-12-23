#!/bin/bash

# Runs the smoke test attempts times, each in a new simulator. When a step fails, it records the app's threads
# (sample, lldb), its log, its accessibility tree and screenshots before the simulator is deleted.
# Usage: scripts/ci/ios-freeze/loop.sh <path to SimpleX.app> <output dir> <attempts> [cases]

set -euo pipefail

app=$1
out=$2
attempts=$3
cases=${4:-}
smoke=$(dirname "$0")/../ios-sim/smoke-test.sh
ui=$(dirname "$0")/../ios-sim/ui
deadline=$((SECONDS + ${LOOP_SECONDS:-16200}))
passed=0
failed=0
mkdir -p "$out"
printf 'attempt\tresult\tstarted\tended\tsimulator\tfailed step\n' > "$out/summary.tsv"

run_for() {
  perl -e 'alarm shift; exec @ARGV' "$@"
}

stamp() {
  while IFS= read -r line; do
    printf '%s %s\n' "$(date -u +%H:%M:%S)" "$line"
  done
}

app_pid() {
  local pid
  pid=$(pgrep -f "Devices/$1/data/Containers/Bundle/Application/.*/SimpleX.app/SimpleX" | head -n 1 || true)
  if [ -z "$pid" ]; then
    pid=$(xcrun simctl spawn "$1" launchctl list 2> /dev/null | awk '/UIKitApplication:chat\.simplex\.app\[/ {print $1}' | head -n 1 || true)
  fi
  echo "$pid"
}

capture() {
  local dir=$1 udid=$2 pid
  mkdir -p "$dir"
  pid=$(app_pid "$udid")
  echo "$(date -u +%H:%M:%S) app pid: ${pid:-none}" | tee "$dir/pid.txt"
  xcrun simctl io "$udid" screenshot "$dir/screen-1.png" || true
  if [ -n "$pid" ]; then
    ps -o pid,stat,%cpu,rss,etime,command -p "$pid" | tee -a "$dir/pid.txt" || true
    sample "$pid" 10 -file "$dir/sample-1.txt" || true
    run_for 180 lldb --batch -p "$pid" -o 'thread list' -o 'thread backtrace all' -o 'detach' > "$dir/lldb-bt-all.txt" 2>&1 || true
  fi
  SIM_UDID=$udid run_for 120 "$ui" tree > "$dir/tree.txt" 2>&1 || true
  xcrun simctl spawn "$udid" log show --last 15m --debug --info --style compact --predicate 'process == "SimpleX"' > "$dir/log-show.txt" 2>&1 || true
  sleep 30
  xcrun simctl io "$udid" screenshot "$dir/screen-2.png" || true
  if [ -n "$pid" ]; then
    echo "$(date -u +%H:%M:%S) after 30 s" >> "$dir/pid.txt"
    ps -o pid,stat,%cpu,rss,etime,command -p "$pid" >> "$dir/pid.txt" 2>&1 || true
    sample "$pid" 5 -file "$dir/sample-2.txt" || true
  fi
  SIM_UDID=$udid run_for 120 "$ui" tree > "$dir/tree-2.txt" 2>&1 || true
  find ~/Library/Logs/DiagnosticReports -name 'SimpleX*' -newer "$app" -exec cp {} "$dir/" \; 2> /dev/null || true
}

for i in $(seq 1 "$attempts"); do
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "time limit: stopped before attempt $i"
    break
  fi
  name=attempt-$(printf %02d "$i")
  dir=$out/$name
  mkdir -p "$dir"
  xcrun simctl shutdown all 2> /dev/null || true
  started=$(date -u +%H:%M:%S)
  echo "::group::$name"
  if GITHUB_ENV='' "$smoke" "$app" "$dir/smoke" ${cases:+"$cases"} 2>&1 | stamp | tee "$dir/console.log"; then
    result=passed
    passed=$((passed + 1))
  else
    result=failed
    failed=$((failed + 1))
  fi
  echo "::endgroup::"
  udid=$(sed -n 's/.*simulator \([0-9A-F-]*\), runtime.*/\1/p' "$dir/console.log" | head -n 1)
  step=$(grep -E 'error: ' "$dir/console.log" | tail -n 1 | cut -c10- || true)
  if [ "$result" = failed ] && [ -n "$udid" ]; then
    echo "$name failed: $step; recording the app"
    capture "$dir/hang" "$udid"
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$result" "$started" "$(date -u +%H:%M:%S)" "$udid" "$step" | tee -a "$out/summary.tsv"
  if [ "$result" = passed ]; then
    find "$dir/smoke" -type f ! -name app.log -delete
  fi
  gzip -f "$dir/smoke/app.log" 2> /dev/null || true
  if [ -n "$udid" ]; then
    xcrun simctl shutdown "$udid" 2> /dev/null || true
    xcrun simctl delete "$udid" 2> /dev/null || true
  fi
done

echo "passed: $passed, failed: $failed" | tee -a "$out/summary.tsv"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo '```'
    cat "$out/summary.tsv"
    echo '```'
  } >> "$GITHUB_STEP_SUMMARY"
fi
[ "$failed" -eq 0 ]
