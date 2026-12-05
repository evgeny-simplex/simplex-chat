#!/bin/bash

# Seeds the chats of the measurement (seed.mjs) with the backend of build-backend.sh, and leaves:
#   <work>/bin              the backend
#   <work>/media            the media of media.sh, the peers' files folder
#   <work>/state            the servers' and the peers' state, stopped; state.json, the ids of chats and groups
#   <work>/phone            the phone's databases, files_chat.db and files_agent.db as the app names them, and app_files
# Usage: scripts/ci/android/perf/seed.sh <backend .tar.gz> <work dir>

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$2
mkdir -p "$work/bin" "$work/state" "$work/phone/app_files"
work=$(cd "$work" && pwd)
tar -C "$work/bin" -xzf "$1"
"$work/bin/simplex-chat" --version

"$here/media.sh" "$work/media"
cp "$work"/media/files/* "$work/phone/app_files/"

"$here/servers.sh" start "$work/bin" "$work/state"
"$here/clients.sh" start "$work/bin" "$work/state" phone 6001 "$work/phone/app_files" --user-display-name Sam -a
"$here/clients.sh" start "$work/bin" "$work/state" peers 6002 "$work/media/files" --user-display-name Alice
status=0
node "$here/seed.mjs" 6001 6002 "$work/media" "$work/phone/app_files" "$work/state/state.json" || status=$?
"$here/clients.sh" stop "$work/state" phone
"$here/clients.sh" stop "$work/state" peers
"$here/servers.sh" stop "$work/state"
if [ "$status" -ne 0 ]; then
  tail -n 50 "$work/state/phone.log" "$work/state/peers.log"
  exit "$status"
fi

for f in "$work"/state/phone_*; do
  mv "$f" "$work/phone/files_${f##*/phone_}"
done
# the media that the phone did not send stay with the peers
for f in "$work"/media/files/*; do
  name=${f##*/}
  if ! sqlite3 "$work/phone/files_chat.db" "SELECT 1 FROM files WHERE file_path = '$name' LIMIT 1" | grep -q 1; then
    rm -f "$work/phone/app_files/$name"
  fi
done
ls -la "$work/phone" "$work/state"
echo "phone files: $(find "$work/phone/app_files" -type f | wc -l), $(du -sh "$work/phone/app_files" | cut -f 1)"
sqlite3 "$work/phone/files_chat.db" "SELECT 'chat items', count(*) FROM chat_items; SELECT 'files', count(*) FROM files; SELECT 'contacts', count(*) FROM contacts; SELECT 'groups', count(*) FROM groups;"
