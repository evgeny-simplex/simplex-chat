#!/bin/bash

# Runs the measured CLI on a copy of prepare.sh's data and takes a pinned census at each state with /_debug pinned:
#   s1-started     90 s after the start
#   s2-chat-list   the chat list, as the apps read it
#   s3-chats       the 10 groups with the most items, each opened as the Android app opens a chat
#   s4-messages    after <minutes> of messages from the peers in the group Live and directly (traffic.mjs)
#   s5-idle        after 60 s more without messages
# Each state is taken three times in a row, as <state>, <state>-again and <state>-third: each census follows its own
# blocking major collection.
# Leaves <out dir>/<name>/<state>.json, proc.txt (VmRSS, VmHWM and threads at each state), session.log and cli.log.
# Usage: scripts/ci/shortbs/session.sh <work dir> <out dir> <name> <minutes> <RTS option>...

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(cd "$1" && pwd)
mkdir -p "$2/$3"
out=$(cd "$2/$3" && pwd)
minutes=$4
shift 4
data=$work/session
rm -rf "$data"
cp -a "$work/app/data/simplex" "$data"
groups=$(sqlite3 "$data/simplex_v1_chat.db" "SELECT group_id FROM chat_items WHERE group_id IS NOT NULL GROUP BY group_id ORDER BY count(*) DESC LIMIT 10")
smp="smp://$(cat "$work/server/etc/fingerprint")@127.0.0.1:5223"

"$work/bin/simplex-chat" -d "$data/simplex_v1" -p 6001 -y --smp-proxy never -s "$smp" +RTS "$@" -RTS < /dev/null > "$out/cli.log" 2>&1 &
pid=$!
echo "CLI pid $pid, RTS options: $*" | tee "$out/session.log"
deadline=$((SECONDS + 120))
until (exec 3<> /dev/tcp/127.0.0.1/6001) 2> /dev/null; do
  if ! kill -0 "$pid" 2> /dev/null || [ "$SECONDS" -ge "$deadline" ]; then
    echo "error: the CLI did not start"
    tail -n 50 "$out/cli.log"
    exit 1
  fi
  sleep 0.5
done

census() {
  node "$here/cmd.mjs" 6001 "/_debug pinned $out/$1.json" | tee -a "$out/session.log"
  grep -E '^(VmRSS|VmHWM|Threads)' "/proc/$pid/status" | tr -s ' \t' ' ' | sed "s/^/$1 /" >> "$out/proc.txt"
}

censuses() {
  census "$1"
  census "$1-again"
  census "$1-third"
}

sleep 90
censuses s1-started

node "$here/cmd.mjs" 6001 "/_get chats 1 pcc=on" | tee -a "$out/session.log"
censuses s2-chat-list

for g in $groups; do
  node "$here/cmd.mjs" 6001 "/_get chat #$g initial=75" | tee -a "$out/session.log"
done
censuses s3-chats

node "$here/traffic.mjs" 6002 "$work/state.json" "$minutes" 2 10 "$work/media/image-1.txt" | tee -a "$out/session.log"
sleep 10
censuses s4-messages

sleep 60
censuses s5-idle

kill -INT "$pid"
deadline=$((SECONDS + 30))
while kill -0 "$pid" 2> /dev/null; do
  if [ "$SECONDS" -ge "$deadline" ]; then
    kill -KILL "$pid" 2> /dev/null || true
  fi
  sleep 0.5
done
cat "$out/proc.txt"
