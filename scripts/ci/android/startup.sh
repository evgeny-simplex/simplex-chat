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
  local apk=$1 name=$2 dir=$out/$2 status=0 pid uptime
  mkdir -p "$dir"
  adb uninstall "$package" > /dev/null 2>&1 || true
  adb shell 'rm -f /data/tombstones/*' > /dev/null 2>&1 || true
  uptime=$(adb shell cat /proc/uptime | cut -d ' ' -f 1)
  UI_STATE=$RUNNER_TEMP/ui-state/$name "$here/smoke-test.sh" "$apk" "$dir" start > "$dir/smoke-test.log" 2>&1 || status=$?
  sleep 15
  pid=$(adb shell pidof "$package" 2> /dev/null | tr -d '\r' || true)
  if [ -n "$pid" ]; then
    adb shell run-as "$package" cat "/proc/$pid/maps" > "$dir/maps.txt" 2>&1 || true
  fi
  UI_OUT=$dir UI_STATE=$RUNNER_TEMP/ui-state/$name "$here/ui" stop > /dev/null 2>&1 || true
  echo "$name: started $uptime s after the boot, smoke test exit $status, running 15 s later: ${pid:-no}" > "$dir/result.txt"
}

first=yes
for round in $(seq "$starts"); do
  for item in "$@"; do
    apk=${item%@*}
    mode=default
    [ "$item" = "$apk" ] || mode=${item#*@}
    handler=1
    [ "${mode#*,}" != nohandler ] || handler=0
    name=$(basename "$(dirname "$apk")")-${mode/,/-}-$round
    adb shell setprop debug.simplex.heap "${mode%%,*}"
    adb shell setprop debug.simplex.handler "$handler"
    start_once "$apk" "$name"
    if [ "$first" = yes ]; then
      become_root
      first=no
    fi
    adb pull /data/tombstones "$out/$name/tombstones" > /dev/null 2>&1 || true
    echo "$(cat "$out/$name/result.txt"), fatal signals $(grep -c "Fatal signal .*(${package: -15})" "$out/$name/app.log" 2> /dev/null || true), tombstones $(find "$out/$name/tombstones" -name 'tombstone_??' 2> /dev/null | wc -l)" | tee -a "$summary"
  done
done
