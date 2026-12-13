#!/bin/bash

set -euo pipefail

mode=$1
out=$2
state=$3
peers_port=$4
here=$(cd "$(dirname "$0")" && pwd)
android=$here/../../android/perf
ui=$here/../ui
export UI_OUT=$out/ui
mkdir -p "$out" "$UI_OUT"
. "$here/sim.sh"
big=$BIG
: > "$out/steps.log"
pid=
sampler=

log() {
  echo "$(stamp) $*" | tee -a "$out/steps.log"
}

begin() {
  if [ "$mode" = profile ] && [ "$1" != cold_start ]; then
    sample "$pid" "$2" -mayDie -file "$out/$1.sample.txt" > /dev/null 2>&1 &
    sampler=$!
    sleep 1
  fi
  log "begin $1"
}

end() {
  log "end $1"
  if [ -n "$sampler" ]; then
    wait "$sampler" || true
    sampler=
  fi
}

fling() {
  axe swipe --start-x 200 --start-y "$1" --end-x 200 --end-y "$2" --duration 0.12 --post-delay 0 --udid "$SIM_UDID" > /dev/null
}

centre() {
  "$ui" find "$1" | sed -n 's/.* at \([0-9]*\),\([0-9]*\) size \([0-9]*\)x\([0-9]*\).*/\1 \2 \3 \4/p' | head -n 1 | awk '{ print int($1 + $3 / 2), int($2 + $4 / 2) }'
}

marker_after() {
  awk -v since="$2" -v m="$1" '$1 " " $2 >= since && index($0, m) { found = 1 } END { exit !found }' "$out/markers.log"
}

check() {
  if "$@" 2> /dev/null; then
    log "PASS ${*:2}"
  else
    log "FAIL ${*:2}"
    "$ui" shot "failed" > /dev/null || true
    exit 1
  fi
}

finish() {
  stop_app
  stop_logs "$out"
}

trap finish EXIT

stop_app
sync
sudo purge
sleep 2
logs_to "$out"
begin cold_start
pid=$(launch_app "$out" -perfFrames YES)
if [ "$mode" = profile ]; then
  sample "$pid" 25 -mayDie -file "$out/cold_start.sample.txt" > /dev/null 2>&1 &
  sampler=$!
fi
wait_rows "$out" "$pid" 600
sleep 20
end cold_start
check marker_after "rows drawn" "$(awk '/^launch/ { print $2, $3 }' "$out/launch.txt")"
"$ui" shot cold-start > /dev/null

sleep 2
begin list_scroll 20
for _ in 1 2 3 4; do
  fling 220 610
  sleep 1.5
done
for _ in 1 2 3 4; do
  fling 610 220
  sleep 1.5
done
sleep 2
end list_scroll
"$ui" shot list-scrolled > /dev/null

for from_to in "610 220" "220 610"; do
  read -r from to <<< "$from_to"
  for _ in 1 2 3 4 5 6; do
    "$ui" find "$big" > /dev/null 2>&1 && break 2
    fling "$from" "$to"
    sleep 1.5
  done
done
read -r x y < <(centre "$big")
sleep 2
begin open_chat 10
since=$(stamp)
"$ui" tap-xy "$x" "$y" > /dev/null
sleep 6
end open_chat
check marker_after "chat items drawn" "$since"
"$ui" shot chat > /dev/null

sleep 2
begin chat_scroll 50
for _ in $(seq 12); do
  fling 260 650
  sleep 1.5
done
for _ in $(seq 12); do
  fling 650 260
  sleep 1.5
done
sleep 3
end chat_scroll
"$ui" shot chat-scrolled > /dev/null
for _ in 1 2 3 4 5 6; do
  fling 650 220
  sleep 1
done
sleep 2

sleep 2
begin burst 40
since=$(stamp)
top -l 0 -s 2 -o cpu -n 15 -stats pid,command,cpu,threads > "$out/burst.top.txt" 2>&1 &
topper=$!
BURST_TIMES=$out/burst-times.csv node "$android/burst.mjs" "$peers_port" "$state" 100 5 | tee "$out/burst.log"
sleep "${BURST_WAIT:-20}"
kill "$topper" 2> /dev/null || true
end burst
"$ui" shot burst > /dev/null

if [ "$mode" = timing ]; then
  stop_app
  begin burst_app_stopped
  top -l 0 -s 2 -o cpu -n 15 -stats pid,command,cpu,threads > "$out/burst_app_stopped.top.txt" 2>&1 &
  topper=$!
  BURST_TIMES=$out/burst_app_stopped-times.csv node "$android/burst.mjs" "$peers_port" "$state" 100 5 | tee "$out/burst_app_stopped.log"
  kill "$topper" 2> /dev/null || true
  end burst_app_stopped
fi
check marker_after "burst drawn n=100" "$since"
