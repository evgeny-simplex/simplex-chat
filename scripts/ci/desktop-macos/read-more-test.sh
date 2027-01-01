#!/bin/bash

set -euo pipefail

app=$1
out=$2
arch=$3
minutes=${4:-60}
here=$(cd "$(dirname "$0")" && pwd)
linux=$(cd "$here/../desktop-linux" && pwd)
bin=$out/bin
bot=$out/bot
venv=$out-venv
trace=$HOME/read-more-trace.log
mkdir -p "$bin" "$bot" "$out/ui"
touch "$trace"

finish() {
  local status=$?
  screencapture -x "$out/ui/final.png" || true
  for p in bot cli app; do
    if [ -f "$out/$p.pid" ]; then
      kill "$(cat "$out/$p.pid")" 2> /dev/null || true
    fi
  done
  cp "$trace" "$out/read-more-trace.log" || true
  echo "::group::bot log"
  cat "$bot/bot.log" || true
  echo "::endgroup::"
  echo "::group::app log, last 200 lines"
  tail -n 200 "$out/app.log" || true
  echo "::endgroup::"
  exit "$status"
}
trap finish EXIT

for tool in rminput rmocr; do
  swiftc -O -o "$bin/$tool" "$here/$tool.swift"
done
read -r _ _ scale < <("$bin/rminput" screen)
export RM_BIN=$bin RM_SCALE=$scale
"$bin/rminput" access

case "$arch" in
  aarch64) asset=simplex-chat-macos-aarch64 ;;
  *) asset=simplex-chat-macos-x86-64 ;;
esac
curl -fsSL -o "$bin/simplex-chat" "https://github.com/simplex-chat/simplex-chat/releases/download/v7.2.0-beta.0/$asset"
chmod +x "$bin/simplex-chat"
HOMEBREW_NO_AUTO_UPDATE=1 brew install --quiet openssl@3.0
python3 -m venv "$venv"
"$venv/bin/pip" install --quiet websockets==13.1

"$app/Contents/MacOS/SimpleX" < /dev/null > "$out/app.log" 2>&1 &
echo $! > "$out/app.pid"

"$bin/simplex-chat" -d "$bot/rmbot" -e /user -t 3 --user-display-name rmbot < /dev/null > "$bot/cli-user.log" 2>&1
nohup "$bin/simplex-chat" -d "$bot/rmbot" -p 5226 < /dev/null > "$bot/cli.log" 2>&1 &
echo $! > "$out/cli.pid"
nohup "$venv/bin/python" "$linux/read-more-bot.py" 5226 - "$bot" $((minutes + 10)) 70 < /dev/null > "$bot/bot.log" 2>&1 &
echo $! > "$out/bot.pid"

python3 "$here/read-more-setup.py" "$out" "$bot"
python3 "$linux/read-more-driver.py" "$trace" "$out" "$minutes" "1 · worksession" mainboard
