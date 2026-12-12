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
bundle_id=chat.simplex.app
export UI_OUT=$out/prep
mkdir -p "$UI_OUT"

stamp() {
  python3 -c 'import datetime; print(datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S.%f"))'
}

group_dir() {
  xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" group.chat.simplex.app
}

data_dir() {
  xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" data
}

stop_app() {
  xcrun simctl terminate "$SIM_UDID" "$bundle_id" 2> /dev/null || true
  sleep 2
}

logs_to() {
  mkdir -p "$1"
  xcrun simctl spawn "$SIM_UDID" log stream --level default --style compact \
    --predicate 'subsystem == "chat.simplex.app" AND category == "startmeasure"' > "$1/markers.log" 2>&1 &
  echo $! > "$1/logs.pids"
  if [ "${2:-}" = app ]; then
    xcrun simctl spawn "$SIM_UDID" log stream --level debug --style compact --predicate 'process == "SimpleX"' > "$1/app.log" 2>&1 &
    echo $! >> "$1/logs.pids"
  fi
  sleep 1
}

stop_logs() {
  kill $(cat "$1/logs.pids") 2> /dev/null || true
}

launch_app() {
  echo "launch $(stamp)" > "$1/launch.txt"
  xcrun simctl launch "$SIM_UDID" "$bundle_id" > "$1/simctl.txt"
  sed -n 's/^.*: *//p' "$1/simctl.txt"
}

wait_rows() {
  local dir=$1 pid=$2 secs=$3 started=$SECONDS next=60
  until grep -qF "rows drawn" "$dir/markers.log"; do
    if ! kill -0 "$pid" 2> /dev/null; then
      echo "::error::the app's process $pid ended $((SECONDS - started)) s after the launch, without rows drawn"
      return 1
    fi
    if [ $((SECONDS - started)) -ge "$next" ]; then
      sample "$pid" 3 -file "$dir/sample-$next.txt" > /dev/null 2>&1 || true
      echo "no rows $next s after the launch; markers so far:"
      cat "$dir/markers.log"
      next=$((next * 2))
    fi
    if [ $((SECONDS - started)) -ge "$secs" ]; then
      echo "::error::no rows drawn $secs s after the launch"
      return 1
    fi
    sleep 1
  done
}

failed_start() {
  local dir=$1 f
  if [ -f "$dir/app.log" ]; then
    echo "::group::app log, last 200 lines"
    tail -n 200 "$dir/app.log"
    echo "::endgroup::"
  fi
  for f in "$dir"/sample-*.txt; do
    [ -f "$f" ] || continue
    echo "::group::$(basename "$f"), main thread"
    awk '/Thread_[0-9]+.*DispatchQueue_1: com.apple.main-thread/ { on = 1 } on && /^ *Thread_[0-9]+/ && !/main-thread/ { exit } on' "$f" | head -n 120
    echo "::endgroup::"
  done
  mkdir -p "$dir/crashes"
  find ~/Library/Logs/DiagnosticReports -name 'SimpleX*' -newer "$dir/launch.txt" -exec cp {} "$dir/crashes/" \; 2> /dev/null || true
  ls -la "$dir/crashes"
}

allow_notifications() {
  local deadline=$((SECONDS + 30)) element
  while [ "$SECONDS" -lt "$deadline" ]; do
    if "$ui" tap Allow 1; then
      return
    fi
    element=$("$ui" point 275 518 || true)
    if grep -qF '"Allow"' <<< "$element"; then
      "$ui" tap-xy 275 518
      return
    fi
    sleep 2
  done
  echo "no notifications alert to allow"
}

onboard() {
  xcrun simctl install "$SIM_UDID" "$1"
  xcrun simctl spawn "$SIM_UDID" defaults write "$(group_dir)/Library/Preferences/group.chat.simplex.app" storeDBPassphrase -bool false
  xcrun simctl launch "$SIM_UDID" "$bundle_id"
  "$ui" wait "Get started" 180
  "$ui" tap "Get started"
  "$ui" wait "Create profile" 30
  "$ui" tap-value "Enter profile name..."
  "$ui" type citester
  "$ui" tap "Create profile"
  "$ui" wait "Continue" 60
  "$ui" tap "Continue"
  "$ui" wait "Accept" 30
  "$ui" tap "Accept"
  sleep 5
  allow_notifications
  "$ui" wait "Talk to someone" 60
  "$ui" shot onboarded
  stop_app
}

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

snapshot() {
  rm -rf "$out/snapshot"
  mkdir -p "$out/snapshot"
  ditto "$(group_dir)" "$out/snapshot/group"
  ditto "$(data_dir)" "$out/snapshot/data"
  du -sh "$out/snapshot"/*
}

restore() {
  local group data
  stop_app
  group=$(group_dir)
  data=$(data_dir)
  find "$group" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  find "$data" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  ditto "$out/snapshot/group" "$group"
  ditto "$out/snapshot/data" "$data"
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

runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
SIM_UDID=$(xcrun simctl create perf-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
export SIM_UDID
echo "simulator $SIM_UDID, runtime $runtime"
xcrun simctl boot "$SIM_UDID"
xcrun simctl bootstatus "$SIM_UDID" -b
open -a Simulator --args -CurrentDeviceUDID "$SIM_UDID"

echo "::group::onboarding with ${builds[0]}"
onboard "$apps/${builds[0]}/SimpleX.app"
echo "::endgroup::"

echo "::group::large chat database"
swap_database
settle
snapshot
echo "::endgroup::"

for build in "${builds[@]}"; do
  echo "::group::$build"
  stop_app
  xcrun simctl install "$SIM_UDID" "$apps/$build/SimpleX.app"
  restore
  for i in $(seq "$starts"); do
    start "$out/$build/start-$i" || echo "::error::$build start $i failed"
  done
  start "$out/$build/profile" profile || echo "::error::$build profile start failed"
  echo "::endgroup::"
done
