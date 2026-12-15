#!/bin/bash

# On a phone of AWS Device Farm, from its test host, with adb and without root: the probe, then the app's start as
# perf/start.sh measures it in the emulator.
#   probe   the phone and the host; run-as of the measurement build, which is debuggable; onboarding as
#           perf/device.sh onboard; the seeded agent database, the large chat database and the files put in through
#           run-as, with the preferences of perf/device.sh swap; adb reverse from the phone to a port of the host
#   starts  a first start that applies the migrations, the app compiled as Android does overnight (speed-profile), then
#           4 starts from the launcher, each until the app has written the output of /sql slow, 60 s after the chat
#           list shows rows; before each start evict (evict.c) drops the cached pages of the app's data, run through
#           run-as, and of its installed APK, libraries and compiled code, where the emulator drops all caches as root;
#           with <release apk>, 4 more starts of that build on the same data
# Per start, as start.sh: am.txt, logcat.txt, markers.txt, sql-slow.json, core-timing.txt, db-files.txt, a screenshot;
# <out dir>/<build>/start-<n> and <out dir>/<build>-release/start-<n> as start-report.py reads them.
# Usage: run.sh <apk> <data dir: files_chat.db, files_agent.db, app_files> <out dir> <build> [<release apk>]
# Without files_chat.db in the data dir, its files_chat.db.sha256 checks the database that Device Farm's extra data put
# on the phone (package.sh with EXTRA_DATA_ZIP).
# MODE=asm: today's and the assembly core's libraries of the APKs' ABI (ABI, armeabi-v7a by default) in dbbench, with
# key derivation and synthetic reads before the first start, then STARTS (4 by default) alternating start pairs, none
# begun STOP_AFTER seconds or later into the run, then the chat database's checks through dbbench unless BENCH=cpu.
# The app is exempted from battery optimization, so that its first start shows no system dialog.

set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
apk=$1
data_dir=$(cd "$2" && pwd)
mkdir -p "$3"
out=$(cd "$3" && pwd)
build=$4
release_apk=
if [ -n "${5:-}" ]; then
  release_apk=$(cd "$(dirname "$5")" && pwd)/$(basename "$5")
fi
package=chat.simplex.app
abi=${ABI:-armeabi-v7a}
prefs=shared_prefs/$package.SIMPLEX_APP_PREFS.xml
ui=$here/ui
export UI_OUT=$out/ui UI_STATE=$out/ui-state UI_DEVICE=phone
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

wait_marker() {
  local text=$1 deadline=$((SECONDS + $2)) pid=$3
  until adb logcat -d --pid="$pid" -s startmeasure:W | grep -F "$text" > /dev/null; do
    [ "${ANSWER:-}" = yes ] && answer_once Back
    if adb logcat -d --pid="$pid" -s startmeasure:W | grep -F "ok=false" > /dev/null; then
      log "error: the database did not open"
      return 1
    fi
    if ! adb shell "[ -d /proc/$pid ]"; then
      log "error: the app's process $pid ended"
      return 1
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
      log "error: no \"$text\" after $2 s"
      return 1
    fi
    sleep 5
  done
}

collect() {
  local dir=$1
  adb logcat -d -v threadtime > "$dir/logcat.txt" 2>&1
  adb logcat -d -s startmeasure:W > "$dir/markers.txt" 2>&1
  adb exec-out "run-as $package cat files/sql-slow.json" > "$dir/sql-slow.json" 2> /dev/null
  adb exec-out "run-as $package cat files/core-timing.txt" > "$dir/core-timing.txt" 2> /dev/null
  on_phone "rm -f files/sql-slow.json files/core-timing.txt files/chats.json"
  on_phone "ls -la" | grep files_ > "$dir/db-files.txt"
}

# installs <apk> over the installed build, keeping the app's data, as the same key signs both
reinstall() {
  adb install -r "$1" > "$2" 2>&1 || fail "adb install -r $1: $(tr '\n' ' ' < "$2")"
}

evict() {
  local installed
  installed=$(adb shell pm path "$package" | tr -d '\r' | sed -n 's/^package://p' | head -n 1)
  on_phone "./evict ." | tail -n 1
  adb shell "/data/local/tmp/evict ${installed%/*}" | tr -d '\r' | tail -n 1
}

# With <release apk>, the release build is installed after the eviction, which needs the debuggable build's run-as, and
# compiled as the debuggable one was; after the start the debuggable build is installed again to read the app's files.
# Usage: start <dir> <timeout> [<release apk>]
start() {
  local dir=$1 secs=$2 release=${3:-} status=0 pid
  mkdir -p "$dir"
  adb shell am force-stop "$package"
  sleep 2
  evict | tee "$dir/evict.txt"
  if [ -n "$release" ]; then
    reinstall "$release" "$dir/install.txt"
    adb shell dumpsys package "$package" | grep -E 'pkgFlags' | tr -d '\r' > "$dir/flags.txt"
    adb shell cmd package compile -m speed-profile -f "$package" > "$dir/compile.txt" 2>&1
  fi
  adb logcat -c
  launch | tr -d '\r' | tee "$dir/am.txt"
  pid=$(adb shell pidof "$package" | tr -d '\r' | awk '{ print $1 }')
  echo "pid $pid" > "$dir/pid.txt"
  if [ -n "$pid" ]; then
    wait_marker "sql slow written" "$secs" "$pid" || status=1
  else
    log "error: the app has no process after the launch"
    status=1
  fi
  adb exec-out screencap -p > "$dir/screen.png"
  adb shell am force-stop "$package"
  if [ -n "$release" ]; then
    reinstall "$apk" "$dir/install-back.txt"
  fi
  collect "$dir"
  log "$(basename "$dir"): $(grep -E 'TotalTime|WaitTime' "$dir/am.txt" | tr '\n' ' ')$(grep -o 'rows drawn.*' "$dir/markers.txt" | head -n 1)"
  return "$status"
}

log "phone: $(adb shell getprop ro.product.model | tr -d '\r'), Android $(adb shell getprop ro.build.version.release | tr -d '\r'), ABIs $(adb shell getprop ro.product.cpu.abilist | tr -d '\r'), $(adb shell nproc | tr -d '\r') cores, $(adb shell grep MemTotal /proc/meminfo | tr -d '\r')"
log "host: $(uname -srm), $(python3 --version 2>&1), $(adb version | head -n 1), $(nproc) cores, free disk $(df -h "$out" | awk 'NR == 2 { print $4 }')"
log "measurement build: Kotlin runs debuggable, so its times are not a release build's; the core's native code is the same"
adb shell cat /proc/cpuinfo > "$out/cpuinfo.txt" 2>&1
adb shell getprop > "$out/getprop.txt" 2>&1
adb logcat -G 16M > /dev/null 2>&1 || log "logcat buffer: not resized"

if [ "${MODE:-starts}" = asm ] && adb shell pm path "$package" | grep -q '^package:'; then
  log "installed before the run: $(adb shell dumpsys package "$package" | grep -m 1 -o 'signatures:\[[^]]*\]' | tr -d '\r'); uninstalled"
  adb uninstall "$package" > /dev/null
fi
"$ui" start "$apk" || fail "the app did not install or start"
log "battery optimization: $(adb shell dumpsys deviceidle whitelist +$package | tr -d '\r')"
adb shell dumpsys package "$package" | grep -E 'primaryCpuAbi|versionName|pkgFlags' | tr -d '\r' | tee -a "$out/run.log"
if adb shell "run-as $package id" | tr -d '\r' | tee -a "$out/run.log" | grep -q 'uid='; then
  log "run-as: works"
else
  fail "run-as does not reach the app's data"
fi

"$ui" wait "Get started" 180 > /dev/null || fail "no first onboarding screen"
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

on_phone "rm -f files_chat.db* files_agent.db* && rm -rf files/app_files && mkdir -p files"
for db in files_agent.db files_chat.db; do
  t=$SECONDS
  if [ -f "$data_dir/$db" ]; then
    to_phone "$data_dir/$db" "cat > $db"
  else
    adb shell "cat /sdcard/devicefarm-data/$db | run-as $package sh -c 'cat > $db'"
  fi
  log "$db in through run-as in $((SECONDS - t)) s: $(on_phone "ls -l $db")"
done
if [ -f "$data_dir/files_chat.db" ]; then
  host_sum=$(sha256sum "$data_dir/files_chat.db" | cut -c 1-64)
else
  host_sum=$(cut -c 1-64 "$data_dir/files_chat.db.sha256")
fi
phone_sum=$(on_phone "sha256sum files_chat.db" | cut -c 1-64)
[ "$host_sum" = "$phone_sum" ] || fail "files_chat.db differs on the phone: $phone_sum, not $host_sum"
log "files_chat.db on the phone has the package's SHA-256"
tar -C "$data_dir" -cf "$out/app_files.tar" app_files
to_phone "$out/app_files.tar" "cd files && tar -xf -"
rm -f "$out/app_files.tar"
log "app_files: $(on_phone "ls files/app_files | wc -l") files"
adb exec-out "run-as $package cat $prefs" > "$out/prefs.xml"
python3 "$here/prefs-edit.py" "$out/prefs.xml" -EncryptedDBPassphrase -InitializationVectorDBPassphrase string:NetworkSMPProxyMode=Never boolean:LANoticeShown=true > "$out/prefs-new.xml" || fail "the preferences were not edited"
to_phone "$out/prefs-new.xml" "cat > $prefs"
adb exec-out "run-as $package cat $prefs" | cmp -s - "$out/prefs-new.xml" || fail "the preferences on the phone are not what was written"
log "preferences as perf/device.sh swap writes them"

adb push "$here/evict" /data/local/tmp/evict > /dev/null
adb shell chmod 755 /data/local/tmp/evict
adb shell "cat /data/local/tmp/evict | run-as $package sh -c 'cat > evict && chmod 700 evict'"
on_phone "cat files_chat.db > /dev/null"
log "cache eviction, after a read of files_chat.db: $(evict | tr '\n' ' ')"
log "cache eviction, again: $(evict | tr '\n' ' ')"
s=$(date +%s%N)
on_phone "cat files_chat.db > /dev/null"
cold=$((($(date +%s%N) - s) / 1000000))
s=$(date +%s%N)
on_phone "cat files_chat.db > /dev/null"
log "read of files_chat.db: $cold ms after the eviction, $((($(date +%s%N) - s) / 1000000)) ms again"

python3 - "$out/reverse.txt" << 'EOF' &
import socket
import sys

s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 5223))
s.listen(1)
s.settimeout(30)
try:
    c, _ = s.accept()
    c.settimeout(10)
    c.sendall(b"probe-from-host\n")
    got = b""
    while True:
        b = c.recv(100)
        if not b:
            break
        got += b
    result = "accepted, received %d bytes: %s" % (len(got), got.decode(errors="replace").strip())
except Exception as e:
    result = "error: %s" % e
open(sys.argv[1], "w").write(result)
EOF
listener=$!
sleep 1
adb reverse tcp:5223 tcp:5223 2>&1 | tee -a "$out/run.log"
log "adb reverse, the phone's side: $(adb shell '(echo probe-from-phone; sleep 2) | timeout 6 toybox nc 127.0.0.1 5223; echo " nc exit $?"' 2>&1 | tr -d '\r' | tr '\n' ' ')"
wait "$listener"
log "adb reverse, the host's side: $(cat "$out/reverse.txt")"
adb reverse --remove-all

# The chat console: the profile image of the chat list's toolbar, Settings, the app version item, Developer tools, Chat
# console (SettingsView.kt, VersionInfoView.kt, DeveloperView.kt); the command typed, sent, and its time since boot,
# the trace's clock, logged; back to the chat list, one screen at a time.
console_cmd() {
  local version ax ay fx fy up
  version="$(adb shell dumpsys package "$package" | tr -d '\r' | sed -n 's/.*versionName=\(.*\)$/\1/p' | head -n 1) ($(adb shell dumpsys package "$package" | tr -d '\r' | sed -n 's/.*versionCode=\([0-9]*\).*/\1/p' | head -n 1))"
  read -r ax ay < <("$ui" text | python3 -c '
import re, sys
found = []
for line in sys.stdin:
    m = re.match(r"^(\d+),(\d+) profile image( placeholder)?$", line.rstrip("\n"))
    if m:
        found.append((int(m.group(2)), int(m.group(1))))
y, x = max(found) if found else (1540, 60)
print(x, y)')
  "$ui" click "$ax" "$ay"
  "$ui" click-text "Settings" 10 || return 1
  for _ in 1 2 3 4 5 6; do
    "$ui" find "$version" > /dev/null 2>&1 && break
    "$ui" scroll 360 1200 down 1
  done
  "$ui" click-text "$version" 10 || return 1
  "$ui" click-text "Developer tools" 10 || return 1
  "$ui" click-text "Chat console" 10 || return 1
  read -r fx fy < <("$ui" tree | python3 -c '
import re, sys
for line in sys.stdin:
    m = re.match(r"^EditText .* at (\d+),(\d+) size (\d+)x(\d+)", line)
    if m:
        l, t, w, h = map(int, m.groups())
        print(l + w // 2, t + h // 2)
        sys.exit(0)
sys.exit(1)') || return 1
  "$ui" click "$fx" "$fy"
  "$ui" type "$1" || return 1
  if adb shell dumpsys input_method | grep -q 'mInputShown=true'; then
    "$ui" key BACK
    sleep 1
  fi
  "$ui" click-text "Send" 3 2> /dev/null || "$ui" key ENTER
  read -r up _ < <(adb shell cat /proc/uptime | tr -d '\r')
  log "console at uptime $up: $1"
}

# Waits until the chat console shows a response newer than the newest echo of a command sent at or after a time of the
# phone's clock (HH:MM:SS; the console lists its newest line first), then 30 s for the database trace's writer, which
# flushes its file after each batch of records (simplexmq's DB.hs), and prints the response's time and text.
# Usage: fd_response <since> <command prefix> <timeout s>
fd_response() {
  local since=$1 cmd=$2 deadline=$((SECONDS + $3)) t
  while [ "$SECONDS" -lt "$deadline" ]; do
    t=$("$ui" text 2> /dev/null | awk -v s="$since" -v c="$cmd" '
      $3 == "<" && $2 >= s && !r { r = $0 }
      $3 == ">" && $2 >= s && index($0, c) { if (r) { sub(/^[^ ]+ /, "", r); print r }; exit }')
    [ -n "$t" ] && break
    sleep 5
  done
  [ -n "$t" ] || return 1
  sleep 30
  echo "$t"
}

# One removal: the databases restored from the copy, the deletion mode in files/full-delete-mode, the data evicted
# (cold) or read into the cache (warm), a start to the chat list, the command through the chat console 60 s later, and
# the trace and logcat pulled once the console shows the response.
# Usage: fd_measure <mode> <cold|warm> <group> <member>
fd_measure() {
  local mode=$1 cache=$2 dir="$out/fd-$1-$2" since resp
  mkdir -p "$dir"
  adb shell am force-stop "$package"
  sleep 2
  on_phone "for d in chat agent; do rm -f files_\$d.db-journal; cp fd-copy-\$d.db files_\$d.db; if [ -f fd-copy-\$d.db-journal ]; then cp fd-copy-\$d.db-journal files_\$d.db-journal; fi; done; rm -rf files/db-trace; printf %s $mode > files/full-delete-mode"
  if [ "$cache" = cold ]; then
    log "$mode $cache: eviction: $(evict | tr '\n' ' ')"
  else
    log "$mode $cache: read: $(on_phone "time cat files_chat.db files_agent.db > /dev/null" 2>&1 | tr '\n' ' ')"
  fi
  adb logcat -c
  launch | tr -d '\r' > "$dir/am.txt"
  answer_until "Search or paste" 600 Back || { log "error: $mode $cache: no chat list"; return 1; }
  sleep 60
  since=$(adb shell date +%H:%M:%S | tr -d '\r')
  console_cmd "/_remove #$3 $4 messages=on" || { log "error: $mode $cache: the console command was not sent"; return 1; }
  if resp=$(fd_response "$since" "/_remove #$3" 900); then
    log "$mode $cache: response $resp"
  else
    log "error: $mode $cache: no response in 900 s"
  fi
  "$ui" shot "fd-$mode-$cache" > /dev/null
  adb logcat -d -v threadtime > "$dir/logcat.txt" 2>&1
  adb shell am force-stop "$package"
  sleep 2
  adb exec-out "run-as $package tar -cf - files/db-trace" > "$dir/db-trace.tar"
  log "$mode $cache: trace: $(tar -tvf "$dir/db-trace.tar" 2>&1 | tr '\n' ' ')"
}

# A channel member removed with their messages under full delete (gen-large.py with FULL_DELETE_ITEMS; its group, the
# member and the member's items are in full-delete.txt, from gen-large.py's output, as the host's SQLite cannot read
# the schema), with each deletion mode of the measurement core (files/full-delete-mode: per-item, in-lists,
# in-lists-txn-500, in-lists-txn-100), cold and warm, on the same data: a start to the chat list with 3 minutes for the
# cleanup's first pass, a copy of the databases, then one removal per mode and cache state from that copy.
full_delete() {
  local group member items mode cache
  read -r group member items < "$data_dir/full-delete.txt" || fail "no $data_dir/full-delete.txt"
  log "full delete: group $group, member $member with $items items"
  adb shell am force-stop "$package"
  launch | tr -d '\r' > "$out/fd-settle-am.txt"
  answer_until "Search or paste" 600 Back || fail "no chat list in the settling start"
  sleep 180
  adb shell am force-stop "$package"
  sleep 2
  on_phone "for d in chat agent; do cp files_\$d.db fd-copy-\$d.db; rm -f fd-copy-\$d.db-journal; if [ -f files_\$d.db-journal ]; then cp files_\$d.db-journal fd-copy-\$d.db-journal; fi; done; ls -la" | grep -E 'fd-copy|files_' | tee -a "$out/run.log"
  for mode in ${FD_MODES:-per-item in-lists in-lists-txn-500 in-lists-txn-100}; do
    for cache in cold warm; do
      fd_measure "$mode" "$cache" "$group" "$member"
    done
  done
  read -r up _ < <(adb shell cat /proc/uptime | tr -d '\r')
  log "done at uptime $up"
}

bench_on_phone() {
  local dir
  dir=$(awk '{ print $3 }' <<< "$1")
  on_phone "LD_LIBRARY_PATH=\$PWD/$dir ./dbbench $1" | tee -a "$out/bench.tsv"
}

# The libraries of each core in bench/<name>: today's and the assembly core's from their release APKs, and with
# <data dir>/pr-core the pull request's libsimplex.so and libsupport.so, with today's libapp-lib.so.
asm_setup() {
  local name lib_apk lib
  for name in today asm; do
    lib_apk=$release_apk
    [ "$name" = asm ] && lib_apk=$asm_apk
    rm -rf "$out/lib-$name"
    mkdir -p "$out/lib-$name"
    unzip -o -q "$lib_apk" "lib/$abi/libsimplex.so" "lib/$abi/libsupport.so" "lib/$abi/libapp-lib.so" -d "$out/lib-$name" || fail "no core libraries in $lib_apk"
    lib=$out/lib-$name/lib/$abi
    log "$name libsimplex.so: $(sha256sum "$lib/libsimplex.so" | cut -c 1-64)"
    to_phone "$lib/libsimplex.so" "mkdir -p bench/$name && cat > bench/$name/libsimplex.so"
    to_phone "$lib/libsupport.so" "cat > bench/$name/libsupport.so"
    to_phone "$lib/libapp-lib.so" "cat > bench/$name/libapp-lib.so"
    rm -rf "$out/lib-$name"
  done
  if [ -d "$data_dir/pr-core" ]; then
    log "pr libsimplex.so: $(sha256sum "$data_dir/pr-core/libsimplex.so" | cut -c 1-64)"
    to_phone "$data_dir/pr-core/libsimplex.so" "mkdir -p bench/pr && cat > bench/pr/libsimplex.so"
    to_phone "$data_dir/pr-core/libsupport.so" "cat > bench/pr/libsupport.so"
    on_phone "cp bench/today/libapp-lib.so bench/pr/"
    cores+=(pr)
  fi
  to_phone "$here/dbbench" "cat > dbbench && chmod 700 dbbench"
  on_phone "ls -l dbbench bench/*" | tee -a "$out/run.log"
  for name in "${cores[@]}"; do
    bench_on_phone "check-$name -1 bench/$name info files_chat.db $db_key"
    bench_on_phone "check-$name -1 bench/$name info files_agent.db $db_key"
  done
  grep -q '^error' "$out/bench.tsv" && fail "dbbench did not open the databases with the key"
  [ "$(grep -c $'\tinfo\tpage_count=' "$out/bench.tsv")" = $((2 * ${#cores[@]})) ] || fail "dbbench did not read the page counts of both databases with each core"
  bench_on_phone "check-today -1 bench/today scan files_chat.db $db_key \"SELECT count(*) FROM chat_items\""
}

asm_prep() {
  local dir=$out/prep pid deadline entered
  mkdir -p "$dir"
  adb shell am force-stop "$package"
  sleep 2
  adb logcat -c
  launch | tr -d '\r' > "$dir/am.txt"
  "$ui" wait "Encrypted database" 240 > /dev/null || fail "no passphrase screen at the first start"
  "$ui" shot passphrase > /dev/null
  "$ui" click-text "Enter passphrase" 10 > /dev/null || log "no passphrase field by its placeholder; typing into the focused field"
  adb shell input text "$db_key"
  sleep 1
  "$ui" key ENTER > /dev/null
  sleep 5
  if "$ui" find "Encrypted database" > /dev/null 2>&1; then
    "$ui" shot passphrase-after-enter > /dev/null
    "$ui" click-text "Save passphrase and open chat" 10 > /dev/null || fail "no button to open the chat"
  fi
  pid=$(adb shell pidof "$package" | tr -d '\r' | awk '{ print $1 }')
  entered=$SECONDS
  deadline=$((SECONDS + 600))
  until adb logcat -d --pid="$pid" -s startmeasure:W | grep -F "sql slow written" > /dev/null; do
    answer_once Back
    adb shell "[ -d /proc/$pid ]" || fail "the app's process $pid ended in the first start"
    [ "$SECONDS" -lt "$deadline" ] || fail "no output of /sql slow in the first start"
    if [ $((SECONDS - entered)) -gt 60 ] && "$ui" find "Encrypted database" > /dev/null 2>&1; then
      "$ui" shot passphrase-refused > /dev/null
      fail "the passphrase screen stays 60 s after the passphrase"
    fi
    sleep 5
  done
  adb exec-out screencap -p > "$dir/screen.png"
  adb shell am force-stop "$package"
  collect "$dir"
  log "first start: $(grep -o 'db open end.*' "$dir/markers.txt" | tr '\n' ' ')$(grep -o 'rows drawn.*' "$dir/markers.txt" | head -n 1)"
}

asm_starts() {
  local i variant variant_apk failed=0
  for i in $(seq "${STARTS:-4}"); do
    if [ -n "${STOP_AFTER:-}" ] && [ "$SECONDS" -ge "$STOP_AFTER" ]; then
      log "starts stopped before pair $i, at $SECONDS s of the run"
      break
    fi
    for variant in release release-asm; do
      variant_apk=$release_apk
      [ "$variant" = release-asm ] && variant_apk=$asm_apk
      if start "$out/$build-$variant/start-$i" 300 "$variant_apk"; then
        failed=0
      else
        failed=$((failed + 1))
        log "error: $build-$variant start $i did not complete"
      fi
      [ "$failed" -lt 2 ] || fail "two starts in a row did not complete"
    done
  done
}

# Key derivation and synthetic page reads of each core, pinned to the slowest and to the fastest CPU.
asm_bench_cpu() {
  local little big name cpu
  read -r little big < <(adb shell 'for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "${c##*cpu} $(cat $c/cpufreq/cpuinfo_max_freq)"; done' | tr -d '\r' | sort -k2,2n -k1,1n | awk 'NR == 1 { l = $1 } { b = $1 } END { print l, b }')
  log "bench: little cpu $little, big cpu $big"
  adb shell am force-stop "$package"
  on_phone "mkdir -p benchtmp"
  for name in "${cores[@]}"; do
    for cpu in "$little" "$big"; do
      bench_on_phone "$name-cpu$cpu $cpu bench/$name open files_agent.db $db_key 3"
      bench_on_phone "$name-cpu$cpu $cpu bench/$name synthetic benchtmp $db_key 2048 5"
    done
  done
  on_phone "rm -rf benchtmp"
}

# The chat database's integrity check and an index scan, cold and warm, then the chat list and chat opening through the
# core, in two rounds.
asm_bench_db() {
  local name round
  adb shell am force-stop "$package"
  for name in today asm; do
    log "bench $name: $(on_phone "./evict files_chat.db" | tail -n 1)"
    bench_on_phone "$name-cold -1 bench/$name integrity files_chat.db $db_key"
    bench_on_phone "$name-warm -1 bench/$name integrity files_chat.db $db_key"
    log "bench $name: $(on_phone "./evict files_chat.db" | tail -n 1)"
    bench_on_phone "$name-cold -1 bench/$name scan files_chat.db $db_key \"SELECT count(*) FROM chat_items\""
    bench_on_phone "$name-warm -1 bench/$name scan files_chat.db $db_key \"SELECT count(*) FROM chat_items\""
  done
  for round in 1 2; do
    for name in today asm; do
      log "bench core $name: $(on_phone "./evict files_chat.db files_agent.db" | tail -n 1)"
      bench_on_phone "$name-core$round -1 bench/$name core files $db_key \"/_get chats 1 pcc=on\" \"/_start main=off snd_files=off\" \"/_get chat #{group} initial=75\" \"/_get chat @{contact} initial=75\" \"/_get chat #{group} initial=75\" \"/_get chat @{contact} initial=75\" \"/_get chats 1 pcc=on\""
    done
  done
}

if [ "${MODE:-starts}" = asm ]; then
  db_key=${DB_KEY:?the passphrase of the databases}
  asm_apk=$(cd "$(dirname "${ASM_APK:?the release APK with the other core}")" && pwd)/$(basename "$ASM_APK")
  cores=(today asm)
  asm_setup
  asm_bench_cpu
  asm_prep
  log "compile: $(adb shell cmd package compile -m speed-profile -f "$package" 2>&1 | tr -d '\r' | tr '\n' ' ')"
  adb shell dumpsys package "$package" | grep -E -A 4 'Dexopt state' | tr -d '\r' > "$out/$build-dexopt.txt"
  asm_starts
  [ "${BENCH:-all}" = cpu ] || asm_bench_db
  python3 "$here/start-report.py" "$out" "$build-release" "$build-release-asm" > "$out/start-report.md" 2>&1 || log "error: start-report.py failed"
  log "done"
  exit 0
fi

if [ "${MODE:-starts}" = full-delete ]; then
  full_delete
  exit 0
fi

ANSWER=yes start "$out/prep" 1800 || fail "the first start with the large database did not reach the output of /sql slow"
log "compile: $(adb shell cmd package compile -m speed-profile -f "$package" 2>&1 | tr -d '\r' | tr '\n' ' ')"
adb shell dumpsys package "$package" | grep -E -A 4 'Dexopt state' | tr -d '\r' > "$out/$build-dexopt.txt"
for i in 1 2 3 4; do
  start "$out/$build/start-$i" 600 || log "error: $build start $i did not complete"
done
builds=("$build")
if [ -n "$release_apk" ]; then
  for i in 1 2 3 4; do
    start "$out/$build-release/start-$i" 600 "$release_apk" || log "error: $build-release start $i did not complete"
  done
  log "release build: $(head -n 1 "$out/$build-release/start-1/flags.txt")"
  builds+=("$build-release")
fi
python3 "$here/start-report.py" "$out" "${builds[@]}" > "$out/start-report.md" 2>&1 || log "error: start-report.py failed"
log "done"
