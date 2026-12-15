#!/bin/bash

# One measured session of the desktop app on the data of prepare.sh, after one start that settles it (the first start
# of the app on these data), in three states, each ending with a snapshot (snapshot.sh):
#   s1  the chat list shown, then 60 s idle;
#   s2  ten chats opened one after another through the chat list's search, each scrolled up by a few pages: the nine
#       most recent generated groups that search finds alone, then the group Live, which stays open; then 30 s idle;
#   s3  <minutes> of the peers' messages (traffic.mjs): in Live every <group period> s, directly every <direct period> s;
#       then 30 s idle.
# A sampler records the resident size, the CPU time and the JVM's heap (jstat) every 10 s.
# Measurement options of the session, and none of the settling start:
#   JVM   -XX:NativeMemoryTracking=detail in the launcher's simplex.cfg (measured_start), -XX:+StartAttachListener
#         (the GHC runtime's SIGQUIT handler replaces the JVM's, by which jcmd attaches otherwise), -Xlog:gc* to gc.log
#   GHC   GHCRTS="-T -S<ghc-gc.txt> -l-agn -ol<core.eventlog> --eventlog-flush-interval=1": statistics, a line per GC, and
#         the eventlog of GC, heap and nonmoving census events
# Modes: observe and inspect (snapshot.sh); heaptrack: the app under heaptrack without NMT, states s1 and s2, then killed,
# so that heaptrack's output holds the allocations live at s2; copying: as observe, with the core's oldest generation
# on the copying collector, as on Windows (measurement-lib.sh); census: as copying, with a heap census by closure type
# (-hT, core.hp, copied into each snapshot), which the RTS refuses with the nonmoving collector, every 2 s of the RTS
# timer, which stops when the core is idle; each census is a major GC; trim: as observe, with the JVM trimming the
# native heap (glibc's malloc_trim) every 60 s (-XX:TrimNativeHeapInterval=60000).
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
    SIMPLEX_DB_TRACE="${db_trace:-}" \
    LD_LIBRARY_PATH="$app/lib/app/resources" \
    setsid sh -c "$wrapper" sh "$app/bin/simplex" < /dev/null >> "$out/app.log" 2>&1 &
  echo $! > "$UI_STATE/app.pid"
  if ! timeout 120 xdotool search --sync --onlyvisible --name '^SimpleX$' > "$UI_STATE/window"; then
    log "error: no app window after 120 s"
    tail -n 100 "$out/app.log"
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

# waits for the chat list, answering the prompts that can cover it
wait_chat_list() {
  local secs=$1 deadline=$((SECONDS + $1))
  while [ "$SECONDS" -lt "$deadline" ]; do
    "$ui" wait Live 60 && return 0
    "$ui" shot no-chat-list || true
    "$ui" click-text "Don't enable" 2 || true
    "$ui" click-text Disable 2 || true
    "$ui" key Escape || true
  done
  log "no chat list after $secs s"
  return 1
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
  if [ -f "$out/core.hp" ]; then
    cp "$out/core.hp" "$out/snapshots/$1/core.hp"
  fi
}

# Finds the chat by the chat list's search field, at search_x, search_y, opens it, and scrolls its messages up by three
# rounds of the wheel. The list also keeps the open chat in search results (filteredChats, ChatListView.kt:1603-1630).
open_chat() {
  local name=$1 n=$2 x y up up_end
  dismiss_crash
  "$ui" click "$search_x" "$search_y"
  "$ui" key ctrl+a
  "$ui" type "$name"
  sleep 2
  if ! read -r x y < <("$ui" text | python3 "$here/find-row.py" "$name"); then
    "$ui" shot "not-found-$n"
    log "error: no row of \"$name\""
    return 1
  fi
  read -r up _ < /proc/uptime
  "$ui" click "$x" "$y"
  sleep 3
  "$ui" shot "open-$n"
  for _ in 1 2 3; do
    "$ui" scroll 880 350 up 10
    sleep 2
  done
  read -r up_end _ < /proc/uptime
  "$ui" shot "scrolled-$n"
  log "chat $n: \"$name\" at $x,$y, uptime $up to $up_end"
}

# The app's "View crashed" alert (a duplicate key in the chat's item list, app.log), answered so that the session goes on
dismiss_crash() {
  if "$ui" find "View crashed" > /dev/null 2>&1; then
    "$ui" shot view-crashed
    log "view crashed: the alert answered"
    "$ui" click-text "OK" 5 || "$ui" key Escape
    sleep 1
  fi
}

# The chat console's window, behind the main window so that it covers nothing of the main window's screenshots.
hide_console() {
  timeout 60 xdotool search --sync --name '^Chat console$' > /dev/null || return 0
  xdotool windowactivate --sync "$(head -n 1 "$UI_STATE/window")" || true
}

# Sends a command through the chat console at <time>, in ms since the epoch: from 20 s before it, its window raised, its
# compose field clicked and emptied, the command typed and found in the field, at most three times; Return at <time>.
# The log lines have the time since boot, the clock of the core's trace (GHC.Clock, CLOCK_MONOTONIC), and the delay
# after <time>. The main window stays focused until then, as the app polls the subscriptions only while it is.
# Usage: console_cmd <command> <time>
console_cmd() {
  local w up X Y WIDTH HEIGHT attempt sent
  while [ "$(date +%s%3N)" -lt $(($2 - 20000)) ]; do sleep 0.2; done
  dismiss_crash
  if ! w=$(xdotool search --name '^Chat console$' | head -n 1); then
    log "error: no console window, not sent: $1"
    return 0
  fi
  for attempt in 1 2 3; do
    xdotool windowactivate --sync "$w" || true
    eval "$(xdotool getwindowgeometry --shell "$w")"
    # the compose field is above the console's bottom bar, left of its send button
    xdotool mousemove $((X + WIDTH / 2 - 30)) $((Y + HEIGHT - 86)) click 1
    sleep 0.5
    xdotool key ctrl+a BackSpace
    xdotool type --delay 20 -- "$1"
    if "$ui" text | python3 "$here/field-text.py" "$1" "$X" $((Y + HEIGHT - 110)) $((X + WIDTH)) $((Y + HEIGHT - 60)); then
      break
    fi
    "$ui" shot console-not-typed
    log "error: attempt $attempt: the console's field does not show \"$1\""
    if [ "$attempt" = 3 ]; then
      log "error: not sent: $1"
      hide_console
      return 0
    fi
  done
  while [ "$(date +%s%3N)" -lt "$2" ]; do sleep 0.02; done
  xdotool windowactivate --sync "$w" || true
  xdotool key Return
  read -r up _ < /proc/uptime
  sent=$(date +%s%3N)
  log "console at uptime $up: $1"
  log "console sent $((sent - $2)) ms after its time"
  sleep 3
  "$ui" shot console
  hide_console
}

# nine generated groups chosen by their data (pick-chats.py): unread items and an image on the opening screen, the
# most unread first; then Live, which stays open
open_chats() {
  local n=0 name
  read -r search_x search_y _ < <("$ui" find "Search or paste") || {
    log "error: no search field"
    return 1
  }
  while read -r name; do
    n=$((n + 1))
    open_chat "$name" "$n" < /dev/null || true
  done < "$out/chats.txt"
  open_chat Live 10 || true
  "$ui" click "$search_x" "$search_y"
  "$ui" key ctrl+a BackSpace
  sleep 2
  "$ui" shot chats-opened
}

java_measure="-XX:+StartAttachListener -Xlog:gc*:file=$out/gc.log:time,uptimemillis,level,tags:filecount=0"
if [ "$mode" = trim ]; then
  java_measure="$java_measure -XX:TrimNativeHeapInterval=60000"
fi
ghc_rts="-T -S$out/ghc-gc.txt -l-agn -ol$out/core.eventlog --eventlog-flush-interval=1"

case "$mode" in
  observe | inspect | trim) "$here/measurement-lib.sh" "$app" 2>&1 | tee -a "$out/session.log" ;;
  copying | census) "$here/measurement-lib.sh" "$app" copying 2>&1 | tee -a "$out/session.log" ;;
esac
python3 "$here/pick-chats.py" "$UI_STATE/data/simplex/simplex_v1_chat.db" 9 "$out/chats-stats.tsv" > "$out/chats.txt"
log "chats to open: $(tr '\n' ' ' < "$out/chats.txt")"
tee -a "$out/session.log" < "$out/chats-stats.tsv"
[ "$(wc -l < "$out/chats.txt")" -eq 9 ] || log "error: $(wc -l < "$out/chats.txt") chats, not 9"

# the prompts that a user of the app has answered long ago: delivery receipts (SimpleXAPI.kt:741), update checks and
# SimpleX Lock's notice
mkdir -p "$UI_STATE/config/simplex"
printf '%s\n' PrivacyDeliveryReceiptsSet=true AppUpdateNoticeShown=true LANoticeShown=true >> "$UI_STATE/config/simplex/settings.properties"
# trace and untraced: the chat console in its own window (DesktopApp.kt:215), to send the commands of state 3
if [ "$mode" = trace ] || [ "$mode" = untraced ]; then
  printf '%s\n' DeveloperTools=true TerminalAlwaysVisible=true >> "$UI_STATE/config/simplex/settings.properties"
fi

log "settling start"
mkdir -p "$out/settle"
UI_OUT=$out/settle start_app "" "" 'exec "$1"'
if [ "$mode" = trace ] || [ "$mode" = untraced ]; then
  hide_console
fi
UI_OUT=$out/settle wait_chat_list 600 || true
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

# NMT through the launcher's configuration, as jpackage passes its java-options to JLI_Launch, which sets NMT_LEVEL_<pid>
# itself; detail first, then summary, then none, each attempt recorded in nmt-level.txt
measured_start() {
  local rts=$1 level cfg=$app/lib/app/simplex.cfg
  cp "$cfg" "$out/simplex.cfg.orig"
  for level in detail summary off; do
    cp "$out/simplex.cfg.orig" "$cfg"
    [ "$level" = off ] || echo "java-options=-XX:NativeMemoryTracking=$level" >> "$cfg"
    if [ "$level" != off ]; then
      "$app/lib/runtime/bin/java" "-XX:NativeMemoryTracking=$level" -version 2>&1 | tee -a "$out/session.log" || true
    fi
    if start_app "$java_measure" "$rts" 'exec "$1"'; then
      echo "$level" > "$out/nmt-level.txt"
      log "started with NMT $level"
      return 0
    fi
    log "no start with NMT $level"
    "$ui" stop || true
  done
  return 1
}

log "measured start, mode $mode"
case "$mode" in
  observe | inspect | copying | trim)
    measured_start "$ghc_rts"
    ;;
  census)
    measured_start "$ghc_rts -hT -i2 -po$out/core"
    ;;
  heaptrack)
    start_app "$java_measure" "$ghc_rts" 'exec heaptrack -o "'"$out"'/heaptrack" "$1"'
    ;;
  trace)
    db_trace=$out/db-trace start_app "$java_measure" "$ghc_rts" 'exec "$1"'
    ;;
  untraced)
    start_app "$java_measure" "$ghc_rts" 'exec "$1"'
    ;;
esac
pid=$(app_pid)
log "app pid $pid"
sampler "$pid" &
sampler_pid=$!
if [ "$mode" = trace ] || [ "$mode" = untraced ]; then
  hide_console
fi
wait_chat_list 600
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
elif [ "$mode" = trace ] || [ "$mode" = untraced ]; then
  log "state 3: $minutes min of messages, bursts of 100 group messages every 120 s, chats opened meanwhile, from the second burst on a console command 0.3 s into each burst, and after each TTL command in a burst another one 50 s after the burst's start, before the traffic's end"
  mapfile -t group_items < <(python3 "$here/pick-groups.py" "$UI_STATE/data/simplex/simplex_v1_chat.db" 14)
  groups=("${group_items[@]%% *}")
  log "largest groups by items (id items): ${group_items[*]}"
  node "$here/traffic.mjs" 6002 "$work/state.json" "$minutes" "$group_period" "$direct_period" "$work/media/image-1.txt" 120 100 > "$out/traffic.log" 2>&1 &
  traffic=$!
  traffic_start=
  while [ -z "$traffic_start" ] && kill -0 "$traffic" 2> /dev/null; do
    sleep 0.1
    traffic_start=$(sed -n 's/^started at \([0-9]*\) ms$/\1/p' "$out/traffic.log")
  done
  burst=1
  n=0
  gap_cmd=
  while kill -0 "$traffic" 2> /dev/null; do
    while read -r name && kill -0 "$traffic" 2> /dev/null; do
      # a TTL command between bursts, on the group next in size to the one of the burst before, so that both run on
      # this runner (run 49467020699 compared them across runners)
      if [ -n "$gap_cmd" ] && [ $((gap_at - $(date +%s%3N))) -lt 70000 ]; then
        console_cmd "$gap_cmd" "$gap_at" < /dev/null
        gap_cmd=
      fi
      # the traffic's bursts start 60 s after it and follow every 120 s (traffic.mjs); the command is sent 0.3 s into
      # one, as the app received a burst's 100 messages within about 1 s of its start (run 49438572068)
      next=$((traffic_start + 60000 + burst * 120000))
      if [ $((next - $(date +%s%3N))) -lt 70000 ]; then
        burst=$((burst + 1))
        cycle=$(((burst - 2) / 3))
        case $(((burst - 2) % 3)) in
          0) cmd="/_read user 1" ;;
          1)
            cmd="/_ttl 1 #${groups[$((2 * cycle))]} 86400"
            gap_cmd="/_ttl 1 #${groups[$((2 * cycle + 1))]} 86400"
            gap_at=$((next + 50000))
            ;;
          2) cmd="/_get chat #${groups[$((10 + cycle % 4))]} count=50 search=coffee" ;;
        esac
        console_cmd "$cmd" $((next + 300)) < /dev/null
      fi
      n=$((n + 1))
      open_chat "$name" "s3-$n" < /dev/null || true
    done < <(cat "$out/chats.txt"; echo Live)
  done
  wait "$traffic" || log "traffic: status $?"
  cat "$out/traffic.log"
  sleep 30
  "$ui" shot state-3
  snapshot s3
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
