#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
ui=$here/../ui
apps=$(cd "$1" && pwd)
large=$2
mkdir -p "$3"
out=$(cd "$3" && pwd)
shift 3
builds=("$@")
starts=${STARTS:-4}
export UI_OUT=$out/prep
mkdir -p "$UI_OUT"
. "$here/sim.sh"

swap_database() {
  local dir
  dir=$(group_dir)
  ls -la "$dir"
  rm -f "$dir"/simplex_v1_chat.db*
  cp "$large" "$dir/simplex_v1_chat.db"
  ls -la "$dir"
}

settle() {
  local dir=$out/prep/settle pid status=0
  logs_to "$dir" app
  pid=$(launch_app "$dir")
  echo "settle: pid $pid"
  wait_rows "$dir" "$pid" 600 || status=$?
  if [ "$status" -ne 0 ]; then
    failed_start "$dir"
    stop_logs "$dir"
    return "$status"
  fi
  sleep 30
  "$ui" shot settled
  stop_app
  stop_logs "$dir"
  cat "$dir/markers.log"
}

start() {
  local dir=$1 mode=${2:-timing} pid tracer trace status=0
  stop_app
  sync
  sudo purge
  sleep 2
  logs_to "$dir"
  if [ "$mode" = profile ]; then
    xcrun xctrace record --template 'Time Profiler' --all-processes --time-limit 60s --output "$dir/start.trace" > "$dir/xctrace.log" 2>&1 &
    tracer=$!
    sleep 15
    head -n 5 "$dir/xctrace.log"
  fi
  pid=$(launch_app "$dir")
  wait_rows "$dir" "$pid" 600 || status=$?
  if [ "$status" -ne 0 ]; then
    failed_start "$dir"
  fi
  sleep 5
  if [ "$mode" = profile ]; then
    wait "$tracer" || true
    trace=$dir/start.trace
    xcrun xctrace symbolicate --input "$trace" --dsym "$apps/$build/dSYMs" --output "$dir/start-symbolicated.trace" >> "$dir/xctrace.log" 2>&1 || true
    if [ -d "$dir/start-symbolicated.trace" ]; then
      trace=$dir/start-symbolicated.trace
    fi
    grep -v -E '^(Timeline modification failed|    0x)' "$dir/xctrace.log" | head -n 40 || true
    xcrun xctrace export --input "$trace" --toc > "$dir/trace-toc.xml" 2>> "$dir/xctrace.log" || true
    xcrun xctrace export --input "$trace" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' 2>> "$dir/xctrace.log" | gzip > "$dir/time-profile.xml.gz" || true
    ls -la "$dir"
    rm -rf "$dir/start.trace" "$dir/start-symbolicated.trace"
  fi
  UI_OUT=$dir "$ui" shot screen > /dev/null || true
  stop_app
  stop_logs "$dir"
  cat "$dir/launch.txt" "$dir/markers.log"
  return "$status"
}

new_simulator perf-iphone

echo "::group::onboarding with ${builds[0]}"
onboard "$apps/${builds[0]}/SimpleX.app"
echo "::endgroup::"

echo "::group::large chat database"
swap_database
settle
snapshot "$out/snapshot"
echo "::endgroup::"

for build in "${builds[@]}"; do
  echo "::group::$build"
  stop_app
  xcrun simctl install "$SIM_UDID" "$apps/$build/SimpleX.app"
  restore "$out/snapshot"
  for i in $(seq "$starts"); do
    start "$out/$build/start-$i" || echo "::error::$build start $i failed"
  done
  start "$out/$build/profile" profile || echo "::error::$build profile start failed"
  echo "::endgroup::"
done
xcrun simctl shutdown "$SIM_UDID"
