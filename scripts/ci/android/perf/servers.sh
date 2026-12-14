#!/bin/bash

# The SMP server on 127.0.0.1:5223 and the XFTP server on 127.0.0.1:7443 of the seeded chats, with their configuration,
# keys, store logs and files in one directory, so that a copy of it restores their state.
# Usage: scripts/ci/android/perf/servers.sh start <bin dir> <state dir>   initializes them on the first start; writes
#                                                                         <state dir>/smp-server and xftp-server, their addresses
#        scripts/ci/android/perf/servers.sh stop <state dir>             stops them, which saves their state

set -euo pipefail

smp_port=5223
xftp_port=7443

listening() {
  local port=$1 pidfile=$2 deadline=$((SECONDS + 60))
  until (exec 3<> "/dev/tcp/127.0.0.1/$port") 2> /dev/null; do
    if ! kill -0 "$(cat "$pidfile")" 2> /dev/null || [ "$SECONDS" -ge "$deadline" ]; then
      echo "error: nothing listens on $port"
      return 1
    fi
    sleep 1
  done
}

start() {
  local bin=$1 dir=$2
  mkdir -p "$dir"
  export SMP_SERVER_CFG_PATH=$dir/smp/etc SMP_SERVER_LOG_PATH=$dir/smp/var
  export XFTP_SERVER_CFG_PATH=$dir/xftp/etc XFTP_SERVER_LOG_PATH=$dir/xftp/var
  if [ ! -f "$SMP_SERVER_CFG_PATH/smp-server.ini" ]; then
    "$bin/smp-server" init -y --ip 127.0.0.1 --no-password --disable-web < /dev/null > /dev/null
    sed -i -e "s/^port = 5223,443$/port = $smp_port/" "$SMP_SERVER_CFG_PATH/smp-server.ini"
    grep -qx "port = $smp_port" "$SMP_SERVER_CFG_PATH/smp-server.ini"
    mkdir -p "$dir/xftp/files"
    "$bin/xftp-server" init --ip 127.0.0.1 -p "$dir/xftp/files" -q 10gb < /dev/null > /dev/null
    sed -i -e "s/^port = 443$/port = $xftp_port/" "$XFTP_SERVER_CFG_PATH/file-server.ini"
    grep -qx "port = $xftp_port" "$XFTP_SERVER_CFG_PATH/file-server.ini"
  fi
  nohup "$bin/smp-server" start < /dev/null >> "$dir/smp-server.log" 2>&1 &
  echo $! > "$dir/smp-server.pid"
  nohup "$bin/xftp-server" start < /dev/null >> "$dir/xftp-server.log" 2>&1 &
  echo $! > "$dir/xftp-server.pid"
  listening "$smp_port" "$dir/smp-server.pid"
  listening "$xftp_port" "$dir/xftp-server.pid"
  echo "smp://$(cat "$SMP_SERVER_CFG_PATH/fingerprint")@127.0.0.1:$smp_port" > "$dir/smp-server"
  echo "xftp://$(cat "$XFTP_SERVER_CFG_PATH/fingerprint")@127.0.0.1:$xftp_port" > "$dir/xftp-server"
  echo "servers: $(cat "$dir/smp-server") $(cat "$dir/xftp-server")"
}

stop() {
  local dir=$1 p pid deadline
  for p in smp-server xftp-server; do
    [ -f "$dir/$p.pid" ] || continue
    pid=$(cat "$dir/$p.pid")
    kill -INT "$pid" 2> /dev/null || true
    deadline=$((SECONDS + 30))
    while kill -0 "$pid" 2> /dev/null; do
      if [ "$SECONDS" -ge "$deadline" ]; then
        kill -KILL "$pid" 2> /dev/null || true
      fi
      sleep 0.5
    done
    rm "$dir/$p.pid"
  done
}

case "${1:-}" in
  start) start "$2" "$3" ;;
  stop) stop "$2" ;;
  *)
    echo "usage: $0 start <bin dir> <state dir> | stop <state dir>"
    exit 1
    ;;
esac
