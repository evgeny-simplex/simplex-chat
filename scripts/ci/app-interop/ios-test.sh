#!/bin/bash

set -euo pipefail

out=$1
here=$(cd "$(dirname "$0")" && pwd)
ui=$here/../ios-sim/ui
checks=$out/checks.txt
ocr=$(mktemp -d)/ocr
bundle_id=chat.simplex.app
app_group=group.chat.simplex.app
test_card_x=66
logo_x=200
photo_y=412
picker_add_x=363
picker_add_y=144
link=""
: "${SIM_ALICE:?SIM_ALICE must be the simulator of alice}"
: "${SIM_BOB:?SIM_BOB must be the simulator of bob}"
mkdir -p "$out/alice" "$out/bob"
: > "$checks"

udid() {
  case "$1" in
    alice) echo "$SIM_ALICE" ;;
    bob) echo "$SIM_BOB" ;;
  esac
}

profile() {
  case "$1" in
    alice) echo Alice ;;
    bob) echo Bob ;;
  esac
}

step() {
  echo "$(date -u +%H:%M:%S) $2" >> "$out/$1/steps.log"
}

on() {
  local phone=$1
  shift
  case "$1" in
    tree | find | point) ;;
    *) step "$phone" "$*" ;;
  esac
  SIM_UDID=$(udid "$phone") UI_OUT=$out/$phone "$ui" "$@"
}

finish() {
  local status=$?
  if [ "$status" -ne 0 ]; then
    on alice shot failed || true
    on bob shot failed || true
  fi
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ] && [ -s "$checks" ]; then
    {
      echo "### iOS interop checks"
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

eventually() {
  local deadline=$((SECONDS + $1))
  shift
  until "$@"; do
    [ "$SECONDS" -lt "$deadline" ] || return 1
    sleep 3
  done
}

coords() {
  sed -E 's/.* at (-?[0-9]+),(-?[0-9]+) size ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/'
}

frame() {
  local tree
  tree=$(on "$1" tree)
  grep -E -m 1 -- "$2" <<< "$tree" | coords
}

tap_frame() {
  local x y w h
  read -r x y w h < <(frame "$1" "$2") || return 1
  on "$1" tap-xy $((x + w / 2)) $((y + h / 2))
}

tap_end() {
  local x y w h
  read -r x y w h < <(frame "$1" "$2") || return 1
  on "$1" tap-xy $((x + w - 10)) $((y + h / 2))
}

tap_toolbar_account() {
  local tree x y w h
  tree=$(on "$1" tree)
  read -r x y w h < <(grep -E '^Image "Account" ' <<< "$tree" | coords | sort -n -k 2 | tail -n 1) || return 1
  on "$1" tap-xy $((x + w / 2)) $((y + h / 2))
}

compose_ready() {
  local tree
  tree=$(on "$1" tree)
  grep -qE '^Button "Attachements" .*[0-9]$' <<< "$tree"
}

shows() {
  local file=$out/screen-$1.png text
  xcrun simctl io "$(udid "$1")" screenshot "$file" > /dev/null 2>&1
  text=$("$ocr" "$file")
  grep -qF -- "$2" <<< "$text"
}

container_files() {
  local phone
  phone=$(udid "$1")
  find "$(xcrun simctl get_app_container "$phone" "$bundle_id" "$app_group")" "$(xcrun simctl get_app_container "$phone" "$bundle_id" data)" -name "IMG_*.$2" 2> /dev/null || true
}

received_image() {
  local file size
  file=$(container_files "$1" "$2" | sed -n 1p)
  [ -n "$file" ] || return 1
  size=$(sips -g pixelWidth -g pixelHeight "$file" | awk '/pixelWidth/ {w = $2} /pixelHeight/ {h = $2} END {print w "x" h}')
  echo "$1 has $(basename "$file"), $size"
  [ "$size" = "$3" ]
}

read_link() {
  local tree
  tree=$(on alice tree)
  link=$(grep -oE '"(https|simplex):[^"]+"' <<< "$tree" | sed -n '1s/"//gp')
  [[ "$link" =~ ^(https|simplex):[^[:space:]]+$ ]]
}

app_link() {
  python3 -c '
import sys
import urllib.parse as up

u = up.urlsplit(sys.argv[1])
fragment, _, query = u.fragment.partition("?")
if u.scheme == "simplex" or u.hostname == "simplex.chat":
    print("simplex:" + u.path + "#" + u.fragment)
else:
    params = up.parse_qsl(query, keep_blank_values=True)
    hosts = [u.hostname] + [h for k, v in params if k == "h" for h in v.split(",")]
    rest = [(k, v) for k, v in params if k != "h"]
    print("simplex:" + u.path + "#" + fragment + "?" + up.urlencode([("h", ",".join(hosts))] + rest, safe=","))
' "$1"
}

unencrypted_files() {
  local phone
  phone=$(udid "$1")
  xcrun simctl terminate "$phone" "$bundle_id" 2> /dev/null || true
  xcrun simctl spawn "$phone" defaults write "$(xcrun simctl get_app_container "$phone" "$bundle_id" "$app_group")/Library/Preferences/$app_group" privacyEncryptLocalFiles -bool false
  on "$1" relaunch
}

send_text() {
  local phone=$1 text=$2 x y w h
  check "$(profile "$phone") can send" eventually 120 compose_ready "$phone"
  read -r x y w h < <(frame "$phone" '^Button "Attachements" ')
  on "$phone" tap-xy $((x + w + 140)) $((y + h / 2))
  on "$phone" type "$text"
  check "$(profile "$phone") sends \"$text\"" tap_frame "$phone" '^Button "Arrow Up Circle" '
  on "$phone" shot "sent-${text// /-}"
}

send_image() {
  local phone=$1 ext=$2 photo_x=$3
  check "$(profile "$phone") can send" eventually 120 compose_ready "$phone"
  tap_frame "$phone" '^Button "Attachements" '
  on "$phone" tap "Choose from library"
  sleep 3
  on "$phone" shot "picker-$ext"
  on "$phone" tap-xy "$photo_x" "$photo_y"
  on "$phone" tap-xy "$picker_add_x" "$picker_add_y"
  sleep 3
  on "$phone" shot "preview-$ext"
  check "$(profile "$phone") sends the .$ext image" tap_frame "$phone" '^Button "Arrow Up Circle" '
  on "$phone" shot "sent-$ext"
}

received() {
  check "$(profile "$1") shows \"$2\"" eventually 120 shows "$1" "$2"
  on "$1" shot "received-${2// /-}"
}

received_file() {
  check "$(profile "$1") received the $3 .$2 image" eventually 180 received_image "$1" "$2" "$3"
  on "$1" shot "received-$2"
}

xcrun swiftc -O -o "$ocr" "$here/ocr.swift"
unencrypted_files alice
unencrypted_files bob

on alice tap Compose
on alice tap "Create 1-time link" 30
check "Alice shows a 1-time link" on alice wait "Share this 1-time invite link" 120
on alice shot one-time-link
check "Alice's 1-time link is in the screen's text" eventually 30 read_link
echo "1-time link: $link"
step bob "open the 1-time link of Alice"
xcrun simctl openurl "$SIM_BOB" "$(app_link "$link")"
check "Bob offers to open a new chat with Alice" on bob wait "Open new chat" 120
on bob shot link-opened
on bob tap "Open new chat"
check "Bob shows the chat with Alice's profile" on bob wait '"Connect"' 60
on bob shot prepared-chat
on bob tap Connect
check "Alice shows the chat with Bob" on alice wait '"Bob"' 180
on alice shot chat-with-bob

send_text alice "Hello Bob from Alice"
received bob "Hello Bob from Alice"
send_text bob "Hello Alice from Bob"
received alice "Hello Alice from Bob"

send_image alice jpg "$test_card_x"
received_file bob jpg 1280x720
send_image bob png "$logo_x"
received_file alice png 1630x466

on bob tap Back
check "Bob opens his user picker" tap_toolbar_account bob
sleep 2
on bob shot picker
on bob tap Bob
check "Bob opens his profile" on bob wait "Save (and notify contacts)" 30
check "Bob's profile shows his name" tap_end bob '^TextField .* value="Bob" '
on bob key delete 10
on bob type Robert
check "Bob's name is Robert in the field" on bob wait 'value="Robert"' 10
on bob shot new-name
on bob tap "Save (and notify contacts)"
check "Alice shows Bob's new name Robert" on alice wait Robert 120
on alice shot new-name
on bob shot saved
echo "iOS interop test passed: $(grep -c ' PASS ' "$checks") checks"
