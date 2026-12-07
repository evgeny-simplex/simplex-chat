#!/bin/bash

# Runs the scenario (scenario.sh) for each build in the booted emulator, each pass from the same state: the app's data
# and the servers' and peers' state as they were after the first build's onboarding and the swap of its databases.
# Per build: "first", timing right after the install, as a user's first day; then the app compiled as Android does
# overnight (speed-profile, with the baseline profile and the first pass's), "timing" and "profile". With REPEAT=2 the
# two timing passes of all builds run again, in reverse order, as "first-2" and "timing-2". With THROTTLE, a percent, the
# emulator's vCPUs are limited (emulator.sh throttle) once that state is saved, so that only the builds' passes run slowed.
# Usage: scripts/ci/android/perf/run.sh <seed work dir> <apk dir> <out dir> <build>...   the APKs are <apk dir>/<build>.apk

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(cd "$1" && pwd)
apks=$(cd "$2" && pwd)
mkdir -p "$3"
out=$(cd "$3" && pwd)
shift 3
builds=("$@")
big=$(jq -r .big "$work/state/state.json")

backend() {
  case "$1" in
    start)
      "$here/servers.sh" start "$work/bin" "$work/state"
      "$here/clients.sh" start "$work/bin" "$work/state" peers 6002 "$work/media/files"
      ;;
    stop)
      "$here/clients.sh" stop "$work/state" peers
      "$here/servers.sh" stop "$work/state"
      ;;
  esac
}

restore() {
  "$here/device.sh" restore
  rm -rf "$work/state"
  tar -C "$work" -xf "$work/state.tar"
}

compiled() {
  adb shell dumpsys package chat.simplex.app | grep -E -A 4 'Dexopt state' | tee -a "$1" || true
}

pass() {
  local build=$1 name=$2 mode=$3 dir=$out/$1/$2
  mkdir -p "$dir"
  echo "::group::$build $name"
  restore
  backend start
  compiled "$dir/dexopt.txt"
  adb logcat -c
  local status=0
  "$here/scenario.sh" "$mode" "$dir" "$work/state/state.json" 6002 || status=$?
  adb logcat -d -v threadtime > "$dir/logcat.txt" 2>&1 || true
  backend stop
  echo "::endgroup::"
  if [ "$status" -ne 0 ]; then
    echo "::error::$build $name failed"
  fi
}

echo "::group::onboarding with ${builds[0]}"
"$here/device.sh" onboard "$apks/${builds[0]}.apk" "$out/prep"
echo "::endgroup::"
echo "::group::seeded data"
backend start
"$here/emulator.sh" reverse 5223 7443
"$here/device.sh" swap "$work/phone"
"$here/device.sh" prep "$out/prep" "$big"
backend stop
"$here/device.sh" snapshot
tar -C "$work" -cf "$work/state.tar" state
echo "::endgroup::"
if [ "${THROTTLE:-0}" != 0 ]; then
  "$here/emulator.sh" throttle "$THROTTLE"
fi

for build in "${builds[@]}"; do
  "$here/device.sh" install "$apks/$build.apk"
  compiled "$out/$build-dexopt.txt"
  pass "$build" first timing
  adb shell cmd package compile -m speed-profile -f chat.simplex.app
  compiled "$out/$build-dexopt.txt"
  pass "$build" timing timing
  pass "$build" profile profile
done
if [ "${REPEAT:-1}" -ge 2 ]; then
  for ((i = ${#builds[@]} - 1; i >= 0; i--)); do
    build=${builds[$i]}
    "$here/device.sh" install "$apks/$build.apk"
    pass "$build" first-2 timing
    adb shell cmd package compile -m speed-profile -f chat.simplex.app
    pass "$build" timing-2 timing
  done
fi
if [ "${THROTTLE:-0}" != 0 ]; then
  "$here/emulator.sh" throttled
fi
