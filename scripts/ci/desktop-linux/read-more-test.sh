#!/bin/bash

set -euo pipefail

out=$1
backend=$2
minutes=${3:-35}
here=$(cd "$(dirname "$0")" && pwd)
ui=$here/ui
bot=$out/bot
venv=$out-venv
trace=$HOME/read-more-trace.log
export UI_OUT=$out/ui
export DISPLAY=${UI_DISPLAY:-:99}
mkdir -p "$bot" "$UI_OUT"
touch "$trace"

finish() {
  local status=$?
  if [ "$status" -ne 0 ]; then
    "$ui" shot read-more-failed || true
  fi
  for p in bot cli; do
    if [ -f "$bot/$p.pid" ]; then
      kill "$(cat "$bot/$p.pid")" 2> /dev/null || true
    fi
  done
  cp "$trace" "$out/read-more-trace.log" || true
  echo "::group::bot log"
  cat "$bot/bot.log" || true
  echo "::endgroup::"
  exit "$status"
}
trap finish EXIT

normalise() {
  tr -cd '[:alnum:]' <<< "$1" | tr '[:upper:]' '[:lower:]' | tr l i
}

pane_click() {
  local target line x in_pane text deadline=$((SECONDS + $2))
  target=$(normalise "$1")
  while [ "$SECONDS" -lt "$deadline" ]; do
    while IFS= read -r line; do
      [[ $line =~ ^([0-9]+),([0-9]+)\ (.*)$ ]] || continue
      x=${BASH_REMATCH[1]}
      if [ "$3" = left ]; then in_pane=$((x < 390)); else in_pane=$((x >= 390)); fi
      text=$(normalise "${BASH_REMATCH[3]}")
      if [ "$in_pane" = 1 ] && { [[ $text == "$target"* ]] || { [ "${4:-}" = suffix ] && [[ $text == *"$target" ]]; }; }; then
        "$ui" click "$x" "${BASH_REMATCH[2]}"
        return 0
      fi
    done < <("$ui" text)
    sleep 2
  done
  echo "error: no \"$1\" in the $3 pane after $2 s"
  return 1
}

wait_file() {
  local deadline=$((SECONDS + $2))
  until [ -f "$bot/$1" ]; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "error: no $1 from the bot after $2 s"
      return 1
    fi
    sleep 2
  done
}

python3 -m venv "$venv"
"$venv/bin/pip" install --quiet websockets==13.1

names_server=$(cat "$backend/names-server")
"$backend/bin/simplex-chat" -d "$bot/rmbot" -e /user -t 3 --user-display-name rmbot -s "$names_server" < /dev/null > "$bot/cli-user.log" 2>&1
nohup "$backend/bin/simplex-chat" -d "$bot/rmbot" -p 5226 -s "$names_server" < /dev/null > "$bot/cli.log" 2>&1 &
echo $! > "$bot/cli.pid"
nohup "$venv/bin/python" "$here/read-more-bot.py" 5226 "$backend/names.json" "$bot" $((minutes + 10)) 70 < /dev/null > "$bot/bot.log" 2>&1 &
echo $! > "$bot/bot.pid"

wait_file address 300
"$ui" click-text "Search or paste SimpleX link"
"$ui" type rmbot.testing
"$ui" wait "Connect to rmbot.testing" 30
"$ui" shot rmbot-typed
"$ui" click-text "Connect to rmbot.testing"
"$ui" wait "Open new chat" 120
"$ui" shot rmbot-resolved
"$ui" click-text "Open new chat"
sleep 3
"$ui" shot rmbot-chat
pane_click Connect 60 right
"$ui" click-text "Send request without message" 30
wait_file connected 300
"$ui" key Escape
"$ui" key Escape
"$ui" shot rmbot-connected
wait_file invited 120
join_group() {
  "$ui" wait "Join group" 30
  "$ui" shot "join-$1"
  "$ui" click-text "Join"
  sleep 3
}
"$ui" wait "invitation to group mainboard" 60 || true
pane_click worksession 120 left suffix
join_group worksession
pane_click mainboard 120 left
join_group mainboard
wait_file joined 300
pane_click worksession 30 left suffix
sleep 10
"$ui" shot session-open
wait_file history 1800

python3 "$here/read-more-driver.py" "$trace" "$out" "$minutes" worksession mainboard
