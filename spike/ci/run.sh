#!/bin/bash

set -uo pipefail

apk=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)
tests=${3:-}
pkg=chat.simplex.spike

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$out/run.log"
}

cmd() {
  adb shell am broadcast -a chat.simplex.spike.CMD --es cmd "$1" -p "$pkg" > /dev/null
  log "command $1"
}

prop() {
  adb shell getprop "$1" | tr -d '\r'
}

log "device: $(prop ro.product.model), Android $(prop ro.build.version.release), ABIs $(prop ro.product.cpu.abilist), $(adb shell nproc | tr -d '\r') cores, $(adb shell grep MemTotal /proc/meminfo | tr -d '\r')"
adb shell cat /proc/cpuinfo > "$out/cpuinfo.txt" 2>&1
adb shell settings put global animator_duration_scale 1
adb shell settings put global transition_animation_scale 1
adb shell svc power stayon true
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard > /dev/null 2>&1

setting() {
  adb shell settings get "$1" "$2" | tr -d '\r'
}

restore() {
  if [ "$3" = null ]; then
    adb shell settings delete "$1" "$2" > /dev/null
  else
    adb shell settings put "$1" "$2" "$3"
  fi
}

peak=$(setting system peak_refresh_rate)
min=$(setting system min_refresh_rate)
mode=$(setting secure refresh_rate_mode)
log "refresh settings before: peak_refresh_rate $peak, min_refresh_rate $min, refresh_rate_mode $mode"
adb shell settings put system peak_refresh_rate 60.0
adb shell settings put system min_refresh_rate 60.0
adb shell settings put secure refresh_rate_mode 0
log "refresh settings pinned: peak_refresh_rate $(setting system peak_refresh_rate), min_refresh_rate $(setting system min_refresh_rate), refresh_rate_mode $(setting secure refresh_rate_mode)"

if [ -n "$tests" ]; then
  for abi in $(prop ro.product.cpu.abilist | tr ',' ' '); do
    if [ -f "$tests/stream-test-$abi" ]; then
      adb push "$tests/stream-test-$abi" /data/local/tmp/stream-test > /dev/null
      adb shell chmod 755 /data/local/tmp/stream-test
      adb shell /data/local/tmp/stream-test > "$out/stream-test-$abi.txt" 2>&1
      log "stream tests, $abi: $(tr -d '\r' < "$out/stream-test-$abi.txt" | tail -n 2 | tr '\n' ' ')"
      adb shell rm -f /data/local/tmp/stream-test
    fi
  done
fi

if ! adb install -r -g "$apk" > "$out/install.txt" 2>&1; then
  adb uninstall "$pkg" > /dev/null 2>&1
  adb install -g "$apk" >> "$out/install.txt" 2>&1 || {
    log "error: the APK did not install: $(tr '\n' ' ' < "$out/install.txt")"
    exit 1
  }
fi
log "installed: $(adb shell dumpsys package "$pkg" | grep -E -m 2 'primaryCpuAbi|versionName' | tr -d '\r' | tr -s ' ' | tr '\n' ' ')"
adb shell cmd package compile -m speed -f "$pkg" > "$out/compile.txt" 2>&1
log "compiled: $(tr -d '\r' < "$out/compile.txt" | tr '\n' ' ')"

size=$(adb shell wm size | tr -d '\r' | tail -n 1 | sed 's/.*: //')
width=${size%x*}
height=${size#*x}
x=$((width / 2))
low=$((height * 4 / 5))
high=$((height / 4))
log "screen ${width}x${height}, flings between y $low and $high"

gfx() {
  adb shell dumpsys gfxinfo "$pkg" | tr -d '\r' > "$1/gfx-$2.txt"
  adb shell dumpsys gfxinfo "$pkg" reset > /dev/null
  adb shell dumpsys display | tr -d '\r' | grep -E 'mActiveModeId|mActiveSfDisplayMode|mActiveRenderFrameRate' | head -n 6 > "$1/display-$2.txt"
  log "$2 gfxinfo: $(grep -E '^(Total frames rendered|Janky frames|Janky frames \(legacy\)|50th percentile|90th percentile|99th percentile|Number Frame deadline missed|Number Slow UI thread):' "$1/gfx-$2.txt" | tr -s ' ' | tr '\n' ';')"
  log "$2 display: $(tr -s ' ' < "$1/display-$2.txt" | tr '\n' ';')"
}

pass() {
  local name=$1 record=$2 producer=$3 dir=$out/$1 rec= target
  mkdir -p "$dir"
  adb shell am force-stop "$pkg"
  sleep 1
  adb logcat -c
  if [ "$record" = yes ]; then
    adb shell screenrecord --size "$((width / 2))x$((height / 2))" --bit-rate 2000000 --time-limit 120 "/sdcard/stream-$name.mp4" &
    rec=$!
    sleep 1
  fi
  log "$name: producer $producer"
  adb shell am start -W -n "$pkg/.MainActivity" --es producer "$producer" | tr -d '\r' > "$dir/am.txt"
  sleep 4
  gfx "$dir" open
  cmd fling
  for _ in 1 2 3 4 5 6; do
    adb shell input swipe "$x" "$low" "$x" "$high" 100
    sleep 1.5
  done
  for _ in 1 2 3 4 5 6; do
    adb shell input swipe "$x" "$high" "$x" "$low" 100
    sleep 1.5
  done
  sleep 1
  gfx "$dir" fling
  cmd burst
  sleep 4
  gfx "$dir" burst
  cmd churn
  sleep 7
  gfx "$dir" churn
  cmd top
  sleep 2
  target=$(adb logcat -d -s stream:I | tr -d '\r' | grep -o 'tap target [0-9]* [0-9]*' | tail -n 1)
  if [ -n "$target" ]; then
    adb shell input tap $(echo "$target" | cut -d ' ' -f 3,4)
    log "tapped at $(echo "$target" | cut -d ' ' -f 3,4)"
  else
    log "error: no tap target"
  fi
  sleep 2
  cmd a11y
  sleep 2
  cmd idle
  sleep 2
  adb shell uiautomator dump --compressed /sdcard/stream-ui-compressed.xml > /dev/null 2>&1
  adb pull /sdcard/stream-ui-compressed.xml "$dir/ui-compressed.xml" > /dev/null 2>&1
  adb shell uiautomator dump /sdcard/stream-ui.xml > /dev/null 2>&1
  adb pull /sdcard/stream-ui.xml "$dir/ui.xml" > /dev/null 2>&1
  adb shell rm -f /sdcard/stream-ui-compressed.xml /sdcard/stream-ui.xml
  log "uiautomator: $(grep -o '<node ' "$dir/ui-compressed.xml" 2> /dev/null | wc -l) nodes compressed, $(grep -o '<node ' "$dir/ui.xml" 2> /dev/null | wc -l) nodes full, $(grep -o 'class="android.widget.Button"' "$dir/ui-compressed.xml" 2> /dev/null | wc -l) row nodes"
  adb exec-out screencap -p > "$dir/screen.png"
  cmd report
  sleep 2
  adb shell dumpsys meminfo "$pkg" | tr -d '\r' > "$dir/meminfo.txt"
  adb shell dumpsys gfxinfo "$pkg" | tr -d '\r' > "$dir/gfxinfo.txt"
  adb logcat -d -s stream:I | tr -d '\r' > "$dir/stream.txt"
  adb logcat -d -v threadtime | tr -d '\r' > "$dir/logcat.txt"
  if [ -n "$rec" ]; then
    adb shell pkill -INT screenrecord
    wait "$rec"
    sleep 2
    adb pull "/sdcard/stream-$name.mp4" "$dir/" > /dev/null 2>&1 || log "error: no recording"
    adb shell rm -f "/sdcard/stream-$name.mp4"
  fi
  log "$name: memory $(grep -E 'TOTAL PSS|TOTAL:' "$dir/meminfo.txt" | head -n 1 | tr -s ' ')"
  grep -E 'open:|phase |tap |to applied|a11y first row|records applied|errors|memory:|mount:|gen |hs |producer|accessibility action|changed frames|display|FATAL|AndroidRuntime' "$dir/stream.txt" | sed 's/^.* stream *: //' | tee -a "$out/run.log"
  log "$name: queueBuffer fps lines $(grep -c 'queueBuffer: fps' "$dir/logcat.txt")"
  grep -E -A 12 'FATAL EXCEPTION' "$dir/logcat.txt" | tee -a "$out/run.log"
  grep -E "Fatal signal" "$dir/logcat.txt" | tee -a "$out/run.log"
  local problems= applied
  grep -q 'layout errors 0,' "$dir/stream.txt" || problems="$problems no \"layout errors 0\";"
  grep -q 'java errors 0$' "$dir/stream.txt" || problems="$problems no \"java errors 0\";"
  applied=$(grep -o 'records applied in [0-9]* blocks' "$dir/stream.txt" | tail -n 1 | cut -d ' ' -f 4)
  [ "${applied:-0}" -gt 0 ] || problems="$problems no blocks applied;"
  grep -E -q "Fatal signal .*\($pkg\)|Process: $pkg," "$dir/logcat.txt" && problems="$problems a fatal signal;"
  if [ -n "$problems" ]; then
    log "error: $name failed:$problems"
    failed=$((failed + 1))
  fi
}

failed=0
pass warm no c
pass c-1 no c
pass hs-1 no haskell
pass hs-2 no haskell
pass c-2 no c
pass c-3 no c
pass hs-3 no haskell
restore system peak_refresh_rate "$peak"
restore system min_refresh_rate "$min"
restore secure refresh_rate_mode "$mode"
log "refresh settings restored: peak_refresh_rate $(setting system peak_refresh_rate), min_refresh_rate $(setting system min_refresh_rate), refresh_rate_mode $(setting secure refresh_rate_mode)"
log "done, passes failed: $failed"
[ "$failed" = 0 ]
