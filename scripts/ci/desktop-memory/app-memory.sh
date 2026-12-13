#!/bin/bash

# The memory of the SimpleX desktop app on this machine, split as the CI measurement splits it (README.md here).
#
#   app-memory.sh launch <dir>     quits SimpleX and starts it again with the measurement's options, writing the JVM's GC
#                                  log and the core's GC eventlog to <dir>; use the app as usual afterwards
#   app-memory.sh snapshot <dir>   takes a snapshot of the running app into <dir>/snapshot-<time> and prints the table
#
# A snapshot needs sudo: vmmap and footprint on macOS, smaps and pagemap on Linux, for a process with the hardened runtime
# or of another session. Without launch, it splits what the system sees: libraries, malloc, graphics, the core's heap;
# the JVM's split needs the options of launch and a JDK 17 or newer for jcmd (JAVA_HOME, /usr/libexec/java_home or PATH),
# since the core's runtime replaces the JVM's SIGQUIT handler, by which jcmd attaches otherwise.
# Measurement options and their cost: the JVM's Native Memory Tracking (its own memory is a row of the table, and each
# JVM malloc is 16 bytes larger), its attach listener (a thread), the GC log; the core's GHCRTS="-T -l-agn -ol...":
# statistics and an eventlog of GC events in a 2 MB buffer per capability plus one.

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
os=$(uname -s)
cmd=${1:-}
mkdir -p "${2:?usage: app-memory.sh launch|snapshot <dir>}"
dir=$(cd "$2" && pwd)

case "$os" in
  Darwin)
    bin=${SIMPLEX_APP:-/Applications/SimpleX.app}/Contents/MacOS/SimpleX
    pattern="SimpleX.app/Contents/MacOS/SimpleX"
    ;;
  Linux)
    bin=${SIMPLEX_APP:-/opt/simplex}/bin/simplex
    pattern="/bin/simplex$"
    ;;
  *)
    echo "unsupported system: $os"
    exit 1
    ;;
esac

app_pid() {
  pgrep -f "$pattern" | head -n 1
}

find_jcmd() {
  if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/jcmd" ]; then
    echo "$JAVA_HOME/bin/jcmd"
  elif [ "$os" = Darwin ] && /usr/libexec/java_home -v 17+ > /dev/null 2>&1; then
    echo "$(/usr/libexec/java_home -v 17+)/bin/jcmd"
  elif command -v jcmd > /dev/null; then
    command -v jcmd
  fi
}

launch() {
  local pid
  pid=$(app_pid || true)
  if [ -n "$pid" ]; then
    echo "quitting SimpleX ($pid)"
    kill "$pid"
    while kill -0 "$pid" 2> /dev/null; do sleep 1; done
  fi
  [ -x "$bin" ] || {
    echo "no app at $bin: set SIMPLEX_APP to the app's directory"
    exit 1
  }
  JAVA_TOOL_OPTIONS="-XX:NativeMemoryTracking=detail -XX:+StartAttachListener -Xlog:gc*:file=$dir/gc.log:time,uptimemillis,level,tags:filecount=0" \
    GHCRTS="-T -l-agn -ol$dir/core.eventlog --eventlog-flush-interval=1" \
    nohup sh -c 'export NMT_LEVEL_$$=detail; exec "$1"' sh "$bin" < /dev/null > "$dir/app.log" 2>&1 &
  echo "SimpleX started ($!), logs in $dir; take snapshots with: $0 snapshot $dir"
}

snapshot() {
  local pid snap jcmd
  pid=$(app_pid) || true
  [ -n "$pid" ] || {
    echo "SimpleX is not running"
    exit 1
  }
  snap=$dir/snapshot-$(date +%Y%m%d-%H%M%S)
  mkdir -p "$snap"
  jcmd=$(find_jcmd || true)
  printf '{"label": "%s", "epoch": %s, "pid": %s, "os": "%s"}\n' "$(basename "$snap")" "$(date +%s)" "$pid" "$os" > "$snap/meta.json"
  if [ "$os" = Darwin ]; then
    sudo vmmap -w -interleaved "$pid" > "$snap/vmmap.txt" 2>&1 || true
    sudo vmmap -summary "$pid" > "$snap/vmmap-summary.txt" 2>&1 || true
    sudo footprint "$pid" > "$snap/footprint.txt" 2>&1 || true
  else
    cat "/proc/$pid/status" > "$snap/status.txt"
    sudo cat "/proc/$pid/smaps" > "$snap/smaps.txt"
    sudo python3 "$here/residency.py" "$pid" > "$snap/residency.json"
    for task in /proc/"$pid"/task/*; do
      printf '%s\t%s\t%s\n' "${task##*/}" "$(cat "$task/comm" 2> /dev/null)" "$(sudo cat "$task/syscall" 2> /dev/null)"
    done > "$snap/threads.txt"
  fi
  if [ -n "$jcmd" ]; then
    "$jcmd" "$pid" VM.native_memory detail > "$snap/nmt.txt" 2>&1 || true
    "$jcmd" "$pid" GC.heap_info > "$snap/heap-info.txt" 2>&1 || true
    "$jcmd" "$pid" GC.class_histogram -all > "$snap/histogram-all.txt" 2>&1 || true
  else
    echo "no jcmd: the JVM's rows stay in the system's" > "$snap/nmt.txt"
  fi
  if [ -f "$dir/core.eventlog" ]; then
    python3 "$here/eventlog.py" "$dir/core.eventlog" > "$snap/heap-events.json" || true
  fi
  if [ "$os" = Darwin ]; then
    python3 "$here/breakdown-mac.py" "$snap" | tee "$snap/table.md"
  else
    python3 "$here/breakdown.py" "$snap" "$snap/heap-events.json" > "$snap/breakdown.json"
    python3 "$here/table.py" "$snap/breakdown.json" | tee "$snap/table.md"
  fi
}

case "$cmd" in
  launch) launch ;;
  snapshot) snapshot ;;
  *)
    sed -n '3,/^$/s/^# \{0,1\}//p' "$0"
    exit 1
    ;;
esac
