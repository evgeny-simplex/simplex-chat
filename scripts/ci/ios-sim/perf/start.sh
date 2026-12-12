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

markers_to() {
  xcrun simctl spawn "$SIM_UDID" log stream --level debug --style compact \
    --predicate 'subsystem == "chat.simplex.app" AND category == "startmeasure"' > "$1" 2>&1 &
  echo $!
}

wait_marker() {
  local file=$1 text=$2 secs=$3 deadline=$((SECONDS + $3))
  until grep -qF -- "$text" "$file"; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "::error::no \"$text\" after $secs s"
      return 1
    fi
    sleep 1
  done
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
  local log=$out/prep/settle-markers.log pid
  pid=$(markers_to "$log")
  sleep 1
  xcrun simctl launch "$SIM_UDID" "$bundle_id"
  wait_marker "$log" "rows drawn" 900
  sleep 30
  "$ui" shot settled
  stop_app
  kill "$pid" || true
  cat "$log"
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
  local dir=$1 pid status=0
  mkdir -p "$dir"
  stop_app
  sync
  sudo purge
  sleep 2
  pid=$(markers_to "$dir/markers.log")
  sleep 1
  echo "launch $(stamp)" > "$dir/launch.txt"
  xcrun simctl launch "$SIM_UDID" "$bundle_id" | tee "$dir/simctl.txt"
  wait_marker "$dir/markers.log" "rows drawn" 600 || status=$?
  sleep 5
  UI_OUT=$dir "$ui" shot screen > /dev/null || true
  stop_app
  kill "$pid" || true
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
  echo "::endgroup::"
done
