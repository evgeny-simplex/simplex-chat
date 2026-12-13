#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
android=$here/../../android/perf
ui=$here/../ui
apps=$(cd "$1" && pwd)
work=$(cd "$2" && pwd)
bin=$(cd "$3" && pwd)
mkdir -p "$4"
out=$(cd "$4" && pwd)
shift 4
builds=("$@")
export UI_OUT=$out/prep
mkdir -p "$UI_OUT"
. "$here/sim.sh"
big=$(jq -r .big "$work/state/state.json")

relocate() {
  local old
  old=$(cat "$work/seed-dir")
  perl -pi -e "s#\\Q$old\\E#$work#g" "$work/state/smp/etc/smp-server.ini" "$work/state/xftp/etc/file-server.ini"
  grep -n -F "$work" "$work/state/smp/etc/smp-server.ini" "$work/state/xftp/etc/file-server.ini" || true
}

backend() {
  case "$1" in
    start)
      "$android/servers.sh" start "$bin" "$work/state"
      "$android/clients.sh" start "$bin" "$work/state" peers 6002 "$work/media/files"
      ;;
    stop)
      "$android/clients.sh" stop "$work/state" peers
      "$android/servers.sh" stop "$work/state"
      ;;
  esac
}

swap_seeded() {
  local group f
  group=$(group_dir)
  rm -rf "$group"/simplex_v1_chat.db* "$group"/simplex_v1_agent.db* "$group/app_files"
  for f in "$work"/phone/files_chat.db*; do
    cp "$f" "$group/simplex_v1_chat.db${f##*files_chat.db}"
  done
  for f in "$work"/phone/files_agent.db*; do
    cp "$f" "$group/simplex_v1_agent.db${f##*files_agent.db}"
  done
  ditto "$work/phone/app_files" "$group/app_files"
  xcrun simctl spawn "$SIM_UDID" defaults write "$group/Library/Preferences/group.chat.simplex.app" networkSMPProxyMode -string never
  xcrun simctl spawn "$SIM_UDID" defaults write "$(data_dir)/Library/Preferences/chat.simplex.app" localAuthenticationNoticeShown -bool true
  ls -la "$group"
  echo "app files: $(find "$group/app_files" -type f | wc -l)"
}

answer_until_shown() {
  local text=$1 secs=$2 deadline answer
  deadline=$((SECONDS + secs))
  until "$ui" find "$text" > /dev/null 2>&1; do
    for answer in OK Ok Close "Not now" Later Cancel; do
      if "$ui" tap "$answer" 1 > /dev/null 2>&1; then
        echo "answered $answer"
        break
      fi
    done
    if [ "$SECONDS" -ge "$deadline" ]; then
      "$ui" shot "no-$text"
      echo "::error::no \"$text\" after $secs s"
      return 1
    fi
    sleep 2
  done
}

prep() {
  local dir=$out/prep/settle pid status=0
  logs_to "$dir" app
  pid=$(launch_app "$dir")
  wait_rows "$dir" "$pid" 600 || status=$?
  if [ "$status" -ne 0 ]; then
    failed_start "$dir"
    stop_logs "$dir"
    return "$status"
  fi
  answer_until_shown "$big" 120
  "$ui" shot prep-chat-list
  sleep 20
  "$ui" shot prep-after-20s
  stop_app
  stop_logs "$dir"
}

pass() {
  local build=$1 mode=$2 dir=$out/$1/$2 status=0
  mkdir -p "$dir"
  echo "::group::$build $mode"
  restore "$out/snapshot"
  rm -rf "$work/state"
  tar -C "$work" -xf "$work/state.tar"
  backend start
  BIG=$big "$here/scenario.sh" "$mode" "$dir" "$work/state/state.json" 6002 || status=$?
  backend stop
  cp "$work"/state/*.log "$dir/" 2> /dev/null || true
  echo "::endgroup::"
  if [ "$status" -ne 0 ]; then
    echo "::error::$build $mode failed"
  fi
}

new_simulator perf-scenario

echo "::group::onboarding with ${builds[0]}"
onboard "$apps/${builds[0]}/SimpleX.app"
echo "::endgroup::"

echo "::group::seeded data"
relocate
backend start
swap_seeded
prep
backend stop
snapshot "$out/snapshot"
tar -C "$work" -cf "$work/state.tar" state
echo "::endgroup::"

for build in "${builds[@]}"; do
  stop_app
  xcrun simctl install "$SIM_UDID" "$apps/$build/SimpleX.app"
  pass "$build" timing
  pass "$build" profile
done
xcrun simctl shutdown "$SIM_UDID"
