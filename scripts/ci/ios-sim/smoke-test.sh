#!/bin/bash

# Installs the app in a new iPhone simulator and runs the scripted UI cases with the ui helper: onboarding to the
# chat list with the one-hand UI (the default), then the chat list again with the top bar. It leaves the app in the one-hand UI.
# For an app in the derived data of a build, it then renders the previews of the SimpleX Snapshots tests to the snapshots
# folder of the output dir (snapshots.sh).
# With "images" it then turns off the encryption of local files, creates a group and sends tests/fixtures/test.jpg and
# logo-large-rgba.png picked in the photo library, and checks the pixel sizes of the sent files.
# Usage: scripts/ci/ios-sim/smoke-test.sh <path to SimpleX.app> <output dir> [images]
# Each step saves a screenshot and an accessibility tree to the output dir and prints the tree to the log.
# Later steps of the job get SIM_UDID and UI_OUT, with the simulator still running.

set -euo pipefail

app=$1
export UI_OUT=$2
cases=${3:-}
bundle_id=chat.simplex.app
ui=$(dirname "$0")/ui
fixtures=$(cd "$(dirname "$0")/../../../tests/fixtures" && pwd)
test_card_x=66
logo_x=200
photo_y=412
picker_done_x=363
picker_done_y=144
mkdir -p "$UI_OUT"

axe --version
runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
SIM_UDID=$(xcrun simctl create ci-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
export SIM_UDID
echo "simulator $SIM_UDID, runtime $runtime"
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "SIM_UDID=$SIM_UDID" >> "$GITHUB_ENV"
  echo "UI_OUT=$UI_OUT" >> "$GITHUB_ENV"
fi
xcrun simctl boot "$SIM_UDID"
xcrun simctl bootstatus "$SIM_UDID" -b
open -a Simulator --args -CurrentDeviceUDID "$SIM_UDID"

xcrun simctl spawn "$SIM_UDID" log stream --level debug --style compact --predicate 'process == "SimpleX"' > "$UI_OUT/app.log" 2>&1 &
log_pid=$!

finish() {
  local status=$?
  "$ui" shot final || true
  kill "$log_pid" || true
  echo "::group::core start in the app log"
  grep -E 'chatMigrateInit|startChat' "$UI_OUT/app.log" || true
  echo "::endgroup::"
  echo "::group::app log, last 300 lines"
  tail -n 300 "$UI_OUT/app.log"
  echo "::endgroup::"
  find ~/Library/Logs/DiagnosticReports -name 'SimpleX*' -newer "$app" 2>/dev/null | while read -r report; do
    echo "::group::crash report $report"
    head -n 200 "$report"
    echo "::endgroup::"
  done || true
  exit "$status"
}
trap finish EXIT

expect_in_tree() {
  local tree
  tree=$("$ui" tree)
  if ! grep -q "$@" <<< "$tree"; then
    echo "error: ${*: -1} is not in the accessibility tree"
    exit 1
  fi
}

# iOS asks once whether the app may send notifications. The tree sometimes shows the app under this alert rather than
# the alert (run 38895987656), so its Allow button is also looked for at its place.
allow_notifications() {
  local deadline=$((SECONDS + 30)) element
  while [ "$SECONDS" -lt "$deadline" ]; do
    if "$ui" tap Allow 1; then
      return
    fi
    element=$("$ui" point 275 518 || true)
    if grep -qF '"Allow"' <<< "$element"; then
      "$ui" tap-xy 275 518
      return
    fi
    sleep 2
  done
  echo "no notifications alert to allow"
}

# a profile without conversations sees the onboarding pages in place of the list
expect_chat_list() {
  expect_in_tree -F '"Talk to someone"'
  expect_in_tree -F 'Button "Let someone connect to you"'
  expect_in_tree -F 'Button "Connect via link or QR code"'
  expect_in_tree -F 'Button "Compose"'
  echo "in the $1 layout the chat list shows the onboarding pages and the toolbar"
}

tap_element() {
  local line x y w h
  line=$("$ui" tree | grep -iE "^$1 \"$2\"" | tail -n 1)
  [ -n "$line" ] || return 1
  read -r x y w h < <(sed -E 's/.* at (-?[0-9]+),(-?[0-9]+) size ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/' <<< "$line")
  "$ui" tap-xy $((x + w / 2)) $((y + h / 2))
}

sent_files() {
  find "$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" group.chat.simplex.app)" "$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" data)" -name "IMG_*.$1" 2> /dev/null | wc -l
}

sent_file() {
  local deadline=$((SECONDS + 30))
  until [ "$(sent_files "$1")" -gt "$2" ]; do
    [ "$SECONDS" -lt "$deadline" ] || return 1
    sleep 2
  done
}

sent_size() {
  local file
  file=$(find "$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" group.chat.simplex.app)" "$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" data)" -name "IMG_*.$1" -exec ls -t {} + 2> /dev/null | sed -n 1p)
  sips -g pixelWidth -g pixelHeight "$file" | awk '/pixelWidth/ {w = $2} /pixelHeight/ {h = $2} END {print w "x" h}'
}

disable_file_encryption() {
  xcrun simctl terminate "$SIM_UDID" "$bundle_id" 2> /dev/null || true
  xcrun simctl spawn "$SIM_UDID" defaults write "$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" group.chat.simplex.app)/Library/Preferences/group.chat.simplex.app" privacyEncryptLocalFiles -bool false
  "$ui" relaunch
}

fail() {
  echo "error: $*"
  exit 1
}

create_group() {
  "$ui" tap Compose
  "$ui" tap "Create group" 30
  "$ui" tap-value "Enter group name…" 30
  "$ui" type "image notes"
  "$ui" shot new-group
  tap_element Button "Create group" || fail "no \"Create group\" button"
  "$ui" tap Skip 10 || true
  "$ui" shot group-created
}

app_resized_images() {
  grep -cE "resizeImageTo(Str|Data)Size final" "$UI_OUT/app.log" || true
}

send_image() {
  local ext=$1 photo_x=$2 size=$3 sent resized
  sent=$(sent_files "$ext")
  resized=$(app_resized_images)
  tap_element Button "Attachements" || fail "no attachment button"
  "$ui" tap "Choose from library"
  sleep 3
  "$ui" shot "picker-$ext"
  "$ui" tap-xy "$photo_x" "$photo_y"
  "$ui" shot "picker-selected-$ext"
  "$ui" tap-xy "$picker_done_x" "$picker_done_y"
  sleep 3
  "$ui" shot "preview-$ext"
  "$ui" find multiply || fail "$ext: no image preview in the compose area"
  tap_element Button "[^\"]*arrow[^\"]*" || fail "no send button"
  sent_file "$ext" "$sent" || fail "$ext: no .$ext file sent"
  "$ui" shot "sent-$ext"
  [ "$(sent_size "$ext")" = "$size" ] || fail "$ext: the sent image is $(sent_size "$ext"), not $size"
  [ "$(app_resized_images)" -eq "$resized" ] || fail "$ext: the app resized the image in place of the core"
  echo "$ext: the picked image was previewed and sent as a $size .$ext file"
}

element_line() {
  local order=-n
  [ "${2:-lowest}" = lowest ] || order=-rn
  "$ui" tree | grep -E "$1" | sed -E 's/^(.* at -?[0-9]+,(-?[0-9]+) size .*)$/\2 \1/' | sort -s $order -k1,1 | tail -n 1 | cut -d' ' -f2- || true
}

element_frame() {
  sed -E 's/.* at (-?[0-9]+),(-?[0-9]+) size ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/' <<< "$1"
}

tap_center() {
  local line x y w h
  line=$(element_line "$1" "${2:-lowest}")
  [ -n "$line" ] || return 1
  read -r x y w h < <(element_frame "$line")
  "$ui" tap-xy $((x + w / 2)) $((y + h / 2))
}

# chat items have empty labels (ChatView), so their elements are found by image name or value
play_icon='(.AXUniqueId // "") | startswith("play")'
pause_icon='(.AXUniqueId // "") | startswith("pause")'
speed_element='((.AXValue // "") | test("×$")) or .AXLabel == "Playback speed"'

voice_element() {
  axe describe-ui --udid "$SIM_UDID" 2> /dev/null | jq -r --arg pick "${2:-lowest}" "
    [.. | objects | select(.frame? != null and ($1))] | sort_by(.frame.y)
    | (if \$pick == \"lowest\" then last else first end) // empty
    | \"\(.frame.x | round) \(.frame.y | round) \(.frame.width | round) \(.frame.height | round) \(.type) \(.AXValue // \"-\")\"" || true
}

tap_voice() {
  local line x y w h
  line=$(voice_element "$1" "${2:-lowest}")
  [ -n "$line" ] || return 1
  read -r x y w h _ <<< "$line"
  "$ui" tap-xy $((x + w / 2)) $((y + h / 2))
}

speed_value() {
  voice_element "$speed_element" | cut -d' ' -f6-
}

speed_tap() {
  local name=$1 dx=$2 dy=$3 line x y w h before after
  line=$(voice_element "$speed_element")
  [ -n "$line" ] || { echo "VOICE-SPEED $name: no speed element"; return 0; }
  read -r x y w h _ <<< "$line"
  before=$(speed_value)
  "$ui" tap-xy $((x + w / 2 + dx)) $((y + h / 2 + dy))
  after=$(speed_value)
  echo "VOICE-SPEED $name: frame $x,$y ${w}x$h, tap at offset $dx,$dy from its centre: $before -> $after"
  "$ui" shot "speed-$name"
}

speed_tap_edge() {
  local name=$1 side=$2 line x y w h tx before after
  line=$(voice_element "$speed_element")
  [ -n "$line" ] || { echo "VOICE-SPEED $name: no speed element"; return 0; }
  read -r x y w h _ <<< "$line"
  if [ "$side" = left ]; then tx=$((x + 3)); else tx=$((x + w - 3)); fi
  before=$(speed_value)
  "$ui" tap-xy "$tx" $((y + h / 2))
  after=$(speed_value)
  echo "VOICE-SPEED $name: frame $x,$y ${w}x$h, tap at x $tx inside the $side edge: $before -> $after"
  "$ui" shot "speed-$name"
}

menus_shown() {
  echo "speed menu $(if "$ui" tree | grep -qF '"More…"'; then echo shown; else echo absent; fi), message menu $(if "$ui" tree | grep -qE '"(Reply|Forward)"'; then echo shown; else echo absent; fi)"
}

voice_speed_pass() {
  local layout=$1 pick=${2:-lowest} line x y w h
  "$ui" shot "voice-$layout"
  line=$(voice_element "$play_icon" "$pick")
  [ -n "$line" ] || { echo "VOICE-SPEED $layout: no play button"; return 0; }
  read -r x y w h _ <<< "$line"
  axe tap -x $((x + w / 2)) -y $((y + h / 2)) --udid "$SIM_UDID"
  sleep 1
  axe tap -x $((x + w / 2)) -y $((y + h / 2)) --udid "$SIM_UDID"
  echo "VOICE-SPEED $layout: play and pause tapped 1 s apart at $((x + w / 2)),$((y + h / 2)); pause icon now: $(voice_element "$pause_icon"), play icon now: $(voice_element "$play_icon" "$pick")"
  "$ui" shot "voice-paused-$layout"
  echo "VOICE-SPEED $layout speed element: $(voice_element "$speed_element")"
  speed_tap "$layout-text" 0 0
  speed_tap_edge "$layout-left-inside" left
  speed_tap_edge "$layout-right-inside" right
  speed_tap "$layout-below-6" 0 6
  speed_tap "$layout-above-6" 0 -6
  speed_tap "$layout-below-20" 0 20
  line=$(voice_element "$speed_element")
  if [ -n "$line" ]; then
    read -r x y w h _ <<< "$line"
    "$ui" long-press $((x + w / 2)) $((y + h / 2))
    "$ui" shot "speed-long-press-$layout"
    echo "VOICE-SPEED $layout long press on the speed: $(menus_shown)"
    "$ui" tap-xy 200 120
    "$ui" shot "speed-menu-closed-$layout"
  fi
}

record_voice() {
  local line x y w h
  line=$(element_line '"(Microphone|mic[^"]*)"')
  [ -n "$line" ] || { echo "VOICE-SPEED: no microphone button"; return 1; }
  read -r x y w h < <(element_frame "$line")
  axe touch -x $((x + w / 2)) -y $((y + h / 2)) --down --up --delay 20 --udid "$SIM_UDID"
  sleep 2
  "$ui" shot "voice-recorded-$1"
  tap_element Button "[^\"]*arrow[^\"]*" || echo "VOICE-SPEED $1: no send button"
  sleep 3
}

reply_with_voice() {
  local line x y w h
  line=$(voice_element "$play_icon")
  [ -n "$line" ] || { echo "VOICE-SPEED reply: no voice message"; return 1; }
  read -r x y w h _ <<< "$line"
  "$ui" long-press $((x + w / 2)) $((y + h / 2))
  "$ui" shot voice-message-menu
  echo "VOICE-SPEED long press on the voice message: $(menus_shown)"
  "$ui" tap Reply 10 || { echo "VOICE-SPEED reply: no Reply item"; return 1; }
  "$ui" shot voice-reply-context
  record_voice reply
}

voice_speed_checks() {
  xcrun simctl privacy "$SIM_UDID" grant microphone "$bundle_id" || true
  "$ui" relaunch
  "$ui" shot voice-relaunched
  create_group
  "$ui" shot voice-before-recording
  record_voice first || return 0
  voice_speed_pass bubbles
  reply_with_voice && voice_speed_pass framed lowest
  xcrun simctl terminate "$SIM_UDID" "$bundle_id" 2> /dev/null || true
  xcrun simctl spawn "$SIM_UDID" defaults write "$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" data)/Library/Preferences/$bundle_id" chatLayout -string terminal
  "$ui" relaunch
  tap_center '"[Ii]mage notes[^"]*"' || echo "VOICE-SPEED: no group row"
  sleep 3
  voice_speed_pass flat highest
  xcrun simctl terminate "$SIM_UDID" "$bundle_id" 2> /dev/null || true
  xcrun simctl launch "$SIM_UDID" "$bundle_id" -AppleLocale es_ES > /dev/null
  "$ui" wait Compose 90
  tap_center '"[Ii]mage notes[^"]*"' || echo "VOICE-SPEED: no group row"
  sleep 3
  voice_speed_pass flat-es highest
  local line x y w h before
  line=$(voice_element "$speed_element")
  if [ -n "$line" ]; then
    read -r x y w h _ <<< "$line"
    "$ui" long-press $((x + w / 2)) $((y + h / 2))
    "$ui" tap "More…" || echo "VOICE-SPEED flat-es: no More item"
    "$ui" tap "0,85×" || echo "VOICE-SPEED flat-es: no 0,85× item"
    "$ui" shot speed-flat-es-085
    line=$(voice_element "$speed_element")
    [ -n "$line" ] || { echo "VOICE-SPEED flat-es: no speed element after 0,85×"; return 0; }
    read -r x y w h _ <<< "$line"
    before=$(speed_value)
    "$ui" tap-xy $((x + w + 3)) $((y + h / 2))
    echo "VOICE-SPEED flat-es: frame $x,$y ${w}x$h, tap 3 pt right of the frame: $before -> $(speed_value)"
    "$ui" shot speed-flat-es-right-outside
  fi
  xcrun simctl terminate "$SIM_UDID" "$bundle_id" 2> /dev/null || true
  xcrun simctl spawn "$SIM_UDID" defaults delete "$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" data)/Library/Preferences/$bundle_id" chatLayout || true
  "$ui" relaunch
}

xcrun simctl install "$SIM_UDID" "$app"
# private routing to unknown servers only: the preset servers that would proxy name lookups can't reach the test SMP
# server on localhost
prefs=$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" group.chat.simplex.app)/Library/Preferences/group.chat.simplex.app
xcrun simctl spawn "$SIM_UDID" defaults write "$prefs" networkSMPProxyMode -string unknown
xcrun simctl launch "$SIM_UDID" "$bundle_id"

# onboarding to the chat list
"$ui" wait "Get started" 180
"$ui" shot first-screen
"$ui" tap "Get started"

"$ui" wait "Create profile" 120
"$ui" tap-value "Enter profile name..."
"$ui" type citester
"$ui" shot profile-name
"$ui" tap "Create profile"

"$ui" wait "Continue" 60
"$ui" shot your-network
"$ui" tap "Continue"

"$ui" wait "Accept" 30
"$ui" shot network-commitments
"$ui" tap "Accept"

sleep 5
"$ui" shot after-onboarding
allow_notifications
"$ui" shot notifications-allowed

"$ui" wait "Talk to someone" 60
"$ui" shot chat-list
expect_chat_list reachable

# ui layout checks that the toolbar moved
"$ui" layout top
"$ui" shot chat-list-top
expect_chat_list top
"$ui" layout reachable
echo "smoke test passed: onboarding reaches the chat list, which shows its onboarding pages and toolbar with the one-hand UI and with the top bar"
voice_speed_checks

products=$(dirname "$app")
if [[ "$products" == */Build/Products/Debug-iphonesimulator ]]; then
  # the previews read the app's settings, and their references have the default private routing
  xcrun simctl spawn "$SIM_UDID" defaults delete "$prefs" networkSMPProxyMode
  "$(dirname "$0")/snapshots.sh" "${products%/Build/Products/Debug-iphonesimulator}" "$UI_OUT/snapshots"
  xcrun simctl spawn "$SIM_UDID" defaults write "$prefs" networkSMPProxyMode -string unknown
fi

if [ "$cases" = images ]; then
  "$ui" tap "Don’t Allow" 10 || true
  disable_file_encryption
  xcrun simctl addmedia "$SIM_UDID" "$fixtures/test.jpg" "$fixtures/logo-large-rgba.png"
  create_group
  send_image jpg "$test_card_x" 1280x720
  send_image png "$logo_x" 1630x466
  echo "smoke test passed: images"
fi
