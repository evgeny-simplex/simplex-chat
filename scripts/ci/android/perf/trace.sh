#!/bin/bash

# E1 and E2 on a phone: the app of this branch, whose core writes the database trace of the measurement simplexmq
# (SIMPLEX_DB_TRACE, set by the app), on the data of desktop-memory's prepare.sh, in the booted emulator after
# device.sh onboard and swap; the servers and the peers of prepare.sh run on the runner, reached through adb reverse.
#   s1  the chat list, then 60 s idle;
#   s2  ten chats opened through the chat list's search, each scrolled up three times: the nine generated groups of
#       pick-chats.py, then Live; then 30 s idle;
#   s3  <minutes> of messages (traffic.mjs): a group message every 5 s, a direct one every 30 s, bursts of 100 group
#       messages every 120 s, chats opened meanwhile; from the second burst on, 1 s into each burst, a command in the
#       chat console: /_read user 1, a one-day TTL of one of the largest groups, a search in another;
# then the app stopped and its trace pulled to <out dir>/db-trace. The log lines of chats and commands give the
# emulator's time since boot, the trace's clock (CLOCK_MONOTONIC).
# Usage: scripts/ci/android/perf/trace.sh <out dir> <prepare.sh work dir> <phone chat .db> <minutes>

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
ui=$here/../ui
memory=$here/../../desktop-memory
mkdir -p "$1"
out=$(cd "$1" && pwd)
work=$2
chat_db=$3
minutes=$4
package=chat.simplex.app
props=$here/../../../../apps/multiplatform/gradle.properties
version="$(sed -n 's/^android.version_name=//p' "$props") ($(sed -n 's/^android.version_code=//p' "$props"))"
export UI_OUT=$out/ui
mkdir -p "$UI_OUT"

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$out/session.log"
}

guest_uptime() {
  adb shell cat /proc/uptime | tr -d '\r' | cut -d ' ' -f 1
}

# the app's CPU time (utime + stime, in clock ticks of 100 per second) and resident size every 10 s
sampler() {
  echo "epoch,cpu_ticks,rss_kb" > "$out/samples.csv"
  while true; do
    adb shell 'p=$(pidof chat.simplex.app) && cat /proc/$p/stat && grep VmRSS /proc/$p/status' 2> /dev/null | tr -d '\r' | python3 -c '
import sys, time
lines = sys.stdin.read().split("\n")
if len(lines) >= 2 and ")" in lines[0]:
    f = lines[0].rsplit(")", 1)[1].split()
    print("%d,%d,%s" % (time.time(), int(f[11]) + int(f[12]), lines[1].split()[1]))' >> "$out/samples.csv" || true
    sleep 10
  done
}

# "x y" of the chat list row with the name: a text that starts with it, not in the search field at field_y
find_row() {
  "$ui" text | python3 -c '
import re, sys
name, field_y = sys.argv[1].lower(), int(sys.argv[2])
key = lambda s: re.sub(r"[^0-9a-z]", "", s.lower())
for line in sys.stdin:
    m = re.match(r"^(\d+),(\d+) (.*)$", line.rstrip("\n"))
    if m and abs(int(m.group(2)) - field_y) > 40 and key(m.group(3)).startswith(key(name)):
        print(m.group(1), m.group(2))
        sys.exit(0)
sys.exit(1)' "$1" "$field_y"
}

# the on-screen keyboard covers the rows of the search's result, which the tree lists with their bounds all the same
hide_keyboard() {
  if adb shell dumpsys input_method | grep -q 'mInputShown=true'; then
    "$ui" key BACK
    sleep 1
  fi
}

# the app's "View crashed" alert, which desktop sessions showed during bursts, answered so that the session goes on
dismiss_crash() {
  if "$ui" find "View crashed" > /dev/null 2>&1; then
    "$ui" shot view-crashed > /dev/null
    log "view crashed: the alert answered"
    "$ui" click-text "OK" 5 || "$ui" key BACK
    sleep 1
  fi
}

open_chat() {
  local name=$1 n=$2 x y up up_end
  dismiss_crash
  "$ui" click "$field_x" "$field_y"
  adb shell input keyevent KEYCODE_MOVE_END $(printf 'KEYCODE_DEL %.0s' $(seq 40))
  "$ui" type "$name"
  sleep 2
  hide_keyboard
  if ! read -r x y < <(find_row "$name"); then
    "$ui" shot "not-found-$n" > /dev/null
    log "error: no row of \"$name\""
    "$ui" key BACK
    return 1
  fi
  up=$(guest_uptime)
  "$ui" click "$x" "$y"
  sleep 3
  "$ui" shot "open-$n" > /dev/null
  for _ in 1 2 3; do
    "$ui" scroll 360 600 up 1
    sleep 2
  done
  up_end=$(guest_uptime)
  "$ui" shot "scrolled-$n" > /dev/null
  "$ui" key BACK
  sleep 1
  log "chat $n: \"$name\" at $x,$y, uptime $up to $up_end"
}

# back to the chat list, one screen at a time
back_to_list() {
  for _ in 1 2 3 4 5 6 7; do
    "$ui" find "Search or paste" > /dev/null 2>&1 && return 0
    "$ui" key BACK
    sleep 1
  done
}

console_failed() {
  "$ui" shot console-failed > /dev/null
  back_to_list
  return 1
}

# the chat console: Settings, the app version item, Developer tools, Chat console (SettingsView.kt, VersionInfoView.kt,
# DeveloperView.kt); back to the chat list after the command, and after a failure
console_cmd() {
  local up fx fy
  dismiss_crash
  if ! "$ui" click-text "Settings" 3 2> /dev/null; then
    "$ui" click "$avatar_x" "$avatar_y"
    "$ui" click-text "Settings" 10 || { console_failed; return; }
  fi
  for _ in 1 2 3 4 5 6; do
    "$ui" find "$version" > /dev/null 2>&1 && break
    "$ui" scroll 360 1200 down 1
  done
  "$ui" click-text "$version" 10 || { console_failed; return; }
  "$ui" click-text "Developer tools" 10 || { console_failed; return; }
  "$ui" click-text "Chat console" 10 || { console_failed; return; }
  read -r fx fy < <("$ui" tree | python3 -c '
import re, sys
for line in sys.stdin:
    m = re.match(r"^EditText .* at (\d+),(\d+) size (\d+)x(\d+)", line)
    if m:
        l, t, w, h = map(int, m.groups())
        print(l + w // 2, t + h // 2)
        sys.exit(0)
sys.exit(1)') || { console_failed; return; }
  "$ui" click "$fx" "$fy"
  "$ui" type "$1" || { console_failed; return; }
  hide_keyboard
  if ! "$ui" click-text "Send" 3 2> /dev/null; then
    "$ui" key ENTER
  fi
  up=$(guest_uptime)
  log "console at uptime $up: $1"
  sleep 5
  "$ui" shot console > /dev/null
  back_to_list
}

python3 "$memory/pick-chats.py" "$chat_db" 9 > "$out/chats.txt"
mapfile -t groups < <(python3 "$memory/pick-groups.py" "$chat_db" 8)
log "chats to open: $(tr '\n' ' ' < "$out/chats.txt"); largest groups: ${groups[*]}"

"$here/device.sh" launch
sampler &
sampler_pid=$!
"$ui" wait "Live" $((180 * ${WAIT_SCALE:-1}))
"$ui" shot chat-list > /dev/null
read -r field_x field_y _ < <("$ui" find "Search or paste")
log "trace at the chat list: $(adb shell ls -la "/data/data/$package/files/db-trace" 2>&1 | tr -d '\r' | tr '\n' ' ')"
log "native environment: $(adb logcat -d -s SIMPLEX:I | tr -d '\r' | grep -o 'SIMPLEX_DB_TRACE in the native environment: .*' | tail -n 1)"
log "state 1: chat list shown, 60 s idle; search field at $field_x,$field_y"
sleep 60

log "state 2: ten chats"
n=0
while read -r name; do
  n=$((n + 1))
  open_chat "$name" "$n" < /dev/null || true
done < <(cat "$out/chats.txt"; echo Live)
sleep 30

# the profile image of the chat list's toolbar opens the menu with Settings: the toolbar is at the bottom (the
# reachable toolbar, the default), below the rows' images
read -r avatar_x avatar_y < <("$ui" text | python3 -c '
import re, sys
found = []
for line in sys.stdin:
    m = re.match(r"^(\d+),(\d+) profile image( placeholder)?$", line.rstrip("\n"))
    if m:
        found.append((int(m.group(2)), int(m.group(1))))
y, x = max(found) if found else (1540, 60)
print(x, y)')
log "toolbar profile image at $avatar_x,$avatar_y"

log "state 3: $minutes min of messages, bursts of 100 group messages every 120 s, chats opened meanwhile, from the second burst on a console command 1 s into each burst"
node "$memory/traffic.mjs" 6002 "$work/state.json" "$minutes" 5 30 "$work/media/image-1.txt" 120 100 > "$out/traffic.log" 2>&1 &
traffic=$!
traffic_start=$(date +%s)
burst=1
while kill -0 "$traffic" 2> /dev/null; do
  while read -r name && kill -0 "$traffic" 2> /dev/null; do
    next=$((traffic_start + 60 + burst * 120))
    if [ $((next - $(date +%s))) -lt 70 ]; then
      while [ "$(date +%s)" -lt $((next + 1)) ]; do sleep 0.2; done
      burst=$((burst + 1))
      cycle=$(((burst - 2) / 3))
      case $(((burst - 2) % 3)) in
        0) console_cmd "/_read user 1" < /dev/null || log "error: console" ;;
        1) console_cmd "/_ttl 1 #${groups[$((cycle % ${#groups[@]}))]} 86400" < /dev/null || log "error: console" ;;
        2) console_cmd "/_get chat #${groups[$(((cycle + 4) % ${#groups[@]}))]} count=50 search=coffee" < /dev/null || log "error: console" ;;
      esac
    fi
    n=$((n + 1))
    open_chat "$name" "s3-$n" < /dev/null || true
  done < <(cat "$out/chats.txt"; echo Live)
done
wait "$traffic" || log "traffic: status $?"
cat "$out/traffic.log"
sleep 30
"$ui" shot state-3 > /dev/null
kill "$sampler_pid" 2> /dev/null || true
adb shell am force-stop "$package"
sleep 2
if adb pull "/data/data/$package/files/db-trace" "$out/" > /dev/null; then
  ls -la "$out/db-trace"
else
  log "error: no trace on the device: $(adb shell ls -la "/data/data/$package/files" 2>&1 | tr -d '\r' | tr '\n' ' ')"
fi
log "session done"
