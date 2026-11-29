#!/bin/bash

# Records the desktop app's virtual display with ffmpeg and the emulator's screen with the emulator console's
# screenrecord, in segments, while the interop test runs; then puts both side by side on one timeline.
# Usage: scripts/ci/app-interop/record.sh start <recording dir>
#        scripts/ci/app-interop/record.sh stop <recording dir> <video dir> [<line>:<name>=<log>...]
# start returns at once; the display is recorded from when UI_DISPLAY (:99) answers, as desktop-linux's ui starts it.
# stop writes interop.mp4, both recordings side by side, and desktop.mp4, emulator.mp4 and the recorders' logs to
# <video dir>; interop.mp4 has a bar below with the latest step of each line (captions.py).

set -euo pipefail

dir=$2
display=${UI_DISPLAY:-:99}
fps=10
segment_secs=175

now() {
  date +%s.%N
}

minus() {
  awk -v a="$1" -v b="$2" 'BEGIN { printf "%.3f", a - b }'
}

video_size() {
  ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=s=x:p=0 "$1" 2> /dev/null || true
}

record_desktop() {
  local size
  until size=$(DISPLAY=$display xdotool getdisplaygeometry 2> /dev/null); do
    [ ! -f "$dir/stop" ] || return 0
    sleep 0.5
  done
  now > "$dir/desktop.start"
  exec ffmpeg -nostdin -loglevel warning -f x11grab -framerate "$fps" -video_size "${size/ /x}" -i "$display" \
    -c:v libx264 -preset ultrafast -pix_fmt yuv420p "$dir/desktop.mkv"
}

record_emulator() {
  local n=0 started
  until [ -f "$dir/stop" ]; do
    n=$((n + 1))
    started=$(now)
    adb emu screenrecord start --size 540x1200 --time-limit 180 "$dir/emulator-$n.webm"
    echo "$started" > "$dir/emulator-$n.start"
    until [ -f "$dir/stop" ] || [ "$(minus "$(now)" "$started" | cut -d . -f 1)" -ge "$segment_secs" ]; do
      sleep 1
    done
    adb emu screenrecord stop
  done
}

start() {
  mkdir -p "$dir"
  rm -f "$dir/stop"
  setsid "$0" desktop "$dir" < /dev/null > "$dir/desktop.log" 2>&1 &
  echo $! > "$dir/desktop.pid"
  setsid "$0" emulator "$dir" < /dev/null > "$dir/emulator.log" 2>&1 &
  echo $! > "$dir/emulator.pid"
}

crop() {
  ffmpeg -nostdin -loglevel warning -i "$1/interop.mp4" -vf "crop=$3" \
    -c:v libx264 -preset veryfast -crf 28 -pix_fmt yuv420p -movflags +faststart "$1/$2.mp4"
}

compose() {
  local video=$1 end t0 size seg dw=0 h=0 sw=0 sh=0 ew=0 n=0 last=bg filter bar
  local -a inputs=() segments=()
  shift
  end=$(cat "$dir/stop")
  t0=$(cat "$dir"/*.start | sort -g | head -n 1)
  size=$(video_size "$dir/desktop.mkv")
  if [ -n "$size" ]; then
    dw=${size%x*}
    h=${size#*x}
  fi
  while IFS= read -r seg; do
    size=$(video_size "$seg")
    echo "$(basename "$seg"): ${size:-not a video}"
    if [ -n "$size" ]; then
      segments+=("$seg")
      sw=${size%x*}
      sh=${size#*x}
    fi
  done < <(find "$dir" -maxdepth 1 -name 'emulator-*.webm' | sort -V)
  if [ "$dw" -eq 0 ] && [ ${#segments[@]} -eq 0 ]; then
    echo "error: neither the display nor the emulator was recorded"
    return 1
  fi
  [ "$h" -gt 0 ] || h=$sh
  [ ${#segments[@]} -eq 0 ] || ew=$((sw * h / sh / 2 * 2))
  filter="color=c=black:s=$((dw + ew))x$h:r=$fps:d=$(minus "$end" "$t0")[bg]"
  if [ "$dw" -gt 0 ]; then
    inputs+=(-i "$dir/desktop.mkv")
    filter+=";[0:v]setpts=PTS-STARTPTS+$(minus "$(cat "$dir/desktop.start")" "$t0")/TB[v0];[bg][v0]overlay=0:0[o0]"
    last=o0
    n=1
  fi
  for seg in "${segments[@]}"; do
    inputs+=(-i "$seg")
    filter+=";[$n:v]scale=$ew:$h,setpts=PTS-STARTPTS+$(minus "$(cat "${seg%.webm}.start")" "$t0")/TB[v$n];[$last][v$n]overlay=$dw:0[o$n]"
    last=o$n
    n=$((n + 1))
  done
  if [ $# -gt 0 ]; then
    bar=$((($(printf '%s\n' "${@%%:*}" | sort -n | tail -n 1) * 28 + 16) / 2 * 2))
    python3 "$(dirname "$0")/captions.py" "$t0" "$(minus "$end" "$t0")" $((dw + ew)) $((h + bar)) $((h + 8)) "$@" > "$dir/captions.ass"
    filter+=";[$last]pad=$((dw + ew)):$((h + bar)):0:0:black,subtitles=$dir/captions.ass[captioned]"
    last=captioned
  fi
  echo "$filter"
  ffmpeg -nostdin -loglevel warning "${inputs[@]}" -filter_complex "$filter" -map "[$last]" \
    -c:v libx264 -preset veryfast -crf 28 -pix_fmt yuv420p -movflags +faststart "$video/interop.mp4"
  [ "$dw" -eq 0 ] || crop "$video" desktop "$dw:$h:0:0"
  [ "$ew" -eq 0 ] || crop "$video" emulator "$ew:$h:$dw:0"
  ls -la "$video"
}

stop() {
  local video=$1 recorder pid
  shift
  now > "$dir/stop"
  kill -TERM "$(cat "$dir/desktop.pid")" 2> /dev/null || true
  for recorder in desktop emulator; do
    pid=$(cat "$dir/$recorder.pid")
    for _ in $(seq 30); do
      kill -0 "$pid" 2> /dev/null || break
      sleep 1
    done
  done
  mkdir -p "$video"
  cp "$dir"/*.log "$video"/
  ls -la "$dir"
  compose "$video" "$@"
}

case "${1:-}" in
  start) start ;;
  stop) stop "${@:3}" ;;
  desktop) record_desktop ;;
  emulator) record_emulator ;;
  *)
    echo "usage: $0 start <recording dir> | stop <recording dir> <video dir>"
    exit 1
    ;;
esac
