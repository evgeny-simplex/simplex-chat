#!/bin/bash

# The app's data on the emulator, which runs adbd as root (emulator.sh):
#   device.sh onboard <apk> <out dir>      installs the app and goes through onboarding (smoke-test.sh onboarding)
#   device.sh swap <phone dir>             replaces the app's databases and files with the seeded ones (seed.sh); the
#                                          seeded databases are not encrypted, so the stored passphrase is removed
#   device.sh prep <out dir> <chat name>   starts the app, answers what it asks until the chat list shows the chat,
#                                          lets it receive for 20 s, stops it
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

onboard() {
  "$here/../smoke-test.sh" "$1" "$2" onboarding
  UI_OUT=$2 "$here/../ui" stop
}

swap() {
  local phone=$1 tmp
  adb shell am force-stop "$package"
  adb shell "rm -f $data/files_chat.db* $data/files_agent.db* && rm -rf $data/files/app_files && mkdir -p $data/files/app_files"
  adb push "$phone"/files_* "$data/"
  adb push "$phone/app_files/." "$data/files/app_files/"
  tmp=$(mktemp)
  adb shell cat "$prefs" > "$tmp"
  python3 "$here/prefs-edit.py" "$tmp" -EncryptedDBPassphrase -InitializationVectorDBPassphrase string:NetworkSMPProxyMode=Never > "$tmp.new"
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
  local out=$1 chat=$2 deadline answered=""
  export UI_OUT=$out
  launch
  deadline=$((SECONDS + 180))
  until "$here/../ui" find "$chat" > /dev/null 2>&1; do
    for answer in "Accept" "OK" "Allow" "Not now" "Later" "Continue" "Close"; do
      if "$here/../ui" find "$answer" > /dev/null 2>&1; then
        "$here/../ui" shot "prep-$(tr -cd 'A-Za-z' <<< "$answer")"
        "$here/../ui" click-text "$answer"
        answered+=" $answer"
        break
      fi
    done
    if [ "$SECONDS" -ge "$deadline" ]; then
      "$here/../ui" shot prep-no-chat-list
      echo "error: no \"$chat\" in the chat list 180 s after the start"
      return 1
    fi
    sleep 2
  done
  echo "the chat list shows \"$chat\"; answered:${answered:- nothing}"
  "$here/../ui" shot prep-chat-list
  sleep 20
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
  install) adb install -r -t -g "$2" ;;
  launch)
    shift
    launch "$@"
    ;;
  *)
    sed -n '3,12s/^# \{0,1\}//p' "$0"
    exit 1
    ;;
esac
