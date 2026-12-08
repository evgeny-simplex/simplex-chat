#!/bin/bash

# The measured sequence, from a stopped app with restored data (device.sh restore) while the servers and the peers run:
#   cold_start   the app started from the launcher, with the page cache dropped, until the chat list settles
#   list_scroll  8 flings of the chat list, to older chats and back
#   open_chat    a tap on the group with 1,200 messages
#   chat_scroll  12 flings to older messages, then 12 back
#   menu         a long press on a message, until its menu shows
#   send         a tap on Send, with a typed message
#   burst        100 messages from three members, 5 of them photos, received with the chat open
# Each step is captured on its own: with "timing", a Perfetto trace (perfetto.pbtxt) and the frame statistics of
# dumpsys gfxinfo; with "profile", an ART method trace sampled every 1 ms. Positions are found with uiautomator
# before a capture starts and checked after it ends, as accessibility queries make the app do more work.
# A step's numbers count only when its check in checks.txt passed: the screen after cold_start, open_chat and menu,
# where a failure ends the pass; for send and burst, the app's database after the app stops, where the sent message
# and the 100 messages must have been stored before the step's capture ended.
# Usage: scripts/ci/android/perf/scenario.sh <timing|profile> <out dir> <state .json> <peers port>
# WAIT_SCALE multiplies the waits, for a slowed emulator, among them BURST_WAIT, the wait after the burst is sent (20 s).

set -euo pipefail

mode=$1
out=$2
state=$3
peers_port=$4
here=$(cd "$(dirname "$0")" && pwd)
ui=$here/../ui
package=chat.simplex.app
scale=${WAIT_SCALE:-1}
big=$(jq -r .big "$state")
export UI_OUT=$out/ui
mkdir -p "$out" "$UI_OUT"
steps=$out/steps.txt
: > "$steps"
checks=$out/checks.txt
: > "$checks"

wait_s() {
  sleep "$(awk -v s="$1" -v k="$scale" 'BEGIN { print s * k }')"
}

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$out/steps.log"
}

begin() {
  local step=$1
  case "$mode" in
    timing)
      adb shell "perfetto --txt -c - -o /data/misc/perfetto-traces/$step.pftrace --background" < "$here/perfetto.pbtxt" > /dev/null
      sleep 2
      ;;
    profile)
      if [ "$step" != cold_start ]; then
        adb shell am profile start --sampling 1000 --streaming "$package" "/data/local/tmp/$step.trace"
      fi
      ;;
  esac
  adb shell dumpsys gfxinfo "$package" reset > /dev/null 2>&1 || true
  log "begin $step"
}

end() {
  local step=$1 deadline
  log "end $step"
  adb shell dumpsys gfxinfo "$package" framestats > "$out/$step.gfxinfo.txt" 2>&1 || true
  case "$mode" in
    timing)
      adb shell 'kill -INT $(pidof perfetto)' || true
      deadline=$((SECONDS + 60))
      while adb shell pidof perfetto > /dev/null 2>&1; do
        [ "$SECONDS" -lt "$deadline" ] || break
        sleep 1
      done
      adb pull "/data/misc/perfetto-traces/$step.pftrace" "$out/$step.pftrace" > /dev/null
      adb shell rm -f "/data/misc/perfetto-traces/$step.pftrace"
      ;;
    profile)
      adb shell am profile stop "$package" || true
      sleep 3
      adb pull "/data/local/tmp/$step.trace" "$out/$step.trace" > /dev/null
      adb shell rm -f "/data/local/tmp/$step.trace"
      ;;
  esac
  echo "$step" >> "$steps"
}

record() {
  log "$(tr a-z A-Z <<< "$2") $1: $3"
  echo "$1 $2 $3" >> "$checks"
}

check() {
  local step=$1
  shift
  if "$@" > /dev/null 2>&1; then
    record "$step" pass "${*:2}"
  else
    record "$step" fail "${*:2}"
    "$ui" shot "$mode-$step-failed" > /dev/null || true
    exit 1
  fi
}

device_time() {
  adb shell date +%s | tr -d '\r'
}

stored() {
  local n all last detail
  read -r n all last < <(sqlite3 -separator ' ' "$out/db/files_chat.db" "SELECT count(*) FILTER (WHERE CAST(strftime('%s', created_at) AS INTEGER) < $5), count(*), max(CAST(strftime('%s', created_at) AS INTEGER)) - $4 FROM chat_items WHERE $2") || true
  detail="${n:-none} of $3 stored before the capture ended, ${all:-none} in all, the last ${last:--} s after its start, the capture $(($5 - $4)) s"
  if [ "${n:-}" = "$3" ]; then
    record "$1" pass "$detail"
  else
    record "$1" fail "$detail"
  fi
}

stored_checks() {
  local f
  mkdir -p "$out/db"
  for f in files_chat.db files_chat.db-wal; do
    if adb shell "[ -e /data/data/$package/$f ]"; then
      adb pull "/data/data/$package/$f" "$out/db/" > /dev/null
    fi
  done
  if [ -n "${send_end:-}" ]; then
    stored send "item_sent = 1 AND CAST(strftime('%s', created_at) AS INTEGER) >= $send_start" 1 "$send_start" "$send_end"
  fi
  if [ -n "${burst_end:-}" ]; then
    stored burst "item_sent = 0 AND item_text LIKE 'burst %'" 100 "$burst_start" "$burst_end"
  fi
  rm -rf "$out/db"
}

finish() {
  adb shell dumpsys meminfo "$package" > "$out/meminfo.txt" 2>&1 || true
  adb shell am force-stop "$package"
  stored_checks
  log "done: $(paste -sd ' ' "$steps")"
}

# the centre "x y" of the element with the text
pos() {
  local p
  p=$("$ui" find "$1") || return 1
  cut -d ' ' -f 1,2 <<< "$p"
}

screen_size() {
  adb shell wm size | sed -n 's/^Physical size: //p' | tr 'x' ' '
}

read -r width height < <(screen_size)
cx=$((width / 2))
activity=$(adb shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$package" | tail -n 1 | tr -d '\r')
trap finish EXIT

# cold_start
adb shell am force-stop "$package"
adb shell "sync && echo 3 > /proc/sys/vm/drop_caches"
sleep 2
begin cold_start
if [ "$mode" = profile ]; then
  adb shell am start -W --start-profiler /data/local/tmp/cold_start.trace --sampling 1000 --streaming -n "$activity" | tee "$out/cold_start.am.txt"
else
  adb shell am start -W -n "$activity" | tee "$out/cold_start.am.txt"
fi
wait_s 25
end cold_start
check cold_start "$ui" find "$big"
"$ui" shot "$mode-cold-start" > /dev/null

# list_scroll: with the reachable toolbar the newest chats are at the bottom, so the first flings go to older chats
sleep 2
begin list_scroll
for _ in 1 2 3 4; do
  adb shell input swipe "$cx" $((height * 25 / 100)) "$cx" $((height * 70 / 100)) 120
  wait_s 1.5
done
for _ in 1 2 3 4; do
  adb shell input swipe "$cx" $((height * 70 / 100)) "$cx" $((height * 25 / 100)) 120
  wait_s 1.5
done
wait_s 2
end list_scroll
"$ui" shot "$mode-list-scrolled" > /dev/null

# open_chat: flings end at different offsets, so the list is brought back to the newest chats first; with the reachable
# toolbar, the default, the newest are at the bottom, with the top bar at the top
for from_to in "75 25" "25 75"; do
  read -r from to <<< "$from_to"
  for _ in 1 2 3 4 5 6; do
    "$ui" find "$big" > /dev/null 2>&1 && break 2
    adb shell input swipe "$cx" $((height * from / 100)) "$cx" $((height * to / 100)) 120
    sleep 1.5
  done
done
read -r x y < <(pos "$big")
sleep 2
begin open_chat
adb shell input tap "$x" "$y"
wait_s 8
end open_chat
check open_chat "$ui" find "Message"
"$ui" shot "$mode-chat" > /dev/null

# chat_scroll
sleep 2
begin chat_scroll
for _ in $(seq 12); do
  adb shell input swipe "$cx" $((height * 30 / 100)) "$cx" $((height * 75 / 100)) 120
  wait_s 1.5
done
for _ in $(seq 12); do
  adb shell input swipe "$cx" $((height * 75 / 100)) "$cx" $((height * 30 / 100)) 120
  wait_s 1.5
done
wait_s 3
end chat_scroll
"$ui" shot "$mode-chat-scrolled" > /dev/null
# back to the newest messages, where a user sends and receives
for _ in 1 2 3 4 5 6; do
  adb shell input swipe "$cx" $((height * 75 / 100)) "$cx" $((height * 25 / 100)) 120
  sleep 1
done
wait_s 2

# menu: a message text in the middle of the screen
target=$("$ui" text | awk -v lo=$((height * 35 / 100)) -v hi=$((height * 75 / 100)) '{
  split($1, p, ","); t = substr($0, length($1) + 2)
  if (p[2] > lo && p[2] < hi && length(t) >= 15 && t !~ /^(Message|Send)/) { print p[1], p[2]; exit }
}')
if [ -n "$target" ]; then
  read -r x y <<< "$target"
  sleep 2
  begin menu
  adb shell input swipe "$x" "$y" "$x" "$y" 1000
  wait_s 4
  end menu
  check menu "$ui" find "Reply"
  "$ui" shot "$mode-menu" > /dev/null
  adb shell input keyevent KEYCODE_BACK
  sleep 2
else
  log "FAIL no message text to press in the middle of the screen"
fi

# send
read -r x y < <(pos "Message")
adb shell input tap "$x" "$y"
sleep 2
adb shell input text "perf%stest%smessage%s$mode"
sleep 3
if send_pos=$(pos "Send Message"); then
  read -r x y <<< "$send_pos"
  sleep 2
  send_start=$(device_time)
  begin send
  adb shell input tap "$x" "$y"
  wait_s 6
  send_end=$(device_time)
  end send
  record send pending "the sent message in the database"
  "$ui" shot "$mode-sent" > /dev/null
else
  log "FAIL no Send Message button"
fi

# burst
sleep 2
burst_start=$(device_time)
begin burst
node "$here/burst.mjs" "$peers_port" "$state" 100 5 | tee "$out/burst.log"
wait_s "${BURST_WAIT:-20}"
burst_end=$(device_time)
end burst
record burst pending "the 100 messages in the database"
"$ui" shot "$mode-burst" > /dev/null

# slide: the chat panel's opening animation at 50 times its duration, shot at its start, middle and end; the emulator
# composes the screen on the host, so the shots are the host's, as in ui shot
slide_shot() {
  mkdir -p "$UI_OUT/slide-$1"
  adb emu screenrecord screenshot "$UI_OUT/slide-$1" > /dev/null
  log "slide shot $1"
}

if [ "$mode" = timing ]; then
  adb shell input keyevent KEYCODE_BACK
  sleep 3
  if read -r x y < <(pos "$big"); then
    adb shell settings put global animator_duration_scale 50
    sleep 1
    slide_shot 00s
    adb shell input tap "$x" "$y"
    log "slide tap"
    sleep 1
    slide_shot 01s
    sleep 4
    slide_shot 05s
    sleep 4
    slide_shot 09s
    sleep 4
    slide_shot 13s
    sleep 10
    slide_shot 23s
    adb shell settings put global animator_duration_scale 1
  fi
fi
