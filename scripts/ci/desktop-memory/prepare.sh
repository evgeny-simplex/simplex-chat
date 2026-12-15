#!/bin/bash

# Prepares the data of a measured session:
#   - the chat database of gen-large.py (785 chats, 1,000,000 items) on this branch's schema and migrations;
#   - with "files", a photo of media.sh for every image item, hardlinked, with the item's file size set to the photo's;
#   - an SMP server on 127.0.0.1:5223 and a CLI with the users Bob and Carol, which keep running for traffic.mjs;
#   - the generated user, through a CLI on its databases, connected with Bob and Carol and in their group (live.mjs);
#     its agent database is created by that CLI and gets the agent user 1 that the chat database's user refers to;
#   - the generated chats read back through that CLI, failing on what the core cannot decode (decode-check.mjs).
# Leaves <work>/app/data/simplex, the app's data directory, <work>/state.json and <work>/media.
# Usage: scripts/ci/desktop-memory/prepare.sh <backend .tar.gz> <work dir> <files|no-files>

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
mkdir -p "$2"
work=$(cd "$2" && pwd)
files=$3
bin=$work/bin
data=$work/app/data/simplex
alice=$work/alice/simplex_v1
mkdir -p "$bin" "$data/simplex_v1_files" "$work/alice" "$work/server"
tar -C "$bin" -xzf "$1"
"$bin/simplex-chat" --version

listening() {
  local port=$1 pidfile=$2 log=$3 deadline=$((SECONDS + 120))
  until (exec 3<> "/dev/tcp/127.0.0.1/$port") 2> /dev/null; do
    if ! kill -0 "$(cat "$pidfile")" 2> /dev/null || [ "$SECONDS" -ge "$deadline" ]; then
      echo "error: nothing listens on $port"
      tail -n 50 "$log"
      return 1
    fi
    sleep 0.5
  done
}

cli_start() {
  local name=$1 db=$2 port=$3
  shift 3
  nohup "$bin/simplex-chat" -d "$db" -p "$port" -y --smp-proxy never -s "$smp" "$@" < /dev/null >> "$work/$name.log" 2>&1 &
  echo $! > "$work/$name.pid"
  listening "$port" "$work/$name.pid" "$work/$name.log"
  echo "$name: port $port, pid $(cat "$work/$name.pid")"
}

cli_stop() {
  local name=$1 pid deadline
  pid=$(cat "$work/$name.pid")
  kill -INT "$pid" 2> /dev/null || true
  deadline=$((SECONDS + 30))
  while kill -0 "$pid" 2> /dev/null; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      kill -KILL "$pid" 2> /dev/null || true
    fi
    sleep 0.5
  done
  rm "$work/$name.pid"
}

echo "::group::chat database"
grep -o -E '\("[0-9]{8}_[a-z0-9_]+",' "$root/src/Simplex/Chat/Store/SQLite/Migrations.hs" | tr -d '(",' > "$work/migrations.txt"
echo "migrations: $(wc -l < "$work/migrations.txt"), the last $(tail -n 1 "$work/migrations.txt")"
python3 "$here/gen-large.py" app "${alice}_chat.db" "$root/src/Simplex/Chat/Store/SQLite/Migrations/chat_schema.sql" "$work/migrations.txt"
sqlite3 "${alice}_chat.db" "SELECT 'chat items', count(*) FROM chat_items; SELECT 'image items', count(*) FROM chat_items WHERE msg_content_tag = 'image'; SELECT 'files', count(*) FROM files; SELECT 'contacts', count(*) FROM contacts; SELECT 'groups', count(*) FROM groups;"
echo "::endgroup::"

echo "::group::photos"
"$here/media.sh" "$work/media" 8
if [ "$files" = files ]; then
  python3 "$here/link-files.py" "${alice}_chat.db" "$work/media" 8 "$data/simplex_v1_files"
fi
echo "::endgroup::"

echo "::group::SMP server and peers"
export SMP_SERVER_CFG_PATH=$work/server/etc SMP_SERVER_LOG_PATH=$work/server/var
"$bin/smp-server" init -y --ip 127.0.0.1 --no-password --disable-web < /dev/null > /dev/null
# only 5223: 443 needs root
sed -i -e 's/^port = 5223,443$/port = 5223/' "$SMP_SERVER_CFG_PATH/smp-server.ini"
grep -qx 'port = 5223' "$SMP_SERVER_CFG_PATH/smp-server.ini"
nohup "$bin/smp-server" start < /dev/null >> "$work/smp-server.log" 2>&1 &
echo $! > "$work/smp-server.pid"
listening 5223 "$work/smp-server.pid" "$work/smp-server.log"
smp="smp://$(cat "$SMP_SERVER_CFG_PATH/fingerprint")@127.0.0.1:5223"
echo "SMP server: $smp"
cli_start peers "$work/peers" 6002 --user-display-name Bob
echo "::endgroup::"

echo "::group::the generated user connects"
# the first start creates the agent database, without users
cli_start alice "$alice" 6001
cli_stop alice
sqlite3 "${alice}_agent.db" "INSERT INTO users (user_id) VALUES (1); SELECT 'agent users', count(*) FROM users;"
cli_start alice "$alice" 6001
status=0
node "$here/live.mjs" 6001 6002 "$work/state.json" || status=$?
if [ "$status" -eq 0 ]; then
  node "$here/decode-check.mjs" 6001 1 || status=$?
fi
cli_stop alice
if [ "$status" -ne 0 ]; then
  tail -n 100 "$work/alice.log" "$work/peers.log"
  exit "$status"
fi
echo "::endgroup::"

mv "${alice}_chat.db" "${alice}_agent.db" "$data/"
for f in "$alice"_*; do
  [ -e "$f" ] && mv "$f" "$data/"
done
ls -la "$data"
du -sh "$data"
echo "app files: $(find "$data/simplex_v1_files" -type f | wc -l)"
