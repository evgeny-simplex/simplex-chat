#!/bin/bash

set -euo pipefail

dir=$2
fps=10
height=874

now() {
  python3 -c 'import time; print(f"{time.time():.3f}")'
}

minus() {
  awk -v a="$1" -v b="$2" 'BEGIN { printf "%.3f", a - b }'
}

video_size() {
  ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=s=x:p=0 "$1" 2> /dev/null || true
}

start() {
  local spec name
  mkdir -p "$dir"
  : > "$dir/names"
  set -m
  for spec in "$@"; do
    name=${spec%%=*}
    xcrun simctl io "${spec#*=}" recordVideo --codec=h264 --force "$dir/$name.mp4" < /dev/null > "$dir/$name.log" 2>&1 &
    echo $! > "$dir/$name.pid"
    for _ in $(seq 50); do
      ! grep -q "Recording started" "$dir/$name.log" || break
      sleep 0.2
    done
    now > "$dir/$name.start"
    echo "$name" >> "$dir/names"
  done
  cat "$dir"/*.log
}

crop() {
  ffmpeg -nostdin -loglevel warning -i "$1/ios.mp4" -vf "crop=$3" \
    -c:v libx264 -preset veryfast -crf 28 -pix_fmt yuv420p -movflags +faststart "$1/$2.mp4"
}

compose() {
  local video=$1 end t0 name size width total=0 x=0 i last=bg filter bar
  local -a names=() widths=() inputs=()
  shift
  end=$(cat "$dir/stop")
  t0=$(cat "$dir"/*.start | sort -g | head -n 1)
  while IFS= read -r name; do
    size=$(video_size "$dir/$name.mp4")
    echo "$name.mp4: ${size:-not a video}"
    if [ -n "$size" ]; then
      width=$((${size%x*} * height / ${size#*x} / 2 * 2))
      names+=("$name")
      widths+=("$width")
      total=$((total + width))
    fi
  done < "$dir/names"
  if [ ${#names[@]} -eq 0 ]; then
    echo "error: no simulator was recorded"
    return 1
  fi
  filter="color=c=black:s=${total}x$height:r=$fps:d=$(minus "$end" "$t0")[bg]"
  for i in "${!names[@]}"; do
    inputs+=(-i "$dir/${names[$i]}.mp4")
    filter+=";[$i:v]scale=${widths[$i]}:$height,setpts=PTS-STARTPTS+$(minus "$(cat "$dir/${names[$i]}.start")" "$t0")/TB[v$i];[$last][v$i]overlay=$x:0[o$i]"
    last=o$i
    x=$((x + widths[i]))
  done
  if [ $# -gt 0 ]; then
    bar=$((($(printf '%s\n' "${@%%:*}" | sort -n | tail -n 1) * 28 + 16) / 2 * 2))
    python3 "$(dirname "$0")/../app-interop/captions.py" "$t0" "$(minus "$end" "$t0")" "$total" $((height + bar)) $((height + 8)) "$@" > "$dir/captions.ass"
    filter+=";[$last]pad=$total:$((height + bar)):0:0:black,subtitles=$dir/captions.ass[captioned]"
    last=captioned
  fi
  echo "$filter"
  ffmpeg -nostdin -loglevel warning "${inputs[@]}" -filter_complex "$filter" -map "[$last]" \
    -c:v libx264 -preset veryfast -crf 28 -pix_fmt yuv420p -movflags +faststart "$video/ios.mp4"
  x=0
  for i in "${!names[@]}"; do
    crop "$video" "${names[$i]}" "${widths[$i]}:$height:$x:0"
    x=$((x + widths[i]))
  done
  ls -la "$video"
}

stop() {
  local video=$1 name pid
  shift
  now > "$dir/stop"
  while IFS= read -r name; do
    kill -INT "$(cat "$dir/$name.pid")" 2> /dev/null || true
  done < "$dir/names"
  while IFS= read -r name; do
    pid=$(cat "$dir/$name.pid")
    for _ in $(seq 60); do
      kill -0 "$pid" 2> /dev/null || break
      sleep 1
    done
  done < "$dir/names"
  mkdir -p "$video"
  cp "$dir"/*.log "$video"/
  ls -la "$dir"
  compose "$video" "$@"
}

case "${1:-}" in
  start) start "${@:3}" ;;
  stop) stop "${@:3}" ;;
  *)
    echo "usage: $0 start <recording dir> <name>=<simulator udid>... | stop <recording dir> <video dir> [<line>:<name>=<log>...]"
    exit 1
    ;;
esac
