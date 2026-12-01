#!/usr/bin/env bash
set -uo pipefail

ROOT=$PWD
W=$ROOT/interop
REL=$ROOT/rel
NEW=$ROOT/new
mkdir -p "$W/tmp"
chmod +x "$REL"/* "$NEW"/*
status=0
summary=$W/summary.txt
: > "$summary"

result() {
  echo "$1" | tee -a "$summary"
}

wait_port() {
  for _ in $(seq 1 60); do
    if ss -Hltn "sport = :$1" | grep -q .; then
      return 0
    fi
    sleep 1
  done
  echo "port $1 is not open"
  return 1
}

smp_server() {
  local name=$1 port=$2
  local d=$W/$name
  mkdir -p "$d/www"
  SMP_SERVER_CFG_PATH=$d/etc SMP_SERVER_LOG_PATH=$d/var "$REL/smp-server" init -y --no-password --ip 127.0.0.1 --web-path "$d/www" --disable-web > "$d/init.log" 2>&1
  sed -i "s|^port = .*|port = $port|" "$d/etc/smp-server.ini"
  SMP_SERVER_CFG_PATH=$d/etc SMP_SERVER_LOG_PATH=$d/var nohup "$REL/smp-server" start > "$d/server.log" 2>&1 < /dev/null &
  wait_port "$port"
  echo "smp://$(cat "$d/etc/fingerprint")@localhost:$port" > "$d/address"
}

xftp_server() {
  local name=$1 port=$2
  local d=$W/$name
  mkdir -p "$d/files" "$d/www"
  XFTP_SERVER_CFG_PATH=$d/etc XFTP_SERVER_LOG_PATH=$d/var "$REL/xftp-server" init -p "$d/files" -q 1gb --ip 127.0.0.1 --web-path "$d/www" > "$d/init.log" 2>&1
  sed -i "s|^port = .*|port = $port|" "$d/etc/file-server.ini"
  XFTP_SERVER_CFG_PATH=$d/etc XFTP_SERVER_LOG_PATH=$d/var nohup "$REL/xftp-server" start > "$d/server.log" 2>&1 < /dev/null &
  wait_port "$port"
  echo "xftp://$(cat "$d/etc/fingerprint")@localhost:$port" > "$d/address"
}

chat_pair() {
  local name=$1 alice=$2 bob=$3 port=$4
  local d=$W/$name
  local user bin ws server
  for user in "alice:$alice:$port:smp-a" "bob:$bob:$((port + 1)):smp-b"; do
    IFS=: read -r who bin ws server <<< "$user"
    mkdir -p "$d/$who/files"
    nohup "$bin" -d "$d/$who/db" -p "$ws" --user-display-name "$who" -s "$(cat "$W/$server/address")" --xftp-server "$(cat "$W/xftp/address")" --smp-proxy always -y --files-folder "$d/$who/files" > "$d/$who/cli.log" 2>&1 < /dev/null &
  done
  mkdir -p "$d/tmp"
  /usr/bin/python3 scripts/checks/chat.py "$port" "$((port + 1))" "$d/tmp" > "$d/chat.log" 2>&1
  local rc=$?
  tail -n 30 "$d/chat.log"
  pkill -f "$d/alice/db" || true
  pkill -f "$d/bob/db" || true
  return $rc
}

smp_server smp-a 7001 || status=1
smp_server smp-b 7002 || status=1
xftp_server xftp 7003 || status=1

if chat_pair new-alice "$NEW/simplex-chat" "$REL/simplex-chat" 5225; then
  result "PASS: simplex-chat of this change (alice) and released simplex-chat v7.1.5 (bob) connect, exchange messages and a 3 MB file from alice, via released smp-server and xftp-server v7.1.0, with private routing"
else
  result "FAIL: simplex-chat of this change (alice) with released simplex-chat v7.1.5 (bob)"
  status=1
fi

if chat_pair new-bob "$REL/simplex-chat" "$NEW/simplex-chat" 5235; then
  result "PASS: released simplex-chat v7.1.5 (alice) and simplex-chat of this change (bob) connect, exchange messages and a 3 MB file from alice, via released smp-server and xftp-server v7.1.0, with private routing"
else
  result "FAIL: released simplex-chat v7.1.5 (alice) with simplex-chat of this change (bob)"
  status=1
fi

pkill -f "$REL/smp-server" || true
pkill -f "$REL/xftp-server" || true
"$NEW/simplex-chat" --version | tee -a "$summary"
"$REL/simplex-chat" --version | tee -a "$summary"
exit $status
