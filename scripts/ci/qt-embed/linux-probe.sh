#!/bin/bash

# Probes Qt Quick inside the desktop app's Compose window. Modes: xvfb (Xvfb, openbox, IBus), fcitx (the same with
# Fcitx 5), hidpi (scale 2), zoom (the app's zoom 1.5 and font scale 1.25), layers (Compose popups in their own windows),
# xwayland (Xwayland of a headless sway), layers-sway (popups in their own windows under sway, with the xvfb mode's
# profile from STATE_FROM), video (a recorded session in two segments, seg1.mkv and seg2.mkv, with their captions).
# Usage: scripts/ci/qt-embed/linux-probe.sh <app dir> <output dir> <mode>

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
commands=$UI_OUT/commands.txt
mkdir -p "$UI_OUT" "$state/data" "$state/config" "$state/tmp" "$state/ocr"
: > "$checks"
: > "$probe_log"
: > "$commands"
export SXQT_LOG=$probe_log SXQT_COMMANDS=$commands
pids=()
case "$mode" in
  xwayland | layers-sway) wayland=yes ;;
  *) wayland=no ;;
esac
case "$mode" in
  fcitx) im=fcitx ;;
  *) im=ibus ;;
esac

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$UI_OUT/steps.log"
}

now() {
  date +%s%3N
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
  pkill -x fcitx5 2> /dev/null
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
  pkill -KILL -x fcitx5 2> /dev/null
  sleep 1
  if [ "$wayland" = yes ]; then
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
  elif [ "$mode" = hidpi ]; then
    export UI_DISPLAY=:99
    Xvfb "$UI_DISPLAY" -screen 0 2880x1800x24 -nolisten tcp > "$UI_OUT/xvfb.log" 2>&1 &
    pids+=($!)
  else
    export UI_DISPLAY=:99
    Xvfb "$UI_DISPLAY" -screen 0 1440x900x24 -nolisten tcp > "$UI_OUT/xvfb.log" 2>&1 &
    pids+=($!)
  fi
  export DISPLAY=$UI_DISPLAY
  for _ in $(seq 40); do
    xdpyinfo > /dev/null 2>&1 && break
    sleep 0.5
  done
  xdpyinfo | grep -E 'dimensions|resolution' | tee -a "$UI_OUT/display.txt"
  if [ "$wayland" = no ]; then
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
  if [ "$im" = fcitx ]; then
    mkdir -p "$HOME/.config/fcitx5"
    printf '%s\n' '[Groups/0]' 'Name=Default' 'Default Layout=us' 'DefaultIM=pinyin' '' \
      '[Groups/0/Items/0]' 'Name=keyboard-us' 'Layout=' '' '[Groups/0/Items/1]' 'Name=pinyin' 'Layout=' '' \
      '[GroupOrder]' '0=Default' > "$HOME/.config/fcitx5/profile"
    fcitx5 -d -r > "$UI_OUT/fcitx5.log" 2>&1
    for _ in $(seq 40); do
      fcitx5-remote > /dev/null 2>&1 && break
      sleep 0.5
    done
    export XMODIFIERS=@im=fcitx
    log "session bus $DBUS_SESSION_BUS_ADDRESS, fcitx5 state $(fcitx5-remote), XMODIFIERS $XMODIFIERS"
  else
    ibus-daemon --daemonize --replace --verbose > "$UI_OUT/ibus.log" 2>&1
    for _ in $(seq 40); do
      ibus list-engine > /dev/null 2>&1 && break
      sleep 0.5
    done
    export IBUS_ADDRESS_FILE
    IBUS_ADDRESS_FILE=$(ls -t "$HOME"/.config/ibus/bus/* | head -n 1)
    gsettings set org.freedesktop.ibus.general use-global-engine true 2> /dev/null
    export XMODIFIERS=@im=ibus
    log "session bus $DBUS_SESSION_BUS_ADDRESS, ibus address file $IBUS_ADDRESS_FILE, XMODIFIERS $XMODIFIERS"
  fi
}

start_app() {
  local probe=$1 java_options=${2:-}
  log "start app: probe \"$probe\", JVM options \"$java_options\""
  (
    [ -n "$probe" ] && export SIMPLEX_QT_PROBE=$probe
    unset WAYLAND_DISPLAY QT_IM_MODULE QT_IM_MODULES
    export XDG_DATA_HOME=$state/data XDG_CONFIG_HOME=$state/config
    export JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=$state/tmp -Dskiko.renderApi=SOFTWARE $java_options"
    export LD_LIBRARY_PATH=$app_dir/lib/app/resources
    export QT_LINUX_ACCESSIBILITY_ALWAYS_ON=1 SXQT_SOFTWARE=1 QT_LOGGING_RULES="qt.qpa.input.methods=true"
    [ "$mode" = hidpi ] && export GDK_SCALE=2
    exec setsid "$app_dir/bin/simplex" < /dev/null >> "$UI_OUT/app.log" 2>&1
  ) &
  app_pid=$!
  echo "$app_pid" > "$state/app.pid"
  : > "$commands"
  started_at=$(now)
  win=$(timeout 180 xdotool search --sync --onlyvisible --name '^SimpleX$' | head -n 1)
  if [ -z "$win" ]; then
    log "error: no app window"
    return 1
  fi
  log "app window $win after $(($(now) - started_at)) ms"
  geometry
}

alive() {
  ps -o stat= -p "$1" | grep -qv Z
}

stop_app() {
  local pid
  pid=$(cat "$state/app.pid")
  kill "$pid" 2> /dev/null
  for _ in $(seq 20); do
    alive "$pid" || break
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
  if ! read -r x y _ < <(ocr_find "Compose menu"); then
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

grab() {
  if [ "$wayland" = yes ]; then
    timeout 20 grim "$1"
  else
    timeout 20 import -window root "$1"
  fi
}

shot() {
  local n f
  n=$(find "$UI_OUT" -maxdepth 1 -name '[0-9][0-9]-*.png' | wc -l)
  f=$(printf '%s/%02d-%s.png' "$UI_OUT" $((n + 1)) "$1")
  grab "$f"
  log "shot $(basename "$f")"
}

ocr_find() {
  local o=$state/ocr
  grab "$o/screen.png" || return 1
  convert "$o/screen.png" -colorspace Gray -depth 8 "$o/gray.pgm"
  convert "$o/gray.pgm" -resize 200% -lat 60x60-5% "$o/dark.png"
  convert "$o/gray.pgm" \( +clone -morphology Erode Rectangle:9x1 -morphology Erode Rectangle:1x9 -morphology Dilate Rectangle:9x1 -morphology Dilate Rectangle:1x9 \) -compose Difference -composite -negate -resize 200% "$o/light.png"
  tesseract "$o/dark.png" "$o/dark" --psm 11 tsv > /dev/null 2>&1
  tesseract "$o/light.png" "$o/light" --psm 11 tsv > /dev/null 2>&1
  python3 "$here/../desktop-linux/screen-text.py" 2 "$o" find "$1"
}

ocr_has() {
  ocr_find "$1" > /dev/null 2>&1
}

wait_text() {
  local start deadline
  start=$(now)
  deadline=$((start + $2 * 1000))
  until ocr_has "$1"; do
    [ "$(now)" -lt "$deadline" ] || return 1
    sleep 0.2
  done
  echo $(($(now) - start))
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

state_shows() {
  for _ in $(seq 20); do
    state_has "$1" && return 0
    sleep 0.25
  done
  return 1
}

state_value() {
  qt_state | grep -oE "$1=[^ ]+" | cut -d= -f2
}

composing() {
  for _ in $(seq 20); do
    qt_state | grep -q 'field="" preedit="[^"]' && return 0
    sleep 0.25
  done
  return 1
}

first_after() {
  grep -a "$1" "$probe_log" | awk -v since="$2" '$2 >= since { print $2 - since; found = 1; exit } END { if (!found) print "never" }'
}

compose_value() {
  grep -a "qt-probe .* compose field \"$1\": " "$probe_log" | tail -n 1 | sed 's/.*compose field "[^"]*": "\(.*\)"$/\1/'
}

compose_is() {
  for _ in $(seq 20); do
    [ "$(compose_value "$1")" = "$2" ] && return 0
    sleep 0.25
  done
  return 1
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
  local rows
  rows=$(grep -c 'list item' "$UI_OUT/atspi-tree-$1.txt")
  echo "$1: $rows of 24 rows exposed" | tee -a "$UI_OUT/atspi-counts.txt"
  log "AT-SPI tree saved ($1): $rows list items"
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
  shown_at=$(now)
  click "$toggle_x" "$buttons_y"
  for _ in $(seq 60); do
    grep -aq 'qt event Ready' "$probe_log" && break
    sleep 0.5
  done
  log "Qt view shown: first frame event $(($(now) - shown_at)) ms after the click"
  grep -aE 'sxqt .* (started|attached|xlib handlers|input modules)|qt started|qt event Ready|qt first frame' "$probe_log" | tee -a "$UI_OUT/timings.txt"
  sleep 5
  memory after-qt
}

malicious_rows() {
  local events
  python3 "$here/atspi.py" events 40 > "$UI_OUT/atspi-events-$1.txt" 2>&1 &
  events=$!
  sleep 2
  click "$field_x" "$(row_y 0)"
  for _ in $(seq 14); do
    timeout 10 xdotool key Down
    sleep 0.3
  done
  sleep 3
  shot "malicious-rows-$1"
  kill "$events" 2> /dev/null
  wait "$events" 2> /dev/null
}

privacy() {
  ss -ltn | grep ':8765 ' | tee -a "$UI_OUT/listener-socket.txt"
  malicious_rows filtered
  check "a listener runs on the malicious row's address" grep -q ':8765 ' "$UI_OUT/listener-socket.txt"
  check "no connection reached the listener of the malicious row's URL" bash -c "[ ! -s '$UI_OUT/listener.log' ]"
  check "the image loader refused the malicious http URL" grep -aq "url refused: http://127.0.0.1:8765/avatar.png" "$probe_log"
  check "the image loader refused the file URL with a host" grep -aq "url refused: file://127.0.0.1/share/avatar.png" "$probe_log"
  check "the image loader refused the hostless file URL of a UNC path" grep -aqE 'url refused: file:.*127\.0\.0\.1/share/x\.png' "$probe_log"
  check "the malicious name reaches AT-SPI as literal text" grep -q 'Mallory <img src=' "$UI_OUT/atspi-events-filtered.txt"
  check "the malicious name is drawn as literal text" ocr_has "Mallory <img"
  for _ in $(seq 14); do timeout 10 xdotool key Up; done
  sleep 1
}

unfiltered() {
  local before
  before=$(wc -l < "$UI_OUT/listener.log")
  (
    export SXQT_UNFILTERED=1
    start_app shown
  )
  win=$(timeout 30 xdotool search --onlyvisible --name '^SimpleX$' | head -n 1)
  sleep 12
  geometry
  calibrate
  malicious_rows unfiltered
  log "control without the filters: listener lines $before before, $(wc -l < "$UI_OUT/listener.log") after"
  check "control: without the filters, the http URL reaches the listener" [ "$(wc -l < "$UI_OUT/listener.log")" -gt "$before" ]
  stop_app
}

focus_after_removal() {
  click "$field_x" "$(row_y 1)"
  log "AWT focus before the removal: $(grep -a 'awt focusOwner: [^n]' "$probe_log" | tail -n 1)"
  echo "toggle-qt" >> "$commands"
  sleep 2
  echo "toggle-qt" >> "$commands"
  sleep 3
  click "$field_x" "$above_y"
  click "$field_x" "$(row_y 2)"
  log "AWT focus after Qt was removed while focused, shown again, and clicked from Compose: $(grep -a 'awt focusOwner: [^n]' "$probe_log" | tail -n 1)"
  check "after Qt is removed while focused and shown again, a click from Compose into a row moves AWT's focus to the canvas" \
    bash -c "grep -a 'awt focusOwner: [^n]' '$probe_log' | tail -n 1 | grep -q QtHost"
}

click_focus() {
  local typed
  click "$field_x" "$above_y"
  click "$field_x" "$(row_y 1)"
  log "AWT focus after the first click into Qt: $(grep -a 'awt focusOwner: [^n]' "$probe_log" | tail -n 1)"
  check "the first click from Compose into a Qt row moves AWT's focus to the Qt canvas" \
    bash -c "grep -a 'awt focusOwner: [^n]' '$probe_log' | tail -n 1 | grep -q QtHost"
  click "$field_x" "$above_y"
  key Tab
  click "$field_x" "$(row_y 3)"
  typed=$(now)
  type_text "q"
  check "after Tab into Qt and a click on a row, a key reaches Qt" bash -c "[ '$(first_after '^sxqt [0-9]* key 81$' "$typed")' != never ]"
  click "$field_x" "$(row_y 2)"
  click "$field_x" "$(row_y 4)"
  click "$field_x" "$qt_field_y"
  key ctrl+a BackSpace
  type_text "three"
  check "after three clicks into Qt, typing reaches the Qt field" state_shows 'field="three"'
}

focus_and_typing() {
  python3 "$here/atspi.py" events 90 > "$UI_OUT/atspi-events.txt" 2>&1 &
  local events=$!
  sleep 2
  click "$field_x" "$above_y"
  type_text "above"
  check "typing reaches the Compose field above" compose_is "Compose field above" "above"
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
  check "typing in Qt does not reach the Compose field above" compose_is "Compose field above" "above"
  shot qt-field-typed
  key Tab
  check "Tab from the Qt text field leaves Qt" state_shows "focusWindow=none"
  type_text "below"
  check "typing after Tab out reaches the Compose field below" compose_is "Compose field below" "below"
  check "typing after Tab out does not reach Qt" state_has 'field="hello qt"'
  shot compose-field-below-typed
  key shift+Tab
  check "Shift+Tab from the Compose field below returns to the Qt text field" state_shows "focusItem=QQuickTextInput/field"
  key shift+Tab
  check "Shift+Tab moves to the Qt list" state_shows "focusItem=QQuickRectangle/:Carol Diaz"
  key shift+Tab
  check "Shift+Tab from the Qt list leaves Qt" state_shows "focusWindow=none"
  type_text "X"
  check "Shift+Tab out reaches the Compose field above" compose_is "Compose field above" "aboveX"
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
  check "a click on the Compose field below takes the typing" compose_is "Compose field below" "belowZ"
  check "typing after the click on Compose does not reach Qt" state_has 'field="hello qt click"'
  check "Qt is not focused after the click on Compose" state_shows "focusWindow=none"
  shot click-back-to-compose
  sleep 2
  kill "$events" 2> /dev/null
  wait "$events" 2> /dev/null
}

wheel_keeps_focus() {
  click "$field_x" "$below_y"
  key ctrl+a BackSpace
  type_text "w1"
  timeout 10 xdotool mousemove "$field_x" "$(row_y 2)"
  sleep 0.5
  timeout 10 xdotool click --repeat 3 --delay 150 5
  sleep 1
  type_text "w2"
  check "a wheel scroll over Qt leaves the keyboard focus in Compose" compose_is "Compose field below" "w1w2"
  check "Qt does not take focus on a wheel scroll" state_shows "focusWindow=none"
  grep -ac "canvas focus request without a cause ignored" "$probe_log" | xargs -I{} log "focus requests without a cause ignored: {}"
  timeout 10 xdotool click --repeat 3 --delay 150 4
  sleep 1
}

focus_qt_field() {
  if [ "$wayland" = yes ]; then
    click "$field_x" "$above_y"
    key Tab Tab
  else
    click "$field_x" "$qt_field_y"
  fi
  key ctrl+a BackSpace
}

input_method() {
  focus_qt_field
  check "Qt chose the session's input method module ($im)" grep -aq "input modules: QT_IM_MODULE \"\", QT_IM_MODULES \"$im;compose\"" "$probe_log"
  if [ "$im" = fcitx ]; then
    fcitx5-remote -s pinyin
    log "fcitx5 input method: $(fcitx5-remote -n)"
  else
    ibus engine libpinyin
    log "ibus engine: $(ibus engine)"
  fi
  type_text "nihao"
  sleep 1
  shot ime-preedit
  log "composing: $(qt_state | grep -o 'field=.*preedit="[^"]*"')"
  check "the $im input method composes in the Qt field: a preedit, the field still empty" composing
  key space
  sleep 1
  shot ime-committed
  check "the $im input method commits exactly 你好 into the Qt field" state_shows 'field="你好"'
  python3 "$here/atspi.py" text "Qt message" > "$UI_OUT/atspi-field-text.txt" 2>&1
  log "the field's text over AT-SPI: $(cat "$UI_OUT/atspi-field-text.txt")"
  if [ "$im" = fcitx ]; then
    fcitx5-remote -s keyboard-us
  else
    ibus engine xkb:us::eng
  fi
}

scrolling() {
  local before after
  before=$(state_value contentY)
  timeout 10 xdotool mousemove "$field_x" "$(row_y 2)"
  sleep 0.5
  timeout 10 xdotool click --repeat 5 --delay 120 5
  sleep 2
  after=$(state_value contentY)
  log "wheel: contentY $before -> $after"
  check "the mouse wheel over the Qt list scrolls it down" awk -v a="${before:-0}" -v b="${after:-0}" 'BEGIN { exit !(b > a) }'
  shot wheel-scrolled
  timeout 10 xdotool click --repeat 5 --delay 120 4
  sleep 2
}

clipboard() {
  focus_qt_field
  type_text "clip-from-qt"
  key ctrl+a ctrl+c
  click "$field_x" "$below_y"
  key ctrl+a ctrl+v
  check "text copied in the Qt field pastes into a Compose field" compose_is "Compose field below" "clip-from-qt"
  click "$field_x" "$above_y"
  key ctrl+a BackSpace
  type_text "clip-from-compose"
  key ctrl+a ctrl+c
  focus_qt_field
  key ctrl+v
  check "text copied in a Compose field pastes into the Qt field" state_shows 'field="clip-from-compose"'
  shot clipboard
}

stack_alert() {
  local ms
  timeout 10 xdotool mousemove "$alert_x" "$buttons_y" click 1 mousemove 5 5
  if ms=$(wait_text "A Compose dialog over the Qt view" 10); then
    log "alert text readable after $ms ms"
    echo "PASS observation: $1: the Compose alert shows its text over the Qt area, after $ms ms" | tee -a "$checks"
  else
    echo "FAIL observation: $1: the Compose alert shows its text over the Qt area" | tee -a "$checks"
  fi
  shot "alert-$1"
  key Return
  sleep 1
}

stack_menu() {
  local ms
  timeout 10 xdotool mousemove "$menu_x" "$buttons_y" click 1
  if ms=$(wait_text "Menu item four" 5); then
    echo "PASS observation: $1: \"Menu item four\", over the Qt area, shows after $ms ms" | tee -a "$checks"
  else
    echo "FAIL observation: $1: \"Menu item four\", over the Qt area, shows" | tee -a "$checks"
  fi
  shot "menu-$1"
  close_menu "$1"
}

close_menu() {
  key Escape
  if ocr_has "Menu item one"; then
    echo "FAIL observation: $1: Escape closes the menu" | tee -a "$checks"
    click "$field_x" "$above_y"
    if ocr_has "Menu item one"; then
      echo "FAIL observation: $1: a click outside closes the menu" | tee -a "$checks"
    fi
  else
    echo "PASS observation: $1: Escape closes the menu" | tee -a "$checks"
  fi
}

stack_alert_over_open_menu() {
  local ms clicked
  timeout 10 xdotool mousemove "$menu_x" "$buttons_y" click 1
  wait_text "Menu item one" 5 > /dev/null || log "the menu did not open"
  clicked=$(now)
  timeout 10 xdotool mousemove "$alert_x" "$buttons_y" click 1 mousemove 5 5
  if ms=$(wait_text "A Compose dialog over the Qt view" 10); then
    echo "PASS observation: $1: one click on the alert button while the menu is open shows the alert after $ms ms" | tee -a "$checks"
    shot "alert-over-open-menu-$1"
    key Return
  else
    echo "FAIL observation: $1: one click on the alert button while the menu is open shows the alert" | tee -a "$checks"
    shot "alert-over-open-menu-$1"
    if ocr_has "Menu item one"; then
      click "$field_x" "$above_y"
    fi
  fi
  log "$1: dialog window focused $(first_after 'awt focusedWindow: javax.swing.JDialog' "$clicked") ms after the click on the alert button"
}

stack_tooltip() {
  local ms
  timeout 10 xdotool mousemove "$((alert_x + 5))" "$buttons_y"
  if ms=$(wait_text "Compose tooltip over the Qt view" 10); then
    echo "PASS observation: $1: the Compose tooltip shows over the Qt area after $ms ms" | tee -a "$checks"
  else
    echo "FAIL observation: $1: the Compose tooltip shows over the Qt area" | tee -a "$checks"
  fi
  shot "tooltip-$1"
  timeout 10 xdotool mousemove 5 5
  sleep 1
}

stacking() {
  stack_alert "$1, alert first"
  stack_menu "$1, menu after the alert"
  stack_menu "$1, menu after a closed menu"
  stack_alert "$1, alert after the menu"
  stack_alert_over_open_menu "$1"
  stack_tooltip "$1"
}

resize_and_move() {
  timeout 20 xdotool windowsize "$win" 1100 700
  sleep 3
  geometry
  calibrate
  shot resized-smaller
  check "the Qt view follows the window's resize to $qt_size" state_shows "geometry=0,0 $qt_size "
  atspi_tree resized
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
  shot restored
}

minimise_restore() {
  timeout 10 xdotool windowminimize "$win"
  sleep 2
  shot minimised
  timeout 10 xdotool windowactivate "$win"
  sleep 3
  geometry
  calibrate
  shot restored-after-minimise
  check "the Qt view shows after the window is minimised and restored" ocr_has "Qt Quick list"
}

reshow() {
  local before after clicked frame
  timeout 10 xdotool mousemove "$field_x" "$(row_y 2)"
  timeout 10 xdotool click --repeat 3 --delay 120 5
  sleep 2
  before=$(state_value contentY)
  click "$toggle_x" "$buttons_y"
  sleep 2
  shot qt-hidden
  memory qt-hidden
  clicked=$(now)
  click "$toggle_x" "$buttons_y"
  sleep 3
  shot qt-shown-again
  after=$(state_value contentY)
  frame=$(first_after 'qt event Ready' "$clicked")
  log "shown again: first frame ${frame:-?} ms after the click; contentY before hiding $before, after showing again $after"
  echo "shown again: first frame ${frame:-?} ms after the click; $(grep -a 'qt first frame' "$probe_log" | tail -n 1)" | tee -a "$UI_OUT/timings.txt"
  check "the Qt view shows again after it was hidden" ocr_has "Qt Quick list"
  check "the Qt list keeps its scroll position ($before) across hide and show" \
    awk -v a="${before:-x}" -v b="${after:-y}" 'BEGIN { exit !(a > 0 && a - b < 1 && b - a < 1) }'
}

block_threads() {
  local report=$UI_OUT/blocking.txt clicked typed wheeled clicked_again crossed
  click "$field_x" "$below_y"
  key ctrl+a BackSpace
  focus_qt_field
  echo "block-qt 2000" >> "$commands"
  sleep 0.3
  clicked=$(now)
  timeout 10 xdotool mousemove "$field_x" "$below_y" click 1
  sleep 0.2
  typed=$(now)
  timeout 10 xdotool type --delay 60 abc
  wheeled=$(now)
  timeout 10 xdotool mousemove "$field_x" "$above_y" click 5
  clicked_again=$(now)
  timeout 10 xdotool click 1
  sleep 3
  {
    echo "Qt thread blocked 2 s with Qt focused; delays in Compose:"
    echo "  click on the Compose field below: $(first_after '^qt-probe [0-9]* awt press on' "$clicked") ms"
    echo "  focus to Compose: $(first_after '^qt-probe [0-9]* awt focusOwner: org.jetbrains' "$clicked") ms"
    echo "  first key: $(first_after '^qt-probe [0-9]* awt key A on' "$typed") ms"
    echo "  wheel: $(first_after '^qt-probe [0-9]* awt wheel on' "$wheeled") ms"
    echo "  second click: $(first_after '^qt-probe [0-9]* awt press on' "$clicked_again") ms"
  } | tee -a "$report"
  check "a click focuses Compose and every key reaches it while the Qt thread is blocked" compose_is "Compose field below" "abc"
  click "$field_x" "$below_y"
  key ctrl+a BackSpace
  echo "block-qt 2000" >> "$commands"
  sleep 0.3
  typed=$(now)
  timeout 10 xdotool type --delay 60 def
  wheeled=$(now)
  timeout 10 xdotool mousemove "$field_x" "$(row_y 2)" mousemove "$field_x" "$below_y" click 5
  sleep 0.2
  crossed=$(now)
  timeout 10 xdotool type --delay 60 ghi
  sleep 3
  {
    echo "Qt thread blocked 2 s with Compose focused; delays in Compose:"
    echo "  first key: $(first_after '^qt-probe [0-9]* awt key D on' "$typed") ms"
    echo "  wheel after the cursor crossed Qt: $(first_after '^qt-probe [0-9]* awt wheel on' "$wheeled") ms"
    echo "  key after the cursor crossed Qt: $(first_after '^qt-probe [0-9]* awt key G on' "$crossed") ms"
  } | tee -a "$report"
  check "every key reaches Compose, focused, while the Qt thread is blocked" compose_is "Compose field below" "defghi"
  focus_qt_field
  echo "block-ui 2000" >> "$commands"
  sleep 0.3
  clicked=$(now)
  timeout 10 xdotool mousemove "$field_x" "$qt_field_y" click 1
  sleep 0.2
  typed=$(now)
  timeout 10 xdotool type --delay 60 xyz
  wheeled=$(now)
  timeout 10 xdotool mousemove "$field_x" "$(row_y 2)" click 5
  sleep 3
  {
    echo "UI thread blocked 2 s with Qt focused; delays in Qt:"
    echo "  click on the Qt field: $(first_after '^sxqt [0-9]* press$' "$clicked") ms"
    echo "  first key: $(first_after '^sxqt [0-9]* key 88$' "$typed") ms"
    echo "  wheel: $(first_after '^sxqt [0-9]* wheel ' "$wheeled") ms"
  } | tee -a "$report"
  check "every key reaches Qt while the UI thread is blocked" state_shows 'field="xyz"'
  timeout 10 xdotool click 4
  grep -aE 'thread (un)?blocked' "$probe_log" | tee -a "$report"
  sleep 1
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
  grep -a "BRAILLE LINE" "$UI_OUT/orca-presented.txt" | grep -oE "[A-Z][a-z]+ [A-Z][a-z]+, [^']*, [0-9A-Za-z:]+ list item" | sort -u > "$UI_OUT/orca-rows.txt"
  check "Orca presents the focused Qt row by its name" [ -s "$UI_OUT/orca-rows.txt" ]
  check "Orca follows the Down key to the next Qt rows" [ "$(wc -l < "$UI_OUT/orca-rows.txt")" -ge 2 ]
  check "Orca follows Tab to the Qt text field" grep -q "BRAILLE LINE.*Qt message" "$UI_OUT/orca-presented.txt"
}

exit_app() {
  local closed status
  timeout 10 xdotool windowactivate "$win"
  closed=$(now)
  key alt+F4
  for _ in $(seq 40); do
    alive "$app_pid" || break
    sleep 0.5
  done
  if alive "$app_pid"; then
    echo "FAIL the app exits within 20 s of closing its window, with the Qt thread running" | tee -a "$checks"
    shot exit-hung
    stop_app
    return
  fi
  wait "$app_pid"
  status=$?
  rm -f "$state/app.pid"
  log "the app exited with status $status, $(($(now) - closed)) ms after alt+F4"
  check "the app exits with status 0 after closing its window, with the Qt thread running" [ "$status" -eq 0 ]
}

record_start() {
  segment=$UI_OUT/$1.mkv
  captions=$UI_OUT/$1.captions
  : > "$captions"
  timeout 10 xdotool mousemove $((X + 200)) $((Y + 300))
  ffmpeg -nostdin -hide_banner -nostats -loglevel warning -f x11grab -framerate 25 -draw_mouse 1 \
    -video_size "$(xdpyinfo | awk '/dimensions:/ { print $2 }')" -i "$DISPLAY+0,0" \
    -c:v libx264 -preset ultrafast -crf 12 -pix_fmt yuv444p -y "$segment" > "$UI_OUT/$1-ffmpeg.log" 2>&1 &
  recorder=$!
  pids+=("$recorder")
  recording_since=$(now)
  log "recording $1"
  sleep 1
}

record_stop() {
  local status
  kill -TERM "$recorder"
  wait "$recorder"
  status=$?
  log "recorded $(basename "$segment"): $(stat -c %s "$segment") bytes, ffmpeg status $status"
}

caption() {
  local at=$(($(now) - recording_since))
  echo "$at $1" >> "$captions"
  log "caption at $at ms: $1"
}

resize_steps() {
  local i
  for i in $(seq 8); do
    timeout 10 xdotool windowsize "$win" $(($1 + ($3 - $1) * i / 8)) $(($2 + ($4 - $2) * i / 8))
    sleep 0.25
  done
}

video_default_layers() {
  local width=$WIDTH height=$HEIGHT
  record_start seg1
  caption "Linux, Xvfb: the SimpleX desktop app (Compose). Right half: a Compose pane with buttons and two Compose fields"
  sleep 3
  caption "Show Qt view: a Qt Quick list appears as a native child window inside the Compose window"
  click "$toggle_x" "$buttons_y"
  sleep 3
  caption "Mouse wheel over the Qt list: Qt scrolls it. Mallory's HTML name shows as plain text; the hostile avatar URLs are refused"
  timeout 10 xdotool mousemove "$field_x" "$(row_y 3)"
  sleep 0.5
  timeout 10 xdotool click --repeat 8 --delay 250 5
  sleep 1.5
  timeout 10 xdotool click --repeat 8 --delay 250 4
  sleep 1.5
  caption "Click on the Compose field above, then typing: the keys go to Compose"
  click "$field_x" "$above_y"
  type_text "typed in Compose"
  caption "Tab: the focus moves from Compose into the Qt list; Down, Down moves the Qt selection"
  key Tab
  key Down Down
  caption "Tab: to the Qt text field; the keys go to Qt"
  key Tab
  type_text "typed in Qt"
  caption "Tab: the focus leaves Qt for the Compose field below"
  key Tab
  type_text "back in Compose"
  caption "Shift+Tab: back into the Qt field"
  key shift+Tab
  caption "Click on a Qt row, then on a Compose field: the focus follows each click"
  click "$field_x" "$(row_y 4)"
  click "$field_x" "$below_y"
  type_text " again"
  caption "Input method in the Qt field: IBus Pinyin, with its preedit and candidate window"
  click "$field_x" "$qt_field_y"
  key ctrl+a BackSpace
  ibus engine libpinyin
  type_text "nihao"
  sleep 1.5
  caption "Space commits the first candidate into the Qt field"
  key space
  sleep 1.5
  ibus engine xkb:us::eng
  caption "Compose menu, default layers: drawn in Compose's own canvas, so the Qt window covers its lower items"
  click "$menu_x" "$buttons_y"
  sleep 3
  key Escape
  caption "Compose alert, default layers: the dialog and its dim layer are under the Qt window"
  timeout 10 xdotool mousemove "$alert_x" "$buttons_y" click 1 mousemove $((X + 200)) $((Y + 300))
  sleep 4
  key Return
  caption "Window resized: the Qt view follows the Compose layout"
  resize_steps "$width" "$height" $((width * 3 / 4)) $((height * 4 / 5))
  sleep 1.5
  resize_steps $((width * 3 / 4)) $((height * 4 / 5)) "$width" "$height"
  sleep 1.5
  caption "App zoom 1.5, the Appearance setting: the Qt rows grow, but Qt's canvas lands at 2/3 of its place and size, and its area turns black"
  echo "zoom 1.5" >> "$commands"
  sleep 4
  caption "App zoom 1.0 again: the canvas returns to its place"
  echo "zoom 1" >> "$commands"
  sleep 2.5
  record_stop
}

video_window_layers() {
  record_start seg2
  caption "App restarted with Compose's WINDOW layers: each popup is a window of its own"
  sleep 3
  caption "Compose menu over the Qt view; on Xvfb, without a compositor, a black frame surrounds it"
  click "$menu_x" "$buttons_y"
  sleep 3
  caption "Escape pressed: the menu stays open"
  key Escape
  sleep 1.5
  caption "Click on Compose content: the menu closes"
  click "$field_x" "$below_y"
  sleep 1
  caption "Compose alert over the Qt view; its dim layer does not cover Qt"
  timeout 10 xdotool mousemove "$alert_x" "$buttons_y" click 1 mousemove $((X + 200)) $((Y + 300))
  sleep 4
  key Return
  caption "Tooltip of the alert button over the Qt view"
  timeout 10 xdotool mousemove $((alert_x + 5)) "$buttons_y"
  sleep 3.5
  timeout 10 xdotool mousemove $((X + 200)) $((Y + 300))
  sleep 1
  record_stop
}

start_display
start_services

case "$mode" in
  xvfb)
    nc -lk 127.0.0.1 8765 > "$UI_OUT/listener.log" 2>&1 &
    pids+=($!)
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
    click_focus
    wheel_keeps_focus
    input_method
    scrolling
    privacy
    clipboard
    block_threads
    stacking "default layers"
    resize_and_move
    minimise_restore
    atspi_tree end
    orca_reads
    reshow
    focus_after_removal
    exit_app
    unfiltered
    ;;
  fcitx)
    start_app shown
    sleep 12
    calibrate
    shot qt-shown
    input_method
    stop_app
    ;;
  layers)
    onboarding || log "onboarding did not reach the chat list"
    start_app shown "-Dcompose.layers.type=WINDOW"
    sleep 10
    calibrate
    shot qt-shown
    stacking "WINDOW layers, Xvfb"
    stop_app
    ;;
  layers-sway)
    cp -r "$STATE_FROM/data" "$STATE_FROM/config" "$state/"
    start_app shown "-Dcompose.layers.type=WINDOW"
    sleep 12
    calibrate
    shot qt-shown
    stacking "WINDOW layers, sway"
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
  zoom)
    mkdir -p "$state/config/simplex"
    printf '%s\n' DensityScale=1.5 FontScale=1.25 > "$state/config/simplex/settings.properties"
    start_app shown
    sleep 12
    shot qt-shown-zoom
    qt_state | tee -a "$UI_OUT/zoom.txt"
    grep -a "sxqt .* zoom " "$probe_log" | tail -n 1 | tee -a "$UI_OUT/zoom.txt"
    check "Qt gets the app's zoom 1.5 and font scale 1.25" grep -aq "sxqt .* zoom 1.5, font scale 1.25" "$probe_log"
    check "Qt rows grow with the app's zoom (row height 96)" state_shows "rowHeight=96"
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
    check "typing reaches the Compose field above under XWayland" compose_is "Compose field above" "above"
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
  video)
    onboarding || log "onboarding did not reach the chat list"
    start_app 1
    "$ui" wait "Show Qt view" 120
    calibrate
    video_default_layers
    stop_app
    start_app shown "-Dcompose.layers.type=WINDOW"
    sleep 12
    calibrate
    video_window_layers
    stop_app
    ;;
esac
