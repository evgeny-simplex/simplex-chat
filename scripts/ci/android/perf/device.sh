#!/bin/bash

# The app's data on the emulator, which runs adbd as root (emulator.sh):
#   device.sh onboard <apk> <out dir>      installs and starts the app with its default settings and goes through onboarding
#   device.sh swap <phone dir>             replaces the app's databases and files with the seeded ones (seed.sh); the
#                                          seeded databases are not encrypted, so the stored passphrase is removed
#   device.sh prep <out dir> <chat name>   starts the app, answers what it asks until the chat list shows the chat
#                                          (or until logcat shows the marker of "logcat:<marker>"), lets it receive
#                                          for 20 s, stops it
#   device.sh snapshot | restore           saves or restores the app's data directory, without its caches
#   device.sh install <apk>                installs the APK over the installed app, keeping its data
# Usage: scripts/ci/android/perf/device.sh <command> [args]

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
package=chat.simplex.app
data=/data/data/$package
prefs=$data/shared_prefs/$package.SIMPLEX_APP_PREFS.xml
snapshot=/data/local/tmp/app-data.tar

owner() {
  local uid
  uid=$(adb shell stat -c %u "$data" | tr -d '\r')
  adb shell "chown -R $uid:$uid $data && restorecon -RF $data"
}

# "x y" of the element whose whole text is the given one: a button, not a longer text that contains the word
exact() {
  local pos
  pos=$("$here/../ui" text 2> /dev/null | awk -v t="$1" '{ s = substr($0, index($0, " ") + 1); if (s == t) { split($1, p, ","); print p[1], p[2]; exit } }')
  [ -n "$pos" ] || return 1
  echo "$pos"
}

# The text on screen, or with the prefix "logcat:" the text of a startmeasure line in logcat
shows() {
  case "$1" in
    logcat:*) adb logcat -d -s startmeasure:W | grep -F "${1#logcat:}" > /dev/null ;;
    *) "$here/../ui" find "$1" > /dev/null 2>&1 ;;
  esac
}

# Answers what the app or Android asks, a button at a time, until the text shows; fails after the seconds.
# Further answers, such as Back for a sheet, follow the seconds.
answer_until() {
  local text=$1 secs=$2 deadline answer pos answered=""
  shift 2
  deadline=$((SECONDS + secs))
  until shows "$text"; do
    for answer in "Allow" "Accept" "OK" "Not now" "Later" "Close" "Cancel" "$@"; do
      if pos=$(exact "$answer"); then
        "$here/../ui" shot "answer-$(tr -cd 'A-Za-z' <<< "$answer")" > /dev/null
        read -r x y <<< "$pos"
        "$here/../ui" click "$x" "$y"
        answered+=" $answer"
        break
      fi
    done
    if [ "$SECONDS" -ge "$deadline" ]; then
      "$here/../ui" shot "no-$(tr -cd 'A-Za-z' <<< "$text")"
      echo "error: no \"$text\" after $secs s; answered:${answered:- nothing}"
      return 1
    fi
    sleep 2
  done
  echo "\"$text\" shows; answered:${answered:- nothing}"
}

# the app started with its default settings, as installed, then onboarding with the alerts of this Android version,
# which differ from API 34's
onboard() {
  local ui=$here/../ui
  export UI_OUT=$2
  "$ui" start "$1"
  answer_until "Get started" $((180 * ${WAIT_SCALE:-1}))
  "$ui" click-text "Get started"
  "$ui" click-text "Enter profile name" 30
  "$ui" type citester
  "$ui" wait citester 10
  "$ui" click-text "Create profile"
  "$ui" wait "Continue" 60
  "$ui" click-text "Continue"
  answer_until "Talk to someone" $((180 * ${WAIT_SCALE:-1}))
  "$ui" shot onboarded > /dev/null
  "$ui" stop
}

swap() {
  local phone=$1 tmp
  adb shell am force-stop "$package"
  adb shell "rm -f $data/files_chat.db* $data/files_agent.db* && rm -rf $data/files/app_files && mkdir -p $data/files"
  adb push "$phone"/files_* "$data/"
  adb push "$phone/app_files" "$data/files/"
  tmp=$(mktemp)
  adb shell cat "$prefs" > "$tmp"
  # SimpleX Lock's notice shows once there are chats; a user of the app has answered it
  python3 "$here/prefs-edit.py" "$tmp" -EncryptedDBPassphrase -InitializationVectorDBPassphrase string:NetworkSMPProxyMode=Never boolean:LANoticeShown=true > "$tmp.new"
  adb shell "cat > $prefs" < "$tmp.new"
  owner
  adb shell ls -la "$data" "$data/files"
  adb shell "ls $data/files/app_files | wc -l"
  grep -E 'OnboardingStage|NetworkSMPProxyMode|StoreDBPassphrase|InitialRandomDBPassphrase|WhatsNewVersion' "$tmp.new" || true
}

launch() {
  local activity
  activity=$(adb shell cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$package" | tail -n 1 | tr -d '\r')
  adb shell am start -W -n "$activity" "$@"
}

prep() {
  local out=$1 chat=$2
  export UI_OUT=$out
  launch
  answer_until "$chat" $((180 * ${WAIT_SCALE:-1})) Back
  "$here/../ui" shot prep-chat-list
  sleep $((20 * ${WAIT_SCALE:-1}))
  "$here/../ui" shot prep-after-20s
  adb shell am force-stop "$package"
}

case "${1:-}" in
  onboard) onboard "$2" "$3" ;;
  swap) swap "$2" ;;
  prep) prep "$2" "$3" ;;
  snapshot)
    adb shell am force-stop "$package"
    adb shell "cd $data && tar -cf $snapshot --exclude=./cache --exclude=./code_cache ."
    adb shell ls -la "$snapshot"
    ;;
  restore)
    adb shell am force-stop "$package"
    adb shell "cd $data && find . -mindepth 1 -maxdepth 1 ! -name cache ! -name code_cache -exec rm -rf {} + && tar -xf $snapshot"
    owner
    ;;
  # whole, as a phone installs an APK file, not incrementally as adb does by default
  install) adb install -r -t -g --no-incremental "$2" ;;
  launch)
    shift
    launch "$@"
    ;;
  *)
    sed -n '3,13s/^# \{0,1\}//p' "$0"
    exit 1
    ;;
esac
