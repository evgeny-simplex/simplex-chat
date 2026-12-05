#!/bin/bash

# CLI clients with the WebSocket API, on the servers of servers.sh.
# Usage: scripts/ci/android/perf/clients.sh start <bin dir> <state dir> <name> <port> <files dir> [CLI option...]
#                                            the database is <state dir>/<name>, the log <state dir>/<name>.log
#        scripts/ci/android/perf/clients.sh stop <state dir> <name>

set -euo pipefail

start() {
  local bin=$1 dir=$2 name=$3 port=$4 files=$5
  shift 5
  mkdir -p "$files"
  nohup "$bin/simplex-chat" -d "$dir/$name" -p "$port" -y --files-folder "$files" \
    -s "$(cat "$dir/smp-server")" --xftp-server "$(cat "$dir/xftp-server")" --smp-proxy never "$@" \
    < /dev/null >> "$dir/$name.log" 2>&1 &
  echo $! > "$dir/$name.pid"
  local deadline=$((SECONDS + 60))
  until (exec 3<> "/dev/tcp/127.0.0.1/$port") 2> /dev/null; do
    if ! kill -0 "$(cat "$dir/$name.pid")" 2> /dev/null || [ "$SECONDS" -ge "$deadline" ]; then
      echo "error: the $name client did not start"
      cat "$dir/$name.log"
      return 1
    fi
    sleep 0.5
  done
  echo "$name: port $port, pid $(cat "$dir/$name.pid")"
}

stop() {
  local dir=$1 name=$2 pid deadline
  [ -f "$dir/$name.pid" ] || return 0
  pid=$(cat "$dir/$name.pid")
  kill -INT "$pid" 2> /dev/null || true
  deadline=$((SECONDS + 30))
  while kill -0 "$pid" 2> /dev/null; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      kill -KILL "$pid" 2> /dev/null || true
    fi
    sleep 0.5
  done
  rm "$dir/$name.pid"
}

case "${1:-}" in
  start)
    shift
    start "$@"
    ;;
  stop) stop "$2" "$3" ;;
  *)
    echo "usage: $0 start <bin dir> <state dir> <name> <port> <files dir> [CLI option...] | stop <state dir> <name>"
    exit 1
    ;;
esac
