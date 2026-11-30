#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
package=chat.simplex.app

if [ $# -lt 3 ]; then
  echo "usage: $0 <out dir> <starts> <apk>..."
  exit 1
fi
out=$1
starts=$2
shift 2
mkdir -p "$out"
summary=$out/summary.txt
: > "$summary"

become_root() {
  local deadline=$((SECONDS + 60))
  adb root
  adb wait-for-device
  until [ "$(adb shell id -u 2> /dev/null | tr -d '\r')" = 0 ]; do
    [ "$SECONDS" -lt "$deadline" ] || return 1
    sleep 1
    adb wait-for-device
  done
}

start_once() {
  local apk=$1 name=$2 dir=$out/$2 status=0 pid fatal
  mkdir -p "$dir"
  adb uninstall "$package" > /dev/null 2>&1 || true
  adb shell 'rm -f /data/tombstones/*'
  UI_STATE=$RUNNER_TEMP/ui-state/$name "$here/smoke-test.sh" "$apk" "$dir" start > "$dir/smoke-test.log" 2>&1 || status=$?
  sleep 15
  pid=$(adb shell pidof "$package" 2> /dev/null | tr -d '\r' || true)
  if [ -n "$pid" ]; then
    adb shell cat "/proc/$pid/maps" > "$dir/maps.txt" 2>&1 || true
  fi
  UI_OUT=$dir UI_STATE=$RUNNER_TEMP/ui-state/$name "$here/ui" stop > /dev/null 2>&1 || true
  adb pull /data/tombstones "$dir/tombstones" > /dev/null 2>&1 || true
  fatal=$(grep -c "Fatal signal .*(${package: -15})" "$dir/app.log" 2> /dev/null || true)
  echo "$name: smoke test exit $status, fatal signals ${fatal:-0}, running 15 s later: ${pid:-no}" | tee -a "$summary"
}

become_root
for round in $(seq "$starts"); do
  for apk in "$@"; do
    start_once "$apk" "$(basename "$(dirname "$apk")")-$round"
  done
done
