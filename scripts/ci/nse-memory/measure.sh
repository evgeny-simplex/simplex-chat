#!/bin/bash

# Measures the memory footprint of the app's notification service extension in an iPhone simulator.
# The first app is onboarded by smoke-test.sh, put in the background until its chat is suspended, and terminated.
# Then each round installs each app in turn, in alternating order, kills the extension, and sends two simulated pushes:
# the first starts a new extension process (cold), the second reaches the same process (warm).
# The sampler records the process footprint every 10 ms; footprint and vmmap record a breakdown when the
# extension's chat is active and when it is suspended (nseState in the app group's defaults).
# A label may add RTS options after @, which the extension's RTS reads from GHCRTS (launchctl setenv in the simulator);
# options that hs_init.c passes in argv take precedence. The last STATS_ROUNDS rounds (default 1) add -S, the RTS
# statistics of each garbage collection, written to the app group container and copied to the run.
# An app path that is not a directory is taken relative to APPS_DIR.
# Usage: scripts/ci/nse-memory/measure.sh <out dir> <rounds> <label>=<SimpleX.app>[@<RTS options>] ...

set -euo pipefail

out=$1
rounds=$2
shift 2
stats_rounds=${STATS_ROUNDS:-1}
here=$(cd "$(dirname "$0")" && pwd)
bundle_id=chat.simplex.app
app_group=group.chat.simplex.app
nse_exe="SimpleX NSE.appex/SimpleX NSE"
labels=()
apps=()
rts_opts=()
for arg in "$@"; do
  labels+=("${arg%%=*}")
  app_rts=${arg#*=}
  app=${app_rts%%@*}
  [ -d "$app" ] || app=${APPS_DIR:-.}/$app
  apps+=("$(cd "$app" && pwd)")
  if [[ "$app_rts" == *@* ]]; then rts_opts+=("${app_rts#*@}"); else rts_opts+=(""); fi
done
mkdir -p "$out"
out=$(cd "$out" && pwd)

sample=$RUNNER_TEMP/nse-sample
cc -O2 -Wall -o "$sample" "$here/sample.c"

python3 - "$out/payload.json" <<'EOF'
import base64, json, os, sys
payload = {
    "Simulator Target Bundle": "chat.simplex.app",
    "aps": {"mutable-content": 1, "alert": "Encrypted message or another app event", "category": "NTF_CAT_CHECK_MESSAGE"},
    "notificationData": {
        "nonce": base64.urlsafe_b64encode(os.urandom(24)).decode(),
        "message": base64.urlsafe_b64encode(os.urandom(2048 + 16)).decode(),
    },
}
json.dump(payload, open(sys.argv[1], "w"))
EOF

"$(dirname "$here")/ios-sim/smoke-test.sh" "${apps[0]}" "$out/onboarding"
SIM_UDID=$(xcrun simctl list devices -j | jq -r '[.devices[][] | select(.name == "ci-iphone" and .state == "Booted") | .udid] | last')
export SIM_UDID
echo "simulator $SIM_UDID"
prefs=$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" "$app_group")/Library/Preferences/$app_group

group_default() {
  xcrun simctl spawn "$SIM_UDID" defaults read "$prefs" "$1" 2> /dev/null || true
}

wait_default() {
  local key=$1 value=$2 secs=$3 deadline=$((SECONDS + $3))
  until [ "$(group_default "$key")" = "$value" ]; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "$key is $(group_default "$key"), not $value, after $secs s"
      return 1
    fi
    sleep 0.2
  done
}

xcrun simctl spawn "$SIM_UDID" log stream --level debug --style compact --predicate 'process == "SimpleX NSE" OR process == "SimpleX"' > "$out/nse.log" 2>&1 &
log_pid=$!
xcrun simctl spawn "$SIM_UDID" log stream --level info --style compact --predicate '(process IN {"usernotificationsd", "SpringBoard", "pkd", "runningboardd", "launchd_sim", "extensionkitservice", "SimulatorBridge"}) AND (eventMessage CONTAINS[c] "simplex" OR eventMessage CONTAINS[c] "service extension" OR eventMessage CONTAINS[c] "push")' > "$out/system.log" 2>&1 &
system_log_pid=$!
trap 'kill "$log_pid" "$system_log_pid" 2> /dev/null || true' EXIT
xcrun simctl spawn "$SIM_UDID" pluginkit -m -v -A -p com.apple.usernotifications.service > "$out/pluginkit.txt" 2>&1 || true
cat "$out/pluginkit.txt"

xcrun simctl launch "$SIM_UDID" com.apple.Preferences
wait_default appState suspended 90
xcrun simctl terminate "$SIM_UDID" "$bundle_id" || true
sleep 2
echo "app in the background and terminated, appState: $(group_default appState), nseState: $(group_default nseState)"

kill_nse() {
  local deadline=$((SECONDS + 10)) pids
  while pids=$("$sample" "$SIM_UDID" "$nse_exe") && [ -n "$pids" ]; do
    kill -9 $pids 2> /dev/null || true
    [ "$SECONDS" -lt "$deadline" ] || break
    sleep 0.2
  done
}

now_ms() {
  python3 -c 'import time; print(int(time.time() * 1000))'
}

limited() {
  local secs=$1 pid
  shift
  "$@" &
  pid=$!
  (sleep "$secs" && kill -9 "$pid" 2> /dev/null) &
  wait "$pid" || true
}

snapshot() {
  local pid=$1 dir=$2 name=$3 full=$4
  now_ms > "$dir/$name.time"
  limited 30 sudo footprint "$pid" > "$dir/$name.footprint.txt" 2>&1
  limited 30 sudo vmmap -summary "$pid" > "$dir/$name.vmmap-summary.txt" 2>&1
  if [ "$full" = full ]; then
    limited 60 sudo vmmap -w "$pid" > "$dir/$name.vmmap.txt" 2>&1
    limited 60 sudo heap -s "$pid" > "$dir/$name.heap.txt" 2>&1
  fi
}

group_dir=$(xcrun simctl get_app_container "$SIM_UDID" "$bundle_id" "$app_group")
installed=
measure() {
  local label=$1 app=$2 rts=$3 round=$4 dir pid sampler status=ok full=summary stats=
  dir=$out/runs/$label/$round
  mkdir -p "$dir"
  [ "$round" = 1 ] && full=full
  if [ "$installed" != "$app" ]; then
    xcrun simctl install "$SIM_UDID" "$app"
    installed=$app
    sleep 3
  fi
  if ((round > rounds - stats_rounds)); then
    stats=$group_dir/rts-stats-$label-$round.txt
    rm -f "$stats"
    rts="$rts -S$stats"
  fi
  if [ -n "${rts// /}" ]; then
    xcrun simctl spawn "$SIM_UDID" launchctl setenv GHCRTS "$rts"
  else
    xcrun simctl spawn "$SIM_UDID" launchctl unsetenv GHCRTS
  fi
  echo "GHCRTS: $(xcrun simctl spawn "$SIM_UDID" launchctl getenv GHCRTS || true)" > "$dir/rts.txt"
  kill_nse
  echo "appState before the push: $(group_default appState), nseState: $(group_default nseState)" > "$dir/state.txt"
  "$sample" "$SIM_UDID" "$nse_exe" 40 300 "$dir/samples.csv" > "$dir/pid" 2> "$dir/sample.err" &
  sampler=$!
  now_ms > "$dir/push1.time"
  xcrun simctl push "$SIM_UDID" "$bundle_id" "$out/payload.json"
  local deadline=$((SECONDS + 40))
  until [ -s "$dir/pid" ]; do
    if [ "$SECONDS" -ge "$deadline" ] || ! kill -0 "$sampler" 2> /dev/null; then
      status="no extension process"
      xcrun simctl io "$SIM_UDID" screenshot "$dir/no-extension.png" > /dev/null 2>&1 || true
      break
    fi
    sleep 0.05
  done
  if [ "$status" = ok ]; then
    pid=$(cat "$dir/pid")
    if wait_default nseState active 30; then snapshot "$pid" "$dir" cold-active "$full"; else status="cold: chat not active"; fi
    if wait_default nseState suspended 30; then snapshot "$pid" "$dir" cold-suspended "$full"; else status="cold: chat not suspended"; fi
    sleep 2
    now_ms > "$dir/push2.time"
    xcrun simctl push "$SIM_UDID" "$bundle_id" "$out/payload.json"
    if wait_default nseState active 30; then snapshot "$pid" "$dir" warm-active summary; else status="$status; warm: chat not active"; fi
    if wait_default nseState suspended 30; then snapshot "$pid" "$dir" warm-suspended summary; else status="$status; warm: chat not suspended"; fi
    kill -0 "$pid" 2> /dev/null && echo "alive" > "$dir/alive-at-end" || echo "ended" > "$dir/alive-at-end"
  fi
  kill "$sampler" 2> /dev/null || true
  wait "$sampler" 2> /dev/null || true
  kill_nse
  if [ -n "$stats" ]; then
    cp "$stats" "$dir/rts-stats.txt" 2> /dev/null || echo "no RTS statistics written" > "$dir/rts-stats.txt"
  fi
  echo "$status" > "$dir/status"
  echo "$label round $round: $status, peak $(tail -n 1 "$dir/samples.csv" 2> /dev/null | cut -d, -f3) bytes"
}

for ((round = 1; round <= rounds; round++)); do
  if ((round % 2)); then order=$(seq 0 $((${#labels[@]} - 1))); else order=$(seq $((${#labels[@]} - 1)) -1 0); fi
  for i in $order; do
    measure "${labels[$i]}" "${apps[$i]}" "${rts_opts[$i]}" "$round"
  done
done
xcrun simctl spawn "$SIM_UDID" launchctl unsetenv GHCRTS

python3 "$here/summary.py" "$out" > "$out/summary.md"
cat "$out/summary.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$out/summary.md" >> "$GITHUB_STEP_SUMMARY"; fi
