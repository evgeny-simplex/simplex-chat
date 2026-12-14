#!/bin/bash

set -euo pipefail

: "${SIM_UDID:?}" "${UI_OUT:?}"
ui=$(dirname "$0")/ui
bundle_id=chat.simplex.app
passcode=(1 2 3 4)
send_button='^Button "[^"]*arrow[^"]*"'

fail() {
  echo "error: $*"
  "$ui" shot failed || true
  exit 1
}

frame_of() {
  sed -E 's/.* at (-?[0-9]+),(-?[0-9]+) size ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/' <<< "$1"
}

frame() {
  local line
  line=$("$ui" tree | grep -iE -- "$1" | head -n 1)
  [ -n "$line" ] || return 1
  frame_of "$line"
}

tap_centre() {
  local f x y w h
  f=$(frame "$1") || fail "no element matches $1"
  read -r x y w h <<< "$f"
  "$ui" tap-xy $((x + w / 2)) $((y + h / 2))
}

turned_on() {
  local t
  sleep 2
  t=$("$ui" tree)
  grep -qE "^CheckBox \"$1\" value=\"1\"" <<< "$t" || grep -qF "New Passcode" <<< "$t"
}

turn_on() {
  local f x y w h cx cy
  f=$(frame '^CheckBox null ') || f=$(frame "^CheckBox \"$1\"") || fail "no switch $1"
  read -r x y w h <<< "$f"
  cx=$((x + w / 2))
  cy=$((y + h / 2))
  "$ui" tap-xy "$cx" "$cy"
  turned_on "$1" && return
  echo "the tap did not turn on $1, pressing it"
  "$ui" long-press "$cx" "$cy"
  turned_on "$1" && return
  echo "the press did not turn on $1, dragging across it"
  "$ui" swipe $((x + 6)) "$cy" $((x + w - 6)) "$cy"
  turned_on "$1" || fail "the switch $1 did not turn on"
}

enter_passcode() {
  local d
  for d in "${passcode[@]}"; do
    "$ui" tap "$d" 10 || tap_centre "^Button \"$d\""
  done
  "$ui" tap "$1" 10 || tap_centre "^Button \"[^\"]*$1[^\"]*\""
}

go_back() {
  local line l x y w h
  line=""
  while read -r l; do
    read -r x y w h <<< "$(frame_of "$l")"
    if [ "$y" -ge 40 ] && [ "$y" -lt 130 ] && [ "$x" -lt 120 ] && [ "$w" -lt 200 ]; then
      line="$x $y $w $h"
      break
    fi
  done < <("$ui" tree | grep -E '^Button ')
  if [ -n "$line" ]; then
    read -r x y w h <<< "$line"
    "$ui" tap-xy $((x + w / 2)) $((y + h / 2))
  else
    "$ui" swipe 2 450 320 450
  fi
  sleep 1
}

app_running() {
  xcrun simctl spawn "$SIM_UDID" launchctl list | grep -q "UIKitApplication:$bundle_id"
}

report_stop() {
  echo "RESULT $1: the app stopped"
  echo "::group::app stderr"
  cat "$UI_OUT/sql-app-stderr.log" || true
  echo "::endgroup::"
  find ~/Library/Logs/DiagnosticReports -name 'SimpleX*' -newer "$UI_OUT/sql-start" 2> /dev/null | while read -r report; do
    cp "$report" "$UI_OUT/"
    echo "::group::crash report $report"
    grep -E -i 'assert|abort|trampoline|ffi_|createAdjustor|exception|termination' "$report" | head -n 40 || true
    echo "::endgroup::"
  done
}

response_row() {
  "$ui" tree | grep -E '^Button "' | grep -A 1 -F -- ", > ${1:0:20}" | tail -n 1 | grep -F ', < '
}

send_command() {
  local cmd=$1 f x y w h deadline row
  "$ui" clipboard "$cmd"
  f=$(frame "$send_button") || fail "no send button in the console"
  read -r x y w h <<< "$f"
  "$ui" tap-xy $((x - 120)) $((y + h / 2))
  f=$(frame "$send_button") || fail "no send button in the console"
  read -r x y w h <<< "$f"
  "$ui" long-press $((x - 120)) $((y + h / 2))
  "$ui" shot "console-menu"
  tap_centre '^(GenericElement|Button|MenuItem) "Paste"'
  "$ui" find "${cmd:0:12}" || fail "the console field does not show the command"
  "$ui" shot "console-typed"
  f=$(frame "$send_button") || fail "no send button in the console"
  read -r x y w h <<< "$f"
  "$ui" tap-xy $((x + w / 2)) $((y + h / 2))
  deadline=$((SECONDS + 90))
  until row=$(response_row "$cmd"); do
    if ! app_running; then
      report_stop "$cmd"
      exit 1
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
      "$ui" shot "console-no-result"
      fail "$cmd: no response in the console, the app is running"
    fi
    "$ui" swipe 200 600 200 250
  done
  "$ui" shot "console-result"
  grep -qiF sqlResult <<< "$row" || fail "$cmd: the console shows ${row%% value=*}"
  echo "RESULT $cmd: ${row%% value=*}"
  read -r x y w h <<< "$(frame_of "$row")"
  "$ui" tap-xy $((x + w / 2)) $((y + h / 2))
  "$ui" shot "console-result-details"
  "$ui" find rows || fail "$cmd: the result details show no rows"
  go_back
}

data=$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" data)
prefs=$data/Library/Preferences/$bundle_id
xcrun simctl terminate "$SIM_UDID" "$bundle_id" 2> /dev/null || true
xcrun simctl spawn "$SIM_UDID" defaults write "$prefs" localAuthenticationMode -string passcode
xcrun simctl spawn "$SIM_UDID" defaults write "$prefs" developerTools -bool true
touch "$UI_OUT/sql-start"
xcrun simctl launch --stdout="$UI_OUT/sql-app-stdout.log" --stderr="$UI_OUT/sql-app-stderr.log" "$SIM_UDID" "$bundle_id"
"$ui" wait Compose 90
"$ui" shot sql-app-started

tap_centre '^Image "Account" .* size 32x32'
sleep 2
"$ui" shot picker
tap_centre '^StaticText "Settings"'
"$ui" wait "Help & support" 15 || fail "Settings did not open"
"$ui" shot settings
tap_centre '^Button "[^"]*Your privacy[^"]*"'
"$ui" wait "SimpleX Lock" 15 || fail "Your privacy did not open"
"$ui" shot privacy
tap_centre '^Button "[^"]*SimpleX Lock[^"]*"'
"$ui" wait "Enable lock" 15 || fail "SimpleX Lock did not open"
"$ui" shot simplex-lock
turn_on "Enable lock"
"$ui" wait "New Passcode" 15 || fail "no passcode sheet after the switch"
"$ui" shot new-passcode
enter_passcode Save
"$ui" wait "Confirm Passcode" 15
enter_passcode Confirm
"$ui" tap OK 15 || true
"$ui" shot lock-on
go_back
"$ui" shot privacy-again
go_back
"$ui" wait "Help & support" 15 || fail "not back in Settings"
"$ui" shot settings-again
"$ui" swipe 200 650 200 150
"$ui" swipe 200 650 200 150
"$ui" shot settings-scrolled
tap_centre '^Button "v[0-9]+\.[0-9]'
"$ui" wait Developer 15 || fail "the version view did not open"
"$ui" tap Developer 10
"$ui" wait "Chat console" 15 || fail "the developer view did not open"
"$ui" shot developer
tap_centre '^Button "[^"]*Chat console[^"]*"'
"$ui" wait "Enter Passcode" 20 || fail "the console asked for no passcode"
enter_passcode Submit
sleep 2
"$ui" shot console
frame "$send_button" > /dev/null || fail "the console did not open"

for cmd in "$@"; do
  send_command "$cmd"
done
echo "sql console passed: $*"
