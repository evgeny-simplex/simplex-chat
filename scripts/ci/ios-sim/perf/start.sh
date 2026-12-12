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
  local dir=$1 mode=${2:-timing} pid sampler status=0
  stop_app
  sync
  sudo purge
  sleep 2
  logs_to "$dir"
  pid=$(launch_app "$dir")
  if [ "$mode" = profile ]; then
    sample "$pid" 30 -mayDie -file "$dir/sample.txt" > /dev/null 2>&1 &
    sampler=$!
  fi
  wait_rows "$dir" "$pid" 600 || status=$?
  if [ "$status" -ne 0 ]; then
    failed_start "$dir"
  fi
  sleep 5
  if [ "$mode" = profile ]; then
    wait "$sampler" || true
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
