#!/bin/bash

# Probes Qt Quick inside the desktop app's Compose window: xvfb (Xvfb, openbox), hidpi (the same at scale 2),
# xwayland (Xwayland of a headless Weston) or layers (Compose popups in their own windows).
# Usage: scripts/ci/qt-embed/linux-probe.sh <app dir> <output dir> <xvfb|hidpi|xwayland|layers>

set -uo pipefail

app_dir=$(cd "$1" && pwd)
export UI_OUT=$2
mode=$3
here=$(cd "$(dirname "$0")" && pwd)
ui=$here/../desktop-linux/ui
export UI_STATE=$UI_OUT/state
state=$UI_STATE
probe_log=$UI_OUT/probe.log
checks=$UI_OUT/checks.txt
mkdir -p "$UI_OUT" "$state/data" "$state/config" "$state/tmp" "$state/ocr"
: > "$checks"
: > "$probe_log"
export SXQT_LOG=$probe_log
pids=()

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$UI_OUT/steps.log"
}

check() {
  local what=$1
  shift
  if "$@"; then
    echo "PASS $what" | tee -a "$checks"
  else
    echo "FAIL $what" | tee -a "$checks"
  fi
}

cleanup() {
  [ -f "$state/app.pid" ] && kill "$(cat "$state/app.pid")" 2> /dev/null
  ibus exit 2> /dev/null
  for pid in "${pids[@]}"; do kill "$pid" 2> /dev/null; done
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ] && [ -s "$checks" ]; then
    {
      echo "### Qt embedding probe: $mode"
      echo
      sed 's/^/- /' "$checks"
    } >> "$GITHUB_STEP_SUMMARY"
  fi
  cat "$checks"
}
trap cleanup EXIT

start_display() {
  pkill -KILL -f "$app_dir/bin/simplex" 2> /dev/null
  pkill -KILL -f 'bin/orca' 2> /dev/null
  pkill -KILL -x Xvfb 2> /dev/null
  pkill -KILL -x sway 2> /dev/null
  sleep 1
  case "$mode" in
    xwayland)
      export XDG_RUNTIME_DIR=$state/runtime
      mkdir -p "$XDG_RUNTIME_DIR"
      chmod 700 "$XDG_RUNTIME_DIR"
      local before
      before=$(ls /tmp/.X11-unix 2> /dev/null)
      printf 'xwayland force\noutput HEADLESS-1 resolution 1440x900\n' > "$state/sway.conf"
      WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway --config "$state/sway.conf" \
        > "$UI_OUT/sway.log" 2>&1 &
      pids+=($!)
      for _ in $(seq 40); do
        WAYLAND_DISPLAY=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -type s -name 'wayland-*' -printf '%f\n' | head -n 1)
        [ -n "$WAYLAND_DISPLAY" ] && break
        sleep 0.5
      done
      export WAYLAND_DISPLAY
      for _ in $(seq 40); do
        x=$(comm -13 <(echo "$before") <(ls /tmp/.X11-unix 2> /dev/null) | head -n 1)
        [ -n "$x" ] && break
        sleep 0.5
      done
      export UI_DISPLAY=":${x#X}"
      ;;
    hidpi)
      export UI_DISPLAY=:99
      Xvfb "$UI_DISPLAY" -screen 0 2880x1800x24 -nolisten tcp > "$UI_OUT/xvfb.log" 2>&1 &
      pids+=($!)
      ;;
    *)
      export UI_DISPLAY=:99
      Xvfb "$UI_DISPLAY" -screen 0 1440x900x24 -nolisten tcp > "$UI_OUT/xvfb.log" 2>&1 &
      pids+=($!)
      ;;
  esac
  export DISPLAY=$UI_DISPLAY
  for _ in $(seq 40); do
    xdpyinfo > /dev/null 2>&1 && break
    sleep 0.5
  done
  xdpyinfo | grep -E 'dimensions|resolution' | tee -a "$UI_OUT/display.txt"
  if [ "$mode" = hidpi ]; then
    echo "Xft.dpi: 192" | xrdb -nocpp -merge
    xrdb -query | tee -a "$UI_OUT/display.txt"
  fi
  if [ "$mode" != xwayland ]; then
    openbox --sm-disable > "$UI_OUT/openbox.log" 2>&1 &
    pids+=($!)
  fi
  log "display $DISPLAY ($mode), wayland ${WAYLAND_DISPLAY:-none}"
}

start_services() {
  eval "$(dbus-launch --sh-syntax)"
  pids+=("$DBUS_SESSION_BUS_PID")
  /usr/libexec/at-spi-bus-launcher --launch-immediately > "$UI_OUT/at-spi.log" 2>&1 &
  pids+=($!)
  ibus-daemon --daemonize --replace --verbose > "$UI_OUT/ibus.log" 2>&1
  for _ in $(seq 40); do
    ibus list-engine > /dev/null 2>&1 && break
    sleep 0.5
  done
  export IBUS_ADDRESS IBUS_ADDRESS_FILE
  IBUS_ADDRESS=$(ibus address)
  IBUS_ADDRESS_FILE=$(ls -t "$HOME"/.config/ibus/bus/* | head -n 1)
  gsettings set org.freedesktop.ibus.general use-global-engine true 2> /dev/null
  ibus list-engine | grep -iE 'pinyin|xkb:us::eng' | tee "$UI_OUT/ibus-engines.txt"
  log "session bus $DBUS_SESSION_BUS_ADDRESS, ibus $IBUS_ADDRESS from $IBUS_ADDRESS_FILE"
}

start_app() {
  local probe=$1 java_options=${2:-}
  log "start app: probe \"$probe\", JVM options \"$java_options\""
  (
    [ -n "$probe" ] && export SIMPLEX_QT_PROBE=$probe
    unset WAYLAND_DISPLAY
    export XDG_DATA_HOME=$state/data XDG_CONFIG_HOME=$state/config
    export JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=$state/tmp -Dskiko.renderApi=SOFTWARE $java_options"
    export LD_LIBRARY_PATH=$app_dir/lib/app/resources
    export QT_LINUX_ACCESSIBILITY_ALWAYS_ON=1 QT_IM_MODULE=ibus SXQT_SOFTWARE=1 QT_LOGGING_RULES="qt.qpa.input.methods=true"
    [ "$mode" = hidpi ] && export GDK_SCALE=2
    exec setsid "$app_dir/bin/simplex" < /dev/null >> "$UI_OUT/app.log" 2>&1
  ) &
  echo $! > "$state/app.pid"
  started_at=$(date +%s%3N)
  win=$(timeout 180 xdotool search --sync --onlyvisible --name '^SimpleX$' | head -n 1)
  if [ -z "$win" ]; then
    log "error: no app window"
    return 1
  fi
  log "app window $win after $(($(date +%s%3N) - started_at)) ms"
  geometry
}

stop_app() {
  local pid
  pid=$(cat "$state/app.pid")
  kill "$pid" 2> /dev/null
  for _ in $(seq 20); do
    kill -0 "$pid" 2> /dev/null || break
    sleep 0.5
  done
  kill -9 "$pid" 2> /dev/null
  rm -f "$state/app.pid"
  log "app stopped"
}

geometry() {
  local info
  info=$(timeout 10 xwininfo -id "$win")
  X=$(sed -n 's/.*Absolute upper-left X: *//p' <<< "$info")
  Y=$(sed -n 's/.*Absolute upper-left Y: *//p' <<< "$info")
  WIDTH=$(sed -n 's/^ *Width: *//p' <<< "$info")
  HEIGHT=$(sed -n 's/^ *Height: *//p' <<< "$info")
  layout
}

calibrate() {
  local x y
  [ "$mode" != xwayland ] || return 0
  if ! read -r x y _ < <("$ui" find "Compose menu"); then
    log "calibration: \"Compose menu\" not found, keeping the window's position"
    return 0
  fi
  log "calibration: \"Compose menu\" at $x,$y; expected at $menu_x,$buttons_y"
  Y=$((y - 30 * s))
  X=$((x - 87 * s - WIDTH + pane_width))
  layout
}

layout() {
  s=${scale:-1}
  pane_width=$(((WIDTH + 1) / 2))
  pane_x=$((X + WIDTH - pane_width))
  menu_x=$((pane_x + 87 * s))
  alert_x=$((pane_x + 245 * s))
  toggle_x=$((pane_x + 403 * s))
  buttons_y=$((Y + 30 * s))
  field_x=$((pane_x + pane_width / 2))
  above_y=$((Y + 78 * s))
  below_y=$((Y + HEIGHT - 34 * s))
  qt_top=$((Y + 108 * s))
  qt_bottom=$((Y + HEIGHT - 64 * s))
  qt_field_y=$((qt_bottom - 30 * s))
  qt_size="$(((pane_width - 24 * s) / s))x$(((HEIGHT - 172 * s) / s))"
  log "window $X,$Y ${WIDTH}x$HEIGHT: pane at $pane_x, Qt area $qt_top-$qt_bottom, $qt_size"
}

row_y() {
  echo $((qt_top + (31 + 32 + 64 * $1) * s))
}

shot() {
  local n f
  n=$(find "$UI_OUT" -maxdepth 1 -name '[0-9][0-9]-*.png' | wc -l)
  f=$(printf '%s/%02d-%s.png' "$UI_OUT" $((n + 1)) "$1")
  if [ "$mode" = xwayland ]; then
    timeout 20 import -window "$win" "$f"
  else
    timeout 20 import -window root "$f"
  fi
  log "shot $(basename "$f")"
}

click() {
  timeout 10 xdotool mousemove "$1" "$2" click "${3:-1}"
  sleep 1
  log "click $1,$2"
}

key() {
  for k in "$@"; do
    timeout 10 xdotool key --delay 80 -- "$k"
  done
  sleep 1
  log "key $*"
}

type_text() {
  timeout 20 xdotool type --delay 60 -- "$1"
  sleep 1
  log "type \"$1\""
}

qt_state() {
  grep -a 'sxqt .* state ' "$probe_log" | tail -n 1
}

state_has() {
  qt_state | grep -qF -- "$1"
}

preedit_shown() {
  for _ in $(seq 20); do
    qt_state | grep -q 'preedit="[^"]' && return 0
    sleep 0.25
  done
  return 1
}

scrolled_down() {
  local y
  y=$(qt_state | grep -oE 'contentY=[0-9.]+' | cut -d= -f2)
  awk -v y="${y:-0}" 'BEGIN { exit !(y > 0) }'
}

state_shows() {
  for _ in $(seq 20); do
    state_has "$1" && return 0
    sleep 0.25
  done
  return 1
}

ocr_has() {
  [ "$mode" != xwayland ] && "$ui" find "$1" > /dev/null 2>&1
}

memory() {
  local pid
  pid=$(cat "$state/app.pid")
  {
    echo "== $1"
    grep -E 'VmRSS|RssAnon|RssFile|RssShmem|VmHWM|Threads' "/proc/$pid/status"
    awk '
      /^[0-9a-f]+-[0-9a-f]+ / { path = $6 }
      /^Rss:/ { if (path ~ /\/resources\/qt\//) qt += $2; else if (path == "" || path ~ /^\[/) anon += $2; else files += $2 }
      END { printf "Rss of Qt files %d kB, other files %d kB, anonymous %d kB\n", qt, files, anon }
    ' "/proc/$pid/smaps"
  } | tee -a "$UI_OUT/memory.txt"
  cp "/proc/$pid/smaps" "$UI_OUT/smaps-$1.txt"
}

loaded_qt_files() {
  local pid
  pid=$(cat "$state/app.pid")
  grep -o '/[^ ]*/resources/qt/[^ ]*' "/proc/$pid/maps" | sort -u > "$UI_OUT/qt-loaded.txt"
  if [ ! -s "$UI_OUT/qt-loaded.txt" ]; then
    log "no Qt files mapped by the app"
    return 0
  fi
  xargs -a "$UI_OUT/qt-loaded.txt" du -b | sort -n | tee "$UI_OUT/qt-loaded-sizes.txt"
  awk '{ s += $1 } END { printf "Qt files mapped by the app: %d files, %.1f MB\n", NR, s / 1e6 }' "$UI_OUT/qt-loaded-sizes.txt" | tee -a "$UI_OUT/memory.txt"
  tar -C / -cJf "$UI_OUT/qt-loaded.tar.xz" $(sed 's|^/||' "$UI_OUT/qt-loaded.txt")
  echo "compressed (tar.xz): $(stat -c %s "$UI_OUT/qt-loaded.tar.xz") bytes" | tee -a "$UI_OUT/memory.txt"
  rm "$UI_OUT/qt-loaded.tar.xz"
}

windows_tree() {
  timeout 10 xwininfo -root -tree > "$UI_OUT/x-windows-$1.txt" 2>&1
  timeout 10 xwininfo -tree -id "$win" > "$UI_OUT/x-app-window-$1.txt" 2>&1
  log "x window trees saved ($1)"
}

atspi_tree() {
  timeout 60 python3 "$here/atspi.py" tree > "$UI_OUT/atspi-tree-$1.txt" 2>&1
  log "AT-SPI tree saved ($1): $(grep -c 'list item' "$UI_OUT/atspi-tree-$1.txt") list items"
}

onboarding() {
  start_app ""
  "$ui" wait "Create your profile" 180 || return 1
  "$ui" click-text "Create your profile"
  "$ui" wait "Create profile" 30
  "$ui" click-text "Enter profile name"
  "$ui" type qtprobe
  "$ui" click-text "Create profile"
  "$ui" wait "Use random passphrase" 60
  "$ui" click-text "Use random passphrase"
  "$ui" wait "OK" 10
  "$ui" click-text "OK"
  "$ui" wait "Continue" 60
  "$ui" click-text "Continue"
  "$ui" wait "Accept" 30
  "$ui" click-text "Accept"
  "$ui" wait "Talk to someone" 60
  sleep 3
  shot chat-list-without-qt
  stop_app
}

show_qt() {
  memory before-qt
  local shown_at
  shown_at=$(date +%s%3N)
  click "$toggle_x" "$buttons_y"
  for _ in $(seq 60); do
    grep -aq 'qt event Ready' "$probe_log" && break
    sleep 0.5
  done
  log "Qt view shown: first frame event $(($(date +%s%3N) - shown_at)) ms after the click"
  grep -aE 'sxqt .* (started|attached|xlib handlers)|qt started|qt event Ready' "$probe_log" | tee -a "$UI_OUT/timings.txt"
  sleep 5
  memory after-qt
}

focus_and_typing() {
  python3 "$here/atspi.py" events 90 > "$UI_OUT/atspi-events.txt" 2>&1 &
  local events=$!
  sleep 2
  click "$field_x" "$above_y"
  type_text "above"
  shot compose-field-above-typed
  key Tab
  check "Tab from the Compose field above focuses the first Qt row" state_shows "focusItem=QQuickRectangle/:Alice Wong"
  check "the Qt window is Qt's focus window after Tab" state_shows "focusWindow=view"
  shot tab-into-qt
  key Down Down
  check "Down Down moves the Qt list to the third row" state_shows "currentIndex=2"
  shot qt-list-down-down
  key Tab
  check "Tab moves to the Qt text field" state_shows "focusItem=QQuickTextInput/field"
  type_text "hello qt"
  check "typing reaches the Qt text field" state_shows 'field="hello qt"'
  shot qt-field-typed
  key Tab
  check "Tab from the Qt text field leaves Qt" state_shows "focusWindow=none"
  type_text "below"
  check "typing after Tab out reaches the Compose field below, not Qt" state_has 'field="hello qt"'
  shot compose-field-below-typed
  key shift+Tab
  check "Shift+Tab from the Compose field below returns to the Qt text field" state_shows "focusItem=QQuickTextInput/field"
  key shift+Tab
  check "Shift+Tab moves to the Qt list" state_shows "focusItem=QQuickRectangle/:Carol Diaz"
  key shift+Tab
  check "Shift+Tab from the Qt list leaves Qt" state_shows "focusWindow=none"
  type_text "X"
  shot shift-tab-out
  click "$field_x" "$(row_y 4)"
  check "a click on the fifth Qt row selects it and focuses Qt" state_shows "currentIndex=4"
  check "Qt is focused after the click" state_shows "focusWindow=view"
  shot qt-row-clicked
  click "$field_x" "$qt_field_y"
  type_text " click"
  check "a click on the Qt field and typing reach it" state_shows 'field="hello qt click"'
  click "$field_x" "$below_y"
  type_text "Z"
  check "a click on the Compose field below takes the typing from Qt" state_has 'field="hello qt click"'
  check "Qt is not focused after the click on Compose" state_shows "focusWindow=none"
  shot click-back-to-compose
  sleep 2
  kill "$events" 2> /dev/null
  wait "$events" 2> /dev/null
  grep -c . "$UI_OUT/atspi-events.txt" | xargs -I{} log "AT-SPI events recorded: {}"
}

input_method() {
  if [ "$mode" = xwayland ]; then
    click "$field_x" "$above_y"
    key Tab Tab
  else
    click "$field_x" "$qt_field_y"
  fi
  key ctrl+a BackSpace
  ibus engine libpinyin
  log "ibus engine: $(ibus engine)"
  type_text "nihao"
  sleep 1
  shot ime-preedit
  check "the input method composes in the Qt field (preedit shown)" preedit_shown
  key space
  sleep 1
  shot ime-committed
  check "the input method commits Chinese text into the Qt field" state_shows 'field="你好'
  python3 "$here/atspi.py" text "Qt message" > "$UI_OUT/atspi-field-text.txt" 2>&1
  log "the field's text over AT-SPI: $(cat "$UI_OUT/atspi-field-text.txt")"
  ibus engine xkb:us::eng
}

scrolling() {
  timeout 10 xdotool mousemove "$field_x" "$(row_y 2)"
  sleep 0.5
  timeout 10 xdotool click --repeat 5 --delay 120 5
  sleep 2
  qt_state | grep -oE 'contentY=[0-9.]+' | tee -a "$UI_OUT/scroll.txt"
  check "the mouse wheel over the Qt list scrolls it down" scrolled_down
  shot wheel-scrolled
  timeout 10 xdotool click --repeat 5 --delay 120 4
  sleep 2
  qt_state | grep -oE 'contentY=[0-9.]+' | tee -a "$UI_OUT/scroll.txt"
}

stacking() {
  click "$alert_x" "$buttons_y"
  sleep 2
  shot compose-alert-over-qt
  check "observation: the Compose alert shows its text over the Qt area" ocr_has "A Compose dialog over the Qt view"
  key Return
  sleep 1
  click "$menu_x" "$buttons_y"
  sleep 1
  shot compose-menu-over-qt
  check "observation: \"Menu item four\" (over the Qt area) is visible" ocr_has "Menu item four"
  check "observation: \"Menu item one\" (over Compose) is visible" ocr_has "Menu item one"
  key Escape
  sleep 1
}

resize_and_move() {
  timeout 20 xdotool windowsize "$win" 1100 700
  sleep 3
  geometry
  calibrate
  shot resized-smaller
  check "the Qt view follows the window's resize to $qt_size" state_shows "geometry=0,0 $qt_size "
  qt_state | tee -a "$UI_OUT/resize.txt"
  timeout 20 xdotool windowmove "$win" 200 120
  sleep 3
  geometry
  calibrate
  shot moved
  windows_tree moved
  timeout 20 xdotool windowsize "$win" 1366 768
  timeout 20 xdotool windowmove "$win" 0 0
  sleep 3
  geometry
  calibrate
  qt_state | tee -a "$UI_OUT/resize.txt"
  shot restored
}

orca_reads() {
  command -v orca > /dev/null || return 0
  gsettings set org.gnome.desktop.interface toolkit-accessibility true 2> /dev/null
  timeout -k 5 90 orca --replace --disable=speech --debug-file="$UI_OUT/orca-debug.txt" > "$UI_OUT/orca.log" 2>&1 &
  sleep 15
  click "$field_x" "$above_y"
  key Tab
  sleep 2
  key Down
  sleep 2
  key Down
  sleep 2
  key Tab
  sleep 2
  pkill -KILL -f 'bin/orca' 2> /dev/null
  sleep 1
  grep -aE 'BRAILLE LINE|Changing locus of focus' "$UI_OUT/orca-debug.txt" > "$UI_OUT/orca-presented.txt" 2> /dev/null
  log "Orca presentation lines: $(grep -c . "$UI_OUT/orca-presented.txt" 2> /dev/null)"
  grep -a "BRAILLE LINE" "$UI_OUT/orca-presented.txt" | grep -oE "[A-Z][a-z]+ [A-Z][a-z]+, [^']*, [0-9A-Za-z:]+ list item" | sort -u > "$UI_OUT/orca-rows.txt"
  check "Orca presents the focused Qt row by its name" [ -s "$UI_OUT/orca-rows.txt" ]
  check "Orca follows the Down key to the next Qt rows" [ "$(wc -l < "$UI_OUT/orca-rows.txt")" -ge 2 ]
  check "Orca follows Tab to the Qt text field" grep -q "BRAILLE LINE.*Qt message" "$UI_OUT/orca-presented.txt"
}

start_display
start_services

case "$mode" in
  xvfb)
    onboarding || log "onboarding did not reach the chat list"
    start_app 1
    "$ui" wait "Show Qt view" 120
    calibrate
    shot pane-before-qt
    show_qt
    shot qt-shown
    loaded_qt_files
    windows_tree shown
    check "the Qt rows are drawn in the app window" ocr_has "Alice Wong"
    atspi_tree shown
    check "AT-SPI lists the Qt rows with names" grep -q 'list item "Alice Wong, See you at ten tomorrow, 10:42"' "$UI_OUT/atspi-tree-shown.txt"
    focus_and_typing
    input_method
    scrolling
    stacking
    resize_and_move
    atspi_tree end
    orca_reads
    click "$toggle_x" "$buttons_y"
    sleep 2
    shot qt-hidden
    memory qt-hidden
    click "$toggle_x" "$buttons_y"
    sleep 3
    shot qt-shown-again
    check "the Qt view shows again after it was hidden" ocr_has "Qt Quick list"
    stop_app
    ;;
  layers)
    onboarding || log "onboarding did not reach the chat list"
    start_app shown "-Dcompose.layers.type=WINDOW"
    sleep 10
    calibrate
    shot qt-shown
    stacking
    stop_app
    ;;
  hidpi)
    scale=2
    start_app shown
    sleep 12
    geometry
    calibrate
    shot qt-shown-scale-2
    grep -aE 'sxqt .* attached|qt-probe .* attach:' "$probe_log" | tee -a "$UI_OUT/scale.txt"
    qt_state | tee -a "$UI_OUT/scale.txt"
    check "Qt runs at device pixel ratio 2 beside Compose at scale 2" state_shows "dpr=2"
    click "$field_x" "$above_y"
    key Tab
    check "Tab reaches the Qt list at scale 2" state_shows "focusItem=QQuickRectangle/:Alice Wong"
    shot tab-into-qt-scale-2
    stop_app
    ;;
  xwayland)
    start_app shown
    sleep 12
    shot qt-shown
    windows_tree shown
    atspi_tree shown
    check "AT-SPI lists the Qt rows with names under XWayland" grep -q 'list item "Alice Wong, See you at ten tomorrow, 10:42"' "$UI_OUT/atspi-tree-shown.txt"
    check "the app window still exists under XWayland" timeout 10 xwininfo -id "$win"
    click "$field_x" "$above_y"
    type_text "above"
    key Tab
    check "Tab from Compose reaches the Qt list under XWayland" state_shows "focusItem=QQuickRectangle/:Alice Wong"
    key Tab
    type_text "wayland"
    check "typing reaches the Qt field under XWayland" state_shows 'field="wayland"'
    key Tab
    check "Tab leaves Qt under XWayland" state_shows "focusWindow=none"
    shot xwayland-focus
    input_method
    scrolling
    stop_app
    ;;
esac
