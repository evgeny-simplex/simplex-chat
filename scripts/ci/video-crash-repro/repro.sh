#!/bin/bash

# Sends the desktop app a video from a CLI client, as the MCP plugin sends it without ffmpeg (a 16x9 grey preview and
# duration 0, fixed-preview) or with it (the first frame and the duration, real-preview), and records whether the app
# keeps running while its chat shows the item, the chat is reopened, the file is received and the video plays.
# Usage: scripts/ci/video-crash-repro/repro.sh <desktop app dir> <cli> <video> <fixed-preview|real-preview> <output dir>
# The screenshots and app.log are in <output dir>/desktop, the CLI's log in cli.log, each step's outcome in steps.txt.

set -euo pipefail

app=$1
cli=$2
video=$(realpath "$3")
preview_case=$4
mkdir -p "$5"
out=$(realpath "$5")
here=$(cd "$(dirname "$0")" && pwd)
ui=$here/../desktop-linux/ui
export UI_OUT=$out/desktop UI_STATE=${RUNNER_TEMP:-/tmp}/repro-ui
cli_data=${RUNNER_TEMP:-/tmp}/repro-cli
port=5225
steps=$out/steps.txt
fixed_preview="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAJCAAAAAAeQfPuAAAAD0lEQVR42mNoQAMMg0QAAIXUSAG1CN3UAAAAAElFTkSuQmCC"

case "$preview_case" in
  fixed-preview)
    printf '%s' "$fixed_preview" > "$out/preview.txt"
    duration=0
    ;;
  real-preview)
    printf 'data:image/jpg;base64,%s' "$(ffmpeg -nostdin -v error -i "$video" -frames:v 1 -vf scale=320:-2 -f image2pipe -vcodec mjpeg - | base64 -w 0)" > "$out/preview.txt"
    duration=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$video" | awk '{ printf "%d", $1 + 0.5 }')
    ;;
  *)
    echo "error: the case is fixed-preview or real-preview, not \"$preview_case\""
    exit 1
    ;;
esac
echo "$preview_case: preview of $(wc -c < "$out/preview.txt") characters, duration $duration s"

running() {
  kill -0 "$(cat "$UI_STATE/app.pid")" 2> /dev/null && DISPLAY=${UI_DISPLAY:-:99} xdotool search --name '^SimpleX$' > /dev/null
}

step() {
  "$ui" shot "$1" || true
  if running; then
    echo "$(date -u +%T) $1: the app runs" | tee -a "$steps"
  else
    echo "$(date -u +%T) $1: the app is gone" | tee -a "$steps"
    exit 1
  fi
}

finish() {
  local status=$?
  if [ -f "$UI_STATE/app.pid" ] && ! running; then
    echo "$(date -u +%T) at exit: the app is gone" | tee -a "$steps"
  fi
  echo "::group::app log, last 200 lines"
  tail -n 200 "$UI_OUT/app.log" || true
  echo "::endgroup::"
  grep -n -E 'Exception|fatal error|SIGSEGV|SIGABRT|hs_err' "$UI_OUT/app.log" | head -n 50 || true
  exit "$status"
}
trap finish EXIT

PROFILE_NAME=Desktop "$here/../desktop-linux/smoke-test.sh" "$app" "$UI_OUT" onboarding

mkdir -p "$cli_data"
setsid "$cli" -d "$cli_data/sender" -p "$port" --user-display-name Sender < /dev/null > "$out/cli.log" 2>&1 &
for _ in $(seq 60); do
  (echo > "/dev/tcp/127.0.0.1/$port") 2> /dev/null && break
  sleep 1
done

"$ui" click 363 730
"$ui" click-text "Create 1-time link" 10
"$ui" wait "Share this 1-time invite link" 60
read -r _ y _ < <("$ui" find "Share this 1-time invite link")
"$ui" click 150 $((y + 40))
link=$("$ui" clipboard)
"$ui" key Escape Escape
contact=$(python3 "$here/cli.py" "$port" connect "$link")
"$ui" wait Sender 120
"$ui" click-text Sender
step chat-opened

python3 "$here/cli.py" "$port" send "$contact" "$video" "$out/preview.txt" "$duration"
sleep 10
step item-shown

"$ui" click-text "Private notes" 10
"$ui" click-text Sender 10
step chat-reopened

"$ui" click 650 500
step download-clicked
deadline=$((SECONDS + 240))
until find "$UI_STATE/data" -name '*.mp4' | grep -q .; do
  running || break
  [ "$SECONDS" -lt "$deadline" ] || break
  sleep 2
done
received=$(find "$UI_STATE/data" -name '*.mp4' -exec ls -la {} +)
echo "$(date -u +%T) received: ${received:-no video file}" | tee -a "$steps"
step file-received
sleep 5
step playing-5s
sleep 15
step playing-20s
