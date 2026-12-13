#!/bin/bash

# One measured session of the desktop app on the data of prepare.sh, after one start that settles it (the first start
# of the app on these data), in three states, each ending with a snapshot (snapshot.sh):
#   s1  the chat list shown, then 60 s idle;
#   s2  ten chats opened one after another, each scrolled up by a few pages: nine of the generated chats nearest the
#       top of the chat list, then the group Live, which stays open; then 30 s idle;
#   s3  <minutes> of the peers' messages (traffic.mjs): in Live every <group period> s, directly every <direct period> s;
#       then 30 s idle.
# A sampler records the resident size, the CPU time and the JVM's heap (jstat) every 10 s.
# Measurement options of the session, and none of the settling start:
#   JVM   -XX:NativeMemoryTracking=detail (with NMT_LEVEL_<pid>, which JDK 17 requires of a launcher other than java),
#         -XX:+StartAttachListener (the GHC runtime's SIGQUIT handler replaces the JVM's, by which jcmd attaches
#         otherwise), -Xlog:gc* to gc.log
#   GHC   GHCRTS="-T -S<ghc-gc.txt> -l-agn -ol<core.eventlog> --eventlog-flush-interval=1": statistics, a line per GC, and
#         the eventlog of GC, heap and nonmoving census events
# Modes: observe and inspect (snapshot.sh); heaptrack: the app under heaptrack without NMT, states s1 and s2, then killed,
# so that heaptrack's output holds the allocations live at s2; copying: as observe, with the core's oldest generation
# on the copying collector, as on Windows (copying-lib.sh), and a heap census by closure type every 60 s
# (-hT -i60, core.hp), which the RTS refuses with the nonmoving collector.
# Usage: scripts/ci/desktop-memory/session.sh <app dir> <work dir> <out dir> <mode> <minutes> <group period> <direct period>

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
app=$(cd "$1" && pwd)
work=$(cd "$2" && pwd)
mkdir -p "$3"
out=$(cd "$3" && pwd)
mode=$4
minutes=$5
group_period=$6
direct_period=$7
export UI_OUT=$out/screens
export UI_STATE=$work/ui
export DISPLAY=:99
ui=$here/../desktop-linux/ui
mkdir -p "$UI_OUT" "$UI_STATE/config" "$UI_STATE/tmp" "$UI_STATE/data"
if [ ! -d "$UI_STATE/data/simplex" ]; then
  mv "$work/app/data/simplex" "$UI_STATE/data/simplex"
fi

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$out/session.log"
}

# ui start's display, window manager and environment, with the measurement's additions
start_app() {
  local java_opts=$1 ghc_rts=$2 wrapper=$3
  setsid Xvfb "$DISPLAY" -screen 0 1440x900x24 -nolisten tcp < /dev/null > "$out/xvfb.log" 2>&1 &
  echo $! > "$UI_STATE/xvfb.pid"
  for _ in $(seq 20); do
    xdotool getdisplaygeometry > /dev/null 2>&1 && break
    sleep 0.5
  done
  setsid openbox --sm-disable < /dev/null > "$out/openbox.log" 2>&1 &
  echo $! > "$UI_STATE/openbox.pid"
  XDG_DATA_HOME="$UI_STATE/data" \
    XDG_CONFIG_HOME="$UI_STATE/config" \
    JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=$UI_STATE/tmp -Dskiko.renderApi=SOFTWARE $java_opts" \
    GHCRTS="$ghc_rts" \
    LD_LIBRARY_PATH="$app/lib/app/resources" \
    setsid sh -c "$wrapper" sh "$app/bin/simplex" < /dev/null >> "$out/app.log" 2>&1 &
  echo $! > "$UI_STATE/app.pid"
  if ! timeout 180 xdotool search --sync --onlyvisible --name '^SimpleX$' > "$UI_STATE/window"; then
    log "error: no app window after 180 s"
    return 1
  fi
}

# the app's process: the launcher's, or with heaptrack the child it starts
app_pid() {
  if [ "$mode" = heaptrack ]; then
    pgrep -f "^$app/bin/simplex" | head -n 1
  else
    cat "$UI_STATE/app.pid"
  fi
}

cpu_ticks() {
  awk '{ print $14 + $15 }' "/proc/$1/stat"
}

# waits until the app uses under 5% of a CPU over 20 s, at most <secs>
wait_idle() {
  local pid=$1 secs=$2 deadline=$((SECONDS + $2)) a b
  while [ "$SECONDS" -lt "$deadline" ]; do
    a=$(cpu_ticks "$pid")
    sleep 20
    b=$(cpu_ticks "$pid")
    if [ $((b - a)) -lt 100 ]; then
      log "idle: $((b - a)) ticks in 20 s"
      return 0
    fi
    log "busy: $((b - a)) ticks in 20 s"
  done
  log "not idle after $secs s"
}

sampler() {
  local pid=$1
  echo "epoch,rss_kb,anon_kb,file_kb,shmem_kb,swap_kb,threads,cpu_ticks,jstat" > "$out/samples.csv"
  while kill -0 "$pid" 2> /dev/null; do
    printf '%s,%s,%s,%s\n' "$(date +%s)" \
      "$(awk '/^(VmRSS|RssAnon|RssFile|RssShmem|VmSwap|Threads):/ { printf "%s,", $2 }' "/proc/$pid/status" | sed 's/,$//')" \
      "$(cpu_ticks "$pid")" \
      "$("$JAVA_HOME/bin/jstat" -gc "$pid" 2> /dev/null | tail -n 1 | tr -s ' ' ' ' | sed 's/^ //')" >> "$out/samples.csv" || true
    sleep 10
  done
}

snapshot() {
  log "snapshot $1"
  "$here/snapshot.sh" "$(app_pid)" "$out/snapshots" "$1" "$mode" 2>&1 | tee -a "$out/session.log"
}

# Opens the chat of the list row at y, and scrolls its messages up by three rounds of the mouse wheel.
open_chat() {
  local y=$1 name=$2
  "$ui" click 150 "$y"
  sleep 3
  "$ui" shot "open-$name"
  for _ in 1 2 3; do
    "$ui" scroll 880 350 up 10
    sleep 2
  done
  "$ui" shot "scrolled-$name"
}

open_chats() {
  local opened=" " count=0 y kind title key rounds=0
  while [ "$count" -lt 9 ] && [ "$rounds" -lt 12 ]; do
    rounds=$((rounds + 1))
    "$ui" text | python3 "$here/rows.py" > "$out/rows-$rounds.txt" || true
    while IFS=$'\t' read -r y kind title; do
      key=$(tr -cd '[:alnum:]' <<< "$title" | tr '[:upper:]' '[:lower:]')
      [ "$kind" = older ] && [ -n "$key" ] || continue
      case "$opened" in *" $key "*) continue ;; esac
      [ "$count" -lt 9 ] || break
      count=$((count + 1))
      opened="$opened$key "
      log "chat $count: \"$title\" at y $y"
      open_chat "$y" "$count-$key" < /dev/null
    done < "$out/rows-$rounds.txt"
    [ "$count" -lt 9 ] || break
    "$ui" scroll 195 400 down 5
    sleep 2
  done
  log "opened $count generated chats"
  "$ui" scroll 195 400 up 60
  sleep 2
  "$ui" shot list-top
  read -r _ y _ < <("$ui" find Live) || {
    log "error: no Live in the chat list"
    return 1
  }
  log "chat 10: Live at y $y"
  open_chat "$y" "10-live"
}

java_measure="-XX:+StartAttachListener -Xlog:gc*:file=$out/gc.log:time,uptimemillis,level,tags:filecount=0"
ghc_rts="-T -S$out/ghc-gc.txt -l-agn -ol$out/core.eventlog --eventlog-flush-interval=1"

if [ "$mode" = copying ]; then
  "$here/copying-lib.sh" "$app" 2>&1 | tee -a "$out/session.log"
fi

log "settling start"
mkdir -p "$out/settle"
UI_OUT=$out/settle start_app "" "" 'exec "$1"'
"$ui" wait Live 600 || "$ui" shot settle-no-live
settle_pid=$(cat "$UI_STATE/app.pid")
UI_OUT=$out/settle "$ui" shot settle-chat-list
# whether jcmd attaches to the app as released: the GHC runtime installs its SIGQUIT handler when the core starts
timeout 60 "$JAVA_HOME/bin/jcmd" "$settle_pid" VM.version > "$out/settle/jcmd-attach.txt" 2>&1 || echo "jcmd: status $?" >> "$out/settle/jcmd-attach.txt"
log "jcmd without StartAttachListener: $(tail -n 1 "$out/settle/jcmd-attach.txt")"
wait_idle "$settle_pid" 900
UI_OUT=$out/settle "$ui" key Escape
UI_OUT=$out/settle "$ui" shot settle-idle
"$ui" stop
cp -r "$UI_STATE/config" "$out/settle/config"

log "measured start, mode $mode"
case "$mode" in
  observe | inspect)
    start_app "-XX:NativeMemoryTracking=detail $java_measure" "$ghc_rts" 'export NMT_LEVEL_$$=detail; exec "$1"'
    ;;
  copying)
    start_app "-XX:NativeMemoryTracking=detail $java_measure" "$ghc_rts -hT -i60 -po$out/core" 'export NMT_LEVEL_$$=detail; exec "$1"'
    ;;
  heaptrack)
    start_app "$java_measure" "$ghc_rts" 'exec heaptrack -o "'"$out"'/heaptrack" "$1"'
    ;;
esac
pid=$(app_pid)
log "app pid $pid"
sampler "$pid" &
sampler_pid=$!
"$ui" wait Live 600
"$ui" shot chat-list
log "state 1: chat list shown, 60 s idle"
sleep 60
snapshot s1

log "state 2: ten chats"
open_chats
sleep 30
snapshot s2

if [ "$mode" = heaptrack ]; then
  log "heaptrack: the app killed at s2"
  kill -KILL "$pid"
  sleep 10
else
  log "state 3: $minutes min of messages"
  node "$here/traffic.mjs" 6002 "$work/state.json" "$minutes" "$group_period" "$direct_period" "$work/media/image-1.txt" > "$out/traffic.log" 2>&1 &
  traffic=$!
  sleep $((minutes * 30))
  "$ui" shot traffic-half
  wait "$traffic" || log "traffic: status $?"
  cat "$out/traffic.log"
  sleep 30
  "$ui" shot state-3
  snapshot s3
fi

kill "$sampler_pid" 2> /dev/null || true
"$ui" stop || true
log "session done"
