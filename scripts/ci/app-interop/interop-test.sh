#!/bin/bash

# Makes three apps talk to each other through their UIs, driven by the ui helpers of desktop-linux and android: the
# desktop app on a virtual display, and the Android apps for arm64-v8a and armeabi-v7a in the booted emulator
# (emulator.sh). Each app is onboarded with its own profile. The desktop app connects to Arm64 by its own 1-time link
# and to Armv7a by Armv7a's, and each pair exchanges a message each way; then the desktop app creates a group with
# both, where each app sends a message and shows the other two's; there the desktop app sends the test card, which both
# Android apps receive, Arm64 changes its name to Robot, which the desktop app shows, and Arm64 sends the SimpleX logo,
# which the desktop app receives. A link is read from the desktop app's clipboard or
# from the Android accessibility tree, and opened with a paste or a VIEW intent.
# Usage: scripts/ci/app-interop/interop-test.sh <desktop app dir> <arm64 apk> <armv7a apk> <output dir>
# ARM64_PACKAGE and ARMV7A_PACKAGE are the APKs' packages, chat.simplex.app and chat.simplex.app.debug unless set.
# Each app's screenshots, steps.log and app.log are in <output dir>/<app>, and the checks in <output dir>/checks.txt.

set -euo pipefail

out=$4
ci=$(cd "$(dirname "$0")/.." && pwd)
fixtures=$(cd "$ci/../../tests/fixtures" && pwd)
state=${RUNNER_TEMP:-/tmp}/interop-ui
checks=$out/checks.txt
group=Interop
declare -A file=([desktop]=$1 [arm64]=$2 [armv7a]=$3)
declare -A driver=([desktop]=desktop-linux [arm64]=android [armv7a]=android)
declare -A package=([arm64]=${ARM64_PACKAGE:-chat.simplex.app} [armv7a]=${ARMV7A_PACKAGE:-chat.simplex.app.debug})
declare -A profile=([desktop]=Desktop [arm64]=Arm64 [armv7a]=Armv7a)
link=""
mkdir -p "$out"
: > "$checks"

on() {
  local app=$1
  shift
  UI_OUT=$out/$app UI_STATE=$state/$app UI_PACKAGE=${package[$app]:-} "$ci/${driver[$app]}/ui" "$@"
}

onboard() {
  UI_STATE=$state/$1 UI_PACKAGE=${package[$1]:-} PROFILE_NAME=${profile[$1]} \
    "$ci/${driver[$1]}/smoke-test.sh" "${file[$1]}" "$out/$1" onboarding
}

finish() {
  local status=$?
  if [ "$status" -ne 0 ]; then
    on desktop shot failed || true
    on arm64 shot failed || true
  fi
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ] && [ -s "$checks" ]; then
    {
      echo "### Interop checks"
      echo
      sed 's/^/- /' "$checks"
    } >> "$GITHUB_STEP_SUMMARY"
  fi
  exit "$status"
}
trap finish EXIT

check() {
  local what=$1
  shift
  if "$@"; then
    echo "$(date -u +%H:%M:%S) PASS $what" | tee -a "$checks"
  else
    echo "$(date -u +%H:%M:%S) FAIL $what" | tee -a "$checks"
    echo "::error::$what"
    exit 1
  fi
}

position() {
  on "$1" text | awk -v text="$2" -v above="${3:-}" '
    function key(s) { s = tolower(s); gsub(/[^a-z0-9]/, "", s); gsub(/l/, "i", s); return s }
    function is(s) { return k == s || r == s }
    BEGIN { t = key(text); a = key(above); found = a == "" }
    {
      split($1, p, ","); x = p[1] + 0; line = $0; sub(/^[^ ]+ /, "", line); k = key(line)
      while (match(line, /^[^ ]+ /) && length(key(substr(line, 1, RLENGTH))) <= 2) line = substr(line, RLENGTH + 1)
      r = key(line)
    }
    !found && is(a) { found = 1; ax = x; y = p[2] + 0; next }
    found && is(t) && (a == "" || (p[2] + 0 > y && x - ax < 300 && ax - x < 300)) { print p[1], p[2]; printed = 1; exit }
    END { exit !printed }'
}

wait_exact() {
  local deadline=$((SECONDS + $3))
  until position "$1" "$2"; do
    [ "$SECONDS" -lt "$deadline" ] || return 1
    sleep 1
  done
}

click_exact() {
  local x y
  read -r x y < <(wait_exact "$1" "$2" "$3") || return 1
  on "$1" click "$x" "$y"
}

click_until_gone() {
  for _ in 1 2 3; do
    on "$1" click-text "$2" 30 || return 1
    for _ in 1 2 3 4 5; do
      position "$1" "$2" > /dev/null || return 0
      sleep 2
    done
  done
  return 1
}

click_below() {
  local x y
  read -r x y < <(position "$1" "$3" "$2") || return 1
  on "$1" click "$x" "$y"
}

valid_link() {
  [[ "$link" =~ ^(https|simplex):[^[:space:]]+$ ]]
}

open_new_chat() {
  if [ "$1" = desktop ]; then
    on desktop click 363 730
  else
    on "$1" click-text "Start new chat" 10
  fi
}

android_chat_list() {
  for _ in 1 2 3; do
    on "$1" find "Start new chat" > /dev/null 2>&1 && return 0
    on "$1" key BACK
  done
  on "$1" find "Start new chat" > /dev/null
}

create_link() {
  local app=$1 x y _
  open_new_chat "$app"
  on "$app" click-text "Create 1-time link" 10
  on "$app" wait "Share this 1-time invite link" 60
  if [ "$app" = desktop ]; then
    read -r x y _ < <(on desktop find "Share this 1-time invite link")
    on desktop click 150 $((y + 40))
    link=$(on desktop clipboard)
  else
    link=$(on "$app" text | grep -oE '(https|simplex):[^ ]+' | head -n 1 || true)
  fi
  on "$app" shot one-time-link
  check "${profile[$app]} shows its 1-time link" valid_link
  if [ "$app" = desktop ]; then
    on desktop key Escape Escape
  else
    on "$app" relaunch
  fi
}

open_link() {
  local app=$1
  if [ "$app" = desktop ]; then
    on desktop click-text "Search or paste SimpleX link" 10
    on desktop paste "$link"
  else
    on "$app" open "$link"
  fi
  check "${profile[$app]} offers to open a new chat with the link's profile" on "$app" wait "Open new chat" 60
  on "$app" shot link-opened
  on "$app" click-text "Open new chat"
  check "${profile[$app]} requests the connection" click_until_gone "$app" Connect
  on "$app" shot connect
}

send() {
  local app=$1 text=$2 x y
  read -r x y < <(wait_exact "$app" Message 120) || true
  check "${profile[$app]} can send in the chat" [ -n "$y" ]
  if [ "$app" = desktop ]; then
    on desktop click $((x + 100)) "$y"
    on desktop type "$text"
    on desktop key Return
  else
    on "$app" click "$x" "$y"
    on "$app" type "$text"
    on "$app" click-text "Send Message" 10
  fi
  check "${profile[$app]} sent \"$text\"" wait_exact "$app" Message 30
  on "$app" shot "sent-${text// /-}"
}

received() {
  check "${profile[$1]} shows \"$2\"" on "$1" wait "$2" 120
}

join_group() {
  local app=$1 deadline
  on "$app" front
  android_chat_list "$app"
  check "${profile[$app]} is invited to $group" on "$app" wait "$group" 120
  deadline=$((SECONDS + 180))
  until position "$app" Message > /dev/null; do
    [ "$SECONDS" -lt "$deadline" ] || break
    if position "$app" Join > /dev/null; then
      click_exact "$app" Join 1
    elif position "$app" OK > /dev/null; then
      click_exact "$app" OK 1
    elif on "$app" find "Start new chat" > /dev/null 2>&1; then
      on "$app" click-text "$group" 10
    fi
    sleep 3
  done
  on "$app" shot "joined-$group"
  check "${profile[$app]} joined $group" position "$app" Message
}

has_image() {
  local files
  if [ "$1" = desktop ]; then
    files=$(find "$state/desktop/data" -name "IMG_*.$2")
  else
    files=$(adb shell run-as "${package[$1]}" ls files/app_files 2> /dev/null || true)
  fi
  grep -q "IMG_.*\.$2\$" <<< "$files"
}

wait_image() {
  local deadline=$((SECONDS + 120))
  until has_image "$1" "$2"; do
    [ "$SECONDS" -lt "$deadline" ] || return 1
    sleep 3
  done
}

received_image() {
  check "${profile[$1]} received the .$2 image" wait_image "$1" "$2"
  on "$1" shot "received-$2"
}

send_desktop_image() {
  local x y _
  read -r x y < <(wait_exact desktop Message 60) || true
  check "Desktop can attach in the chat" [ -n "$y" ]
  on desktop click 415 "$y"
  on desktop click-text Image 10
  check "Desktop shows the file dialog" on desktop wait "File Name" 20
  read -r x y _ < <(on desktop find "File Name")
  on desktop click $((x + 250)) "$y"
  on desktop type "$fixtures/$1"
  on desktop key Return
  sleep 3
  on desktop shot "preview-$2"
  read -r x y < <(wait_exact desktop Message 30)
  on desktop click $((x + 100)) "$y"
  on desktop key Return
  check "Desktop sent $1 as a .$2 image" wait_image desktop "$2"
  on desktop shot "sent-$2"
}

send_android_image() {
  local app=$1 name=$2 ext=$3
  on "$app" click-text Attach 10
  on "$app" click-text Image 10
  sleep 3
  on "$app" shot "picker-$ext"
  on "$app" click-text "$name" 10 || true
  sleep 2
  on "$app" click-text Photo 20 || true
  if ! on "$app" wait "Cancel image preview" 10; then
    on "$app" shot "picker-selected-$ext"
    on "$app" click-text Done 5 || on "$app" click-text Add 5 || true
  fi
  check "${profile[$app]} shows the picked image" on "$app" wait "Cancel image preview" 30
  on "$app" shot "preview-$ext"
  on "$app" click-text "Send Message" 10
  check "${profile[$app]} sent $name as a .$ext image" wait_image "$app" "$ext"
  on "$app" shot "sent-$ext"
}

change_name() {
  local app=$1 name=$2 _ y
  android_chat_list "$app"
  read -r _ y _ < <(on "$app" find "Start new chat")
  on "$app" click 68 "$y"
  on "$app" click-text "${profile[$app]}" 10
  check "${profile[$app]} opens its profile" on "$app" wait "Save and notify contacts" 30
  on "$app" click-text "${profile[$app]}" 10
  on "$app" key MOVE_END DEL DEL DEL DEL DEL DEL DEL DEL
  on "$app" type "$name"
  on "$app" shot "new-name"
  on "$app" click-text "Save and notify contacts" 10
  check "Desktop shows ${profile[$app]}'s new name $name" on desktop wait "$name" 120
  on desktop shot "new-name"
}

adb shell settings put global heads_up_notifications_enabled 0
for app in desktop arm64 armv7a; do
  onboard "$app"
done

create_link desktop
open_link arm64
check "Desktop connects to Arm64" on desktop wait Arm64 120
on desktop click-text Arm64
send desktop "hi Arm64 from Desktop"
received arm64 "hi Arm64 from Desktop"
send arm64 "hi Desktop from Arm64"
received desktop "hi Desktop from Arm64"

on armv7a front
create_link armv7a
open_link desktop
send desktop "hi Armv7a from Desktop"
on armv7a front
check "Armv7a connects to Desktop" on armv7a wait Desktop 120
on armv7a click-text Desktop
received armv7a "hi Armv7a from Desktop"
send armv7a "hi Desktop from Armv7a"
received desktop "hi Desktop from Armv7a"

open_new_chat desktop
on desktop click-text "Create group" 10
on desktop wait "Enter group name" 10
read -r _ y _ < <(on desktop find "Enter group name")
on desktop click 195 $((y + 40))
on desktop type "$group"
on desktop click-text "Create group" 10
check "Desktop offers its contacts for $group" on desktop wait "Select contacts" 30
read -r x y _ < <(on desktop find "Select contacts")
on desktop scroll "$x" "$y" down 10
check "Desktop selects Arm64" click_below desktop "Select contacts" Arm64
check "Desktop selects Armv7a" click_below desktop "Select contacts" Armv7a
on desktop shot members
on desktop click-text "Invite to group" 10
join_group arm64
join_group armv7a

send desktop "group hi from Desktop"
on arm64 front
received arm64 "group hi from Desktop"
send arm64 "group hi from Arm64"
on armv7a front
received armv7a "group hi from Desktop"
received armv7a "group hi from Arm64"
send armv7a "group hi from Armv7a"
received desktop "group hi from Arm64"
received desktop "group hi from Armv7a"
on arm64 front
received arm64 "group hi from Armv7a"
on desktop shot group
on arm64 shot group

adb push "$fixtures/logo-large-rgba.png" /sdcard/Pictures/simplex-logo/simplex-logo.png
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///sdcard/Pictures/simplex-logo/simplex-logo.png" > /dev/null
adb shell content call --uri content://media --method scan_volume --arg external_primary || true
send_desktop_image test.jpg jpg
received_image arm64 jpg
on armv7a front
received_image armv7a jpg
on arm64 front
change_name arm64 Robot
android_chat_list arm64
on arm64 click-text "$group" 10
send_android_image arm64 simplex-logo png
received_image desktop png
echo "interop test passed: $(grep -c ' PASS ' "$checks") checks"
