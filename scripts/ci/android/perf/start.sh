#!/bin/bash

# App start with the chat database of #8314 (gen-large.py, seed 8314) in place of the seeded one: the first build goes
# through onboarding, gets the seeded agent database and the large chat database, starts once and saves the app's data.
# Per build: the APK installed over it, compiled as Android does overnight (speed-profile), the saved data restored,
# then 4 starts from the launcher, each with the page cache dropped; the first applies the build's migrations. A start
# ends when the app has written the output of /sql slow, 60 s after the chat list shows rows (the startmeasure markers
# of ep/start-markers-*). Per start: am.txt, logcat.txt, sql-slow.json, the database files and a screenshot.
# Usage: scripts/ci/android/perf/start.sh <seed work dir> <large chat .db> <apk dir> <out dir> <build>...

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(cd "$1" && pwd)
large=$2
apks=$(cd "$3" && pwd)
mkdir -p "$4"
out=$(cd "$4" && pwd)
shift 4
builds=("$@")
package=chat.simplex.app
data=/data/data/$package

wait_marker() {
  local text=$1 secs=$2 pid=$3 deadline=$((SECONDS + $2))
  until adb logcat -d --pid="$pid" -s startmeasure:W | grep -F "$text" > /dev/null; do
    if adb logcat -d --pid="$pid" -s startmeasure:W | grep -F "ok=false" > /dev/null; then
      echo "::error::the database did not open"
      return 1
    fi
    if ! adb shell "[ -d /proc/$pid ]"; then
      echo "::error::the app's process $pid ended"
      return 1
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "::error::no \"$text\" after $secs s"
      return 1
    fi
    sleep 5
  done
}

collect() {
  local dir=$1
  adb logcat -d -v threadtime > "$dir/logcat.txt" 2>&1 || true
  adb logcat -d -s startmeasure:W | tee "$dir/markers.txt" || true
  adb shell cat "$data/files/sql-slow.json" > "$dir/sql-slow.json" 2> /dev/null || true
  adb shell rm -f "$data/files/sql-slow.json"
  adb shell cat "$data/files/chats.json" > "$dir/chats.json" 2> /dev/null || true
  adb shell cat "$data/files/core-timing.txt" > "$dir/core-timing.txt" 2> /dev/null || true
  adb shell rm -f "$data/files/chats.json" "$data/files/core-timing.txt"
  adb shell ls -la "$data" | grep files_ | tee "$dir/db-files.txt" || true
  UI_OUT=$dir "$here/../ui" shot screen > /dev/null 2>&1 || true
}

start() {
  local dir=$1 secs=$2 status=0 pid
  mkdir -p "$dir"
  adb shell am force-stop "$package"
  adb shell "sync && echo 3 > /proc/sys/vm/drop_caches"
  sleep 2
  adb logcat -c
  "$here/device.sh" launch | tee "$dir/am.txt"
  pid=$(adb shell pidof "$package" | tr -d '\r' | awk '{ print $1 }')
  echo "pid $pid" | tee "$dir/pid.txt"
  if [ -n "$pid" ]; then
    wait_marker "sql slow written" "$secs" "$pid" || status=$?
  else
    echo "::error::the app has no process after the launch"
    status=1
  fi
  collect "$dir"
  adb shell am force-stop "$package"
  return "$status"
}

echo "::group::onboarding with ${builds[0]}"
"$here/device.sh" onboard "$apks/${builds[0]}.apk" "$out/prep"
echo "::endgroup::"

echo "::group::large chat database"
rm -f "$work"/phone/files_chat.db*
cp "$large" "$work/phone/files_chat.db"
"$here/device.sh" swap "$work/phone"
adb logcat -c
WAIT_SCALE=10 "$here/device.sh" prep "$out/prep" "logcat:sql slow written"
collect "$out/prep"
"$here/device.sh" snapshot
echo "::endgroup::"

for build in "${builds[@]}"; do
  echo "::group::$build"
  "$here/device.sh" install "$apks/$build.apk"
  adb shell cmd package compile -m speed-profile -f "$package"
  adb shell dumpsys package "$package" | grep -E -A 4 'Dexopt state' | tee "$out/$build-dexopt.txt" || true
  "$here/device.sh" restore
  for i in 1 2 3 4; do
    if [ "$i" = 1 ]; then secs=3600; else secs=1200; fi
    start "$out/$build/start-$i" "$secs" || echo "::error::$build start $i failed"
  done
  echo "::endgroup::"
done
