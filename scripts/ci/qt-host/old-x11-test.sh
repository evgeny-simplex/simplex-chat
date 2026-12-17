#!/bin/bash

set -euo pipefail

app=$1
state=$2
out=$3
mkdir -p "$out"

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb xdotool x11-utils libssl3 libgl1 libegl1 libfontconfig1 \
  libdbus-1-3 libxkbcommon-x11-0 libxcb-cursor0 libxcb-icccm4 libxcb-image0 libxcb-keysyms1 libxcb-render-util0 \
  libxcb-xinerama0 libxcb-xkb1 libxcb-randr0 libxcb-shape0 libxtst6 libxi6 libxrender1 > /dev/null
dpkg-query -W libx11-6 | tee "$out/libx11.txt"

Xvfb :98 -screen 0 1440x900x24 -nolisten tcp > "$out/xvfb.log" 2>&1 &
export DISPLAY=:98
for _ in $(seq 20); do
  xdpyinfo > /dev/null 2>&1 && break
  sleep 0.5
done

XDG_DATA_HOME=$state/data XDG_CONFIG_HOME=$state/config JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=/tmp -Dskiko.renderApi=SOFTWARE" \
  LD_LIBRARY_PATH=$app/lib/app/resources QT_QUICK_BACKEND=software "$app/bin/simplex" > "$out/app.log" 2>&1 &
pid=$!

state_line() {
  grep -aoE 'state [0-9]+ focusWindow=.*' "$out/app.log" | tail -n 1
}

for _ in $(seq 120); do
  [ -n "$(state_line)" ] && break
  kill -0 "$pid" 2> /dev/null || break
  sleep 1
done
win=$(xdotool search --name '^SimpleX$' | head -n 1)
xwininfo -tree -id "$win" > "$out/x-windows.txt"
read -r x y w h < <(grep -m 1 '"Chats"' "$out/x-windows.txt" \
  | sed -E 's/.* ([0-9]+)x([0-9]+)\+-?[0-9]+\+-?[0-9]+ +\+(-?[0-9]+)\+(-?[0-9]+).*/\3 \4 \1 \2/')
xdotool mousemove $((x + w / 2)) $((y + h - 30)) click 1
sleep 1
xdotool type --delay 60 old
sleep 25
kill -0 "$pid" || { echo "the app stopped"; exit 1; }
state_line | tee "$out/state.txt"
grep -q 'field="old"' "$out/state.txt" || { echo "the keys did not reach the view's field"; exit 1; }
echo "the view shows and takes keys with $(cat "$out/libx11.txt"), and the app keeps running"
kill "$pid"
