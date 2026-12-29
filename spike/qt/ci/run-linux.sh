#!/bin/bash

set -uo pipefail

app=$(realpath "$1")
qt=$(realpath "$2")
mkdir -p "$3"
out=$(cd "$3" && pwd)
here=$(cd "$(dirname "$0")" && pwd)

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$out/run.log"
}

export QT_PLUGIN_PATH=$qt/plugins QML_IMPORT_PATH=$qt/qml QSG_INFO=1
Xvfb :99 -screen 0 1280x1024x24 -nolisten tcp > "$out/xvfb.log" 2>&1 &
export DISPLAY=:99
for _ in $(seq 40); do
  xdpyinfo > /dev/null 2>&1 && break
  sleep 0.25
done
log "cpu: $(nproc) cores,$(grep -m 1 'model name' /proc/cpuinfo | cut -d: -f2)"
log "display: $(xdpyinfo | grep -E 'dimensions|depth of root' | tr -s ' ' | tr '\n' ';')"
glxinfo -B > "$out/glxinfo.txt" 2>&1
log "glx: $(grep -E 'OpenGL renderer|OpenGL version' "$out/glxinfo.txt" | tr -s ' ' | tr '\n' ';')"

failed=0
pass() {
  local name=$1 backend=$2 a11y=$3 animator=${4:-} dir=$out/$1 pid hold=0 code
  mkdir -p "$dir"
  log "$name: backend $backend, accessibility $a11y ${animator:+, $animator}"
  (
    unset QT_QUICK_BACKEND DBUS_SESSION_BUS_ADDRESS QT_LINUX_ACCESSIBILITY_ALWAYS_ON QT_SCALE_FACTOR
    [ "$backend" = software ] && export QT_QUICK_BACKEND=software
    case "$name" in dpr125-*) export QT_SCALE_FACTOR=1.25 ;; esac
    if [ "$a11y" = yes ]; then
      eval "$(dbus-launch --sh-syntax)"
      /usr/libexec/at-spi-bus-launcher --launch-immediately > "$dir/at-spi.log" 2>&1 &
      sleep 1
      export QT_LINUX_ACCESSIBILITY_ALWAYS_ON=1
      python3 "$here/atspi.py" listen 100 > "$dir/atspi-focus.txt" 2>&1 &
      hold=90
    fi
    "$app" --out "$dir" --pass "$name" --hold "$hold" $animator > "$dir/app.log" 2>&1 &
    pid=$!
    if [ "$a11y" = yes ]; then
      for _ in $(seq 600); do
        [ -f "$dir/ready" ] && break
        sleep 0.25
      done
      timeout 60 python3 "$here/atspi.py" tree > "$dir/atspi-tree.txt" 2>&1
      log "$name: $(tail -n 1 "$dir/atspi-tree.txt")"
      timeout 30 python3 "$here/atspi.py" act "Mark read" 2 > "$dir/atspi-act.txt" 2>&1
      log "$name: $(tail -n 1 "$dir/atspi-act.txt")"
      sleep 1
      timeout 30 python3 "$here/atspi.py" menu "Mark read" > "$dir/atspi-menu.txt" 2>&1
      log "$name: $(tail -n 1 "$dir/atspi-menu.txt")"
      sleep 2
      touch "$dir/done"
    fi
    ( sleep 240 && kill "$pid" ) > /dev/null 2>&1 &
    watchdog=$!
    wait "$pid"
    code=$?
    kill "$watchdog" 2> /dev/null
    log "$name: exit $code"
    [ "$a11y" = yes ] && kill "$DBUS_SESSION_BUS_PID" 2> /dev/null
    exit "$code"
  ) || failed=$((failed + 1))
  grep -E 'pass |first frame|wait check|graphics API|GL_RENDERER|Graphics API|render loop|Using|open:|phase (fling|burst|churn): |phase (fling|burst|churn) (frames|frame total|frame interval|take to applied|take to frame swapped|applied to frame|layout|text measured|gui thread per block|gui thread parts|gui thread per row|records per block|mount ints)|to applied|records applied|layout errors|text item|mount:|a11y first row|memory at the end|accessibility (action|press)|focus (set|moved)|context menu|gen writes|qt (warning|critical)|qml component|row component|row moves|tap target|flick ' "$dir/stream.txt" | head -n 200 | tee -a "$out/run.log"
  local problems= warnings applied
  grep -q 'layout errors 0,' "$dir/stream.txt" || problems="$problems no \"layout errors 0\";"
  warnings=$(grep -E 'qt (warning|critical):' "$dir/stream.txt" | grep -v -c 'AtSpiAdaptor')
  [ "${warnings:-0}" = 0 ] || problems="$problems $warnings Qt warnings;"
  applied=$(grep -o 'records applied in [0-9]* blocks' "$dir/stream.txt" | tail -n 1 | cut -d ' ' -f 4)
  [ "${applied:-0}" -gt 0 ] || problems="$problems no blocks applied;"
  grep -q ' tap to applied: ' "$dir/stream.txt" || problems="$problems no answer to the tap;"
  local count
  count=$(grep -c 'context menu opened by ' "$dir/stream.txt")
  [ "$count" = 4 ] || problems="$problems $count menu openings of 4;"
  grep -q 'context menu after the menu key: opened 1, .*focus on [A-Za-z_0-9]*MenuItem[A-Za-z_0-9]* "Pin"$' "$dir/stream.txt" || problems="$problems no focus on the first item after the menu key;"
  grep -q 'context menu after the right button: opened 1, .*focus on QQuickPopupItem$' "$dir/stream.txt" || problems="$problems no focus on the menu after the right button;"
  grep -q 'context menu after Down: opened 1, .*focus on [A-Za-z_0-9]*MenuItem[A-Za-z_0-9]* "Mark read"$' "$dir/stream.txt" || problems="$problems no focus on the second item after Down;"
  grep -q 'context menu after Return: opened 0, .*focus on RowItem[A-Za-z_0-9]* row ' "$dir/stream.txt" || problems="$problems no return to the row after Return;"
  grep -q 'context menu after Shift+F10: opened 1, .*focus on [A-Za-z_0-9]*MenuItem[A-Za-z_0-9]* "Pin"$' "$dir/stream.txt" || problems="$problems no focus on the first item after Shift+F10;"
  count=$(grep -c 'context menu after Escape: opened 0, .*focus on RowItem[A-Za-z_0-9]* row ' "$dir/stream.txt")
  [ "$count" = 2 ] || problems="$problems $count returns to the row after Escape of 2;"
  count=$(grep -c ' context menu Mark read to applied: ' "$dir/stream.txt")
  [ "$count" = 2 ] || problems="$problems $count menu choices applied of 2;"
  count=$(grep -c ' focus kept on row ' "$dir/stream.txt")
  [ "$count" -ge 2 ] || problems="$problems focus kept $count times, fewer than 2;"
  count=$(grep -E -c 'focus (set|moved by Tab): the row at index [0-9]+ is row ([0-9]+); the focused row is \2,' "$dir/stream.txt")
  [ "$count" = 5 ] || problems="$problems $count of 5 focus steps on the expected row;"
  grep -q "line count differs from QTextLayout's 0, truncation differs from QTextLayout's elision 0," "$dir/stream.txt" || problems="$problems line count or elision differs;"
  case "$name" in
    dpr125-*) ;;
    *) grep -q 'height differs from the engine frame by more than 0.5 px 0,' "$dir/stream.txt" || problems="$problems text heights differ;" ;;
  esac
  if [ "$a11y" = yes ]; then
    python3 "$here/atspi.py" check "$dir/stream.txt" "$dir/atspi-focus.txt" > "$dir/atspi-check.txt" 2>&1 || problems="$problems an AT-SPI focus event missing at a menu step;"
    tee -a "$out/run.log" < "$dir/atspi-check.txt"
    grep -q ': True$' "$dir/atspi-act.txt" || problems="$problems the AT-SPI action failed;"
    grep -q '^popup menu "Actions" ' "$dir/atspi-menu.txt" || problems="$problems no AT-SPI popup menu named Actions;"
    grep -q ': True$' "$dir/atspi-menu.txt" || problems="$problems the AT-SPI press of the menu item failed;"
  fi
  if [ -n "$problems" ]; then
    log "error: $name failed:$problems"
    failed=$((failed + 1))
  fi
}

pass warm rhi no
pass rhi-1 rhi no
pass anim-1 rhi no --animator
pass sw-1 software no
pass rhi-2 rhi no
pass anim-2 rhi no --animator
pass sw-2 software no
pass rhi-3 rhi no
pass anim-3 rhi no --animator
pass sw-3 software no
pass dpr125-1 rhi no
pass a11y rhi yes
log "done, passes failed: $failed"
[ "$failed" = 0 ]
