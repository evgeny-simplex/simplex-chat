#!/bin/bash

# On a phone of AWS Device Farm, from its test host, with adb and without root: the debug APK of android-emu's armv7a
# build, onboarding as android-emu's smoke test goes through it, then the app on prepare.sh's databases (the chat
# database from Device Farm's extra data, the agent database from the test package) with a pinned census of the core at
# each state: the core writes it when files_chat.db's directory has a file pinned-request (pinnedCensusWatcher).
#   s1-started   90 s after the chat list shows, which the app reads at its start
#   s2-chats     10 chats opened from the chat list, each for 5 s, one after another
#   s3-idle      60 s later
# s2-chats is taken twice in a row, the second as s2-chats-again.
# Usage: run.sh <apk> <data dir: files_agent.db, files_chat.db.sha256, names.txt> <out dir>

set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
apk=$1
data_dir=$(cd "$2" && pwd)
mkdir -p "$3"
out=$(cd "$3" && pwd)
package=chat.simplex.app.debug
prefs=shared_prefs/chat.simplex.app.SIMPLEX_APP_PREFS.xml
ui=$here/ui
export APP_PACKAGE=$package UI_OUT=$out/ui UI_STATE=$out/ui-state UI_DEVICE=phone
export ANDROID_HOME=${ANDROID_HOME:-$(dirname "$(dirname "$(command -v adb)")")}
mkdir -p "$UI_OUT" "$UI_STATE"

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$out/run.log"
}

fail() {
  log "error: $*"
  adb logcat -d -v threadtime > "$out/logcat-at-failure.txt" 2>&1
  "$ui" shot failure > /dev/null 2>&1
  exit 1
}

on_phone() {
  adb shell "run-as $package sh -c '$1'" | tr -d '\r'
}

to_phone() {
  adb push "$1" /data/local/tmp/simplex-in > /dev/null || fail "adb push of $1 failed"
  adb shell "cat /data/local/tmp/simplex-in | run-as $package sh -c '$2'"
  adb shell rm -f /data/local/tmp/simplex-in
}

answer_once() {
  local answer pos screen
  screen=$("$ui" text 2> /dev/null)
  for answer in "Allow" "Accept" "OK" "Not now" "Later" "Close" "Cancel" "$@"; do
    pos=$(awk -v t="$answer" '{ s = substr($0, index($0, " ") + 1); if (s == t) { split($1, p, ","); print p[1], p[2]; exit } }' <<< "$screen")
    if [ -n "$pos" ]; then
      log "answered \"$answer\""
      "$ui" click "${pos% *}" "${pos#* }" > /dev/null
      return 0
    fi
  done
  return 1
}

answer_until() {
  local text=$1 deadline=$((SECONDS + $2))
  until "$ui" find "$text" > /dev/null 2>&1; do
    answer_once "${@:3}"
    [ "$SECONDS" -lt "$deadline" ] || return 1
    sleep 2
  done
}

launch() {
  local activity
  activity=$(adb shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$package" | tail -n 1 | tr -d '\r')
  adb shell am start -W -n "$activity"
}

census() {
  local deadline=$((SECONDS + 120)) up
  on_phone "echo $1 > pinned-request"
  while [ -n "$(on_phone "ls pinned-request 2> /dev/null")" ]; do
    [ "$SECONDS" -lt "$deadline" ] || { log "error: no census $1 in 120 s"; return 1; }
    sleep 2
  done
  read -r up _ < <(adb shell cat /proc/uptime | tr -d '\r')
  adb exec-out "run-as $package cat pinned-$1.json" > "$out/$1.json"
  adb shell "cat /proc/\$(pidof $package)/status" | tr -d '\r' | grep -E '^(VmRSS|VmHWM|Threads)' | sed "s/^/$1 /" >> "$out/proc.txt"
  log "census $1 at uptime $up: $(wc -c < "$out/$1.json") bytes"
}

log "phone: $(adb shell getprop ro.product.model | tr -d '\r'), Android $(adb shell getprop ro.build.version.release | tr -d '\r'), ABIs $(adb shell getprop ro.product.cpu.abilist | tr -d '\r'), $(adb shell nproc | tr -d '\r') cores, $(adb shell grep MemTotal /proc/meminfo | tr -d '\r')"
log "host: $(uname -srm), $(python3 --version 2>&1), $(nproc) cores"
adb logcat -G 16M > /dev/null 2>&1 || log "logcat buffer: not resized"

"$ui" start "$apk" NetworkSMPProxyMode=Never || fail "the app did not install or start"
adb shell dumpsys package "$package" | grep -E 'primaryCpuAbi|versionName|pkgFlags' | tr -d '\r' | tee -a "$out/run.log"
adb shell "run-as $package id" | tr -d '\r' | grep -q 'uid=' || fail "run-as does not reach the app's data"

answer_until "Get started" 180 || fail "no first onboarding screen"
"$ui" click-text "Get started" > /dev/null
"$ui" click-text "Enter profile name" 30 > /dev/null
"$ui" type citester > /dev/null
"$ui" wait citester 10 > /dev/null
"$ui" click-text "Create profile" > /dev/null
"$ui" wait "Continue" 60 > /dev/null || fail "no Your network screen"
"$ui" click-text "Continue" > /dev/null
answer_until "Talk to someone" 180 || fail "no chat list after onboarding"
log "onboarded"
"$ui" stop > /dev/null

on_phone "rm -f files_chat.db* files_agent.db* pinned-*"
to_phone "$data_dir/files_agent.db" "cat > files_agent.db"
t=$SECONDS
adb shell "cat /sdcard/devicefarm-data/files_chat.db | run-as $package sh -c 'cat > files_chat.db'"
log "files_chat.db in through run-as in $((SECONDS - t)) s: $(on_phone "ls -l files_chat.db files_agent.db" | tr '\n' ' ')"
[ "$(cut -c 1-64 "$data_dir/files_chat.db.sha256")" = "$(on_phone "sha256sum files_chat.db" | cut -c 1-64)" ] || fail "files_chat.db differs on the phone"
adb exec-out "run-as $package cat $prefs" > "$out/prefs.xml"
python3 "$here/prefs-edit.py" "$out/prefs.xml" -EncryptedDBPassphrase -InitializationVectorDBPassphrase string:NetworkSMPProxyMode=Never boolean:LANoticeShown=true > "$out/prefs-new.xml" || fail "the preferences were not edited"
to_phone "$out/prefs-new.xml" "cat > $prefs"
adb exec-out "run-as $package cat $prefs" | cmp -s - "$out/prefs-new.xml" || fail "the preferences on the phone are not what was written"

adb logcat -c
setsid adb logcat -v threadtime < /dev/null > "$out/logcat.txt" 2>&1 &
logcat=$!
launch | tr -d '\r' | tee -a "$out/run.log"
answer_until "Search or paste" 600 Back || fail "no chat list with the generated chats"
log "chat list shown"
"$ui" shot chat-list > /dev/null
sleep 90
census s1-started

read -r width height < <(adb shell wm size | tr -d '\r' | sed -n 's/^Physical size: \([0-9]*\)x\([0-9]*\)$/\1 \2/p')
opened=()
for _ in 1 2 3 4; do
  while read -r x y name; do
    [ "${#opened[@]}" -lt 10 ] || break
    [[ " ${opened[*]} " == *" $name "* ]] && continue
    "$ui" click "$x" "$y" > /dev/null
    sleep 5
    "$ui" shot "chat-${#opened[@]}" > /dev/null
    "$ui" key BACK > /dev/null
    sleep 2
    opened+=("$name")
    log "opened $name"
  done < <("$ui" text | python3 -c '
import sys
names = set(open(sys.argv[1], encoding="utf-8").read().split("\n"))
for line in sys.stdin:
    pos, _, text = line.rstrip("\n").partition(" ")
    if text in names and " " not in text:
        x, y = pos.split(",")
        print(x, y, text)' "$data_dir/names.txt")
  [ "${#opened[@]}" -lt 10 ] || break
  "$ui" scroll $((width / 2)) $((height * 6 / 10)) down 2 > /dev/null
  sleep 2
done
log "opened ${#opened[@]} chats"
census s2-chats
census s2-chats-again
sleep 60
census s3-idle

read -r up _ < <(adb shell cat /proc/uptime | tr -d '\r')
log "done at uptime $up"
kill "$logcat" 2> /dev/null
adb shell am force-stop "$package"
