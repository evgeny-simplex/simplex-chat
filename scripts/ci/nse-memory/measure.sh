#!/bin/bash

# Measures the memory footprint of the core's notification service flow in an iPhone simulator.
# A simulated push (xcrun simctl push) does not start a notification service extension in the simulator: the
# simulator adds it as a local notification request. So harness.c, linked with each app's SimpleXChat framework and
# spawned in the simulator, makes the extension's calls: the RTS options of haskell_init_nse, the database opened in
# background mode, the commands of doStartChat, /_ntf conns, /_ntf conn messages for a message waiting on the server,
# and the suspension. Two profiles in a separate database pair, connected once through the preset servers, provide
# the message: before each measured run the second profile sends one.
# Each round runs each label in turn, in alternating order. The sampler records the footprint every 10 ms, and
# footprint and vmmap record a breakdown at each step the harness marks (launched, started, handled, suspended).
# A label may give RTS options after @, which replace those of haskell_init_nse. The last STATS_ROUNDS rounds
# (default 1) add -S, the RTS statistics of each garbage collection. An app path that is not a directory is taken
# relative to APPS_DIR.
# Usage: scripts/ci/nse-memory/measure.sh <out dir> <rounds> <label>=<SimpleX.app>[@<RTS options>] ...

set -euo pipefail

out=$1
rounds=$2
shift 2
stats_rounds=${STATS_ROUNDS:-1}
pause=8
nse_rts="-A256k -H512k -F0.5 -Fd0.3 -c"
here=$(cd "$(dirname "$0")" && pwd)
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
bin=$RUNNER_TEMP/nse-memory-bin
mkdir -p "$bin"

sample=$bin/sample
cc -O2 -Wall -o "$sample" "$here/sample.c"
for i in "${!labels[@]}"; do
  mkdir -p "$bin/harness-${labels[$i]}"
  xcrun --sdk iphonesimulator clang -O2 -Wall -target arm64-apple-ios15.0-simulator \
    -F "${apps[$i]}/Frameworks" -framework SimpleXChat -Wl,-rpath,"${apps[$i]}/Frameworks" \
    -o "$bin/harness-${labels[$i]}/nse-harness" "$here/harness.c"
done
harness0=$bin/harness-${labels[0]}/nse-harness

runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
SIM_UDID=$(xcrun simctl create nse-memory com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
echo "simulator $SIM_UDID, runtime $runtime"
xcrun simctl boot "$SIM_UDID"
xcrun simctl bootstatus "$SIM_UDID" -b

data=$out/data
mkdir -p "$data/a" "$data/b"
db_a=$data/a/simplex_v1
db_b=$data/b/simplex_v1
xcrun simctl spawn "$SIM_UDID" "$harness0" setup "$db_a" "$db_b" > "$out/setup.log" 2>&1 || {
  cat "$out/setup.log"
  exit 1
}
grep -E 'REQ|SETUP|FAIL' "$out/setup.log"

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
  limited 20 sudo footprint "$pid" > "$dir/$name.footprint.txt" 2>&1
  limited 20 sudo vmmap -summary "$pid" > "$dir/$name.vmmap-summary.txt" 2>&1
  if [ "$full" = full ]; then
    limited 30 sudo vmmap -w "$pid" > "$dir/$name.vmmap.txt" 2>&1
  fi
}

measure() {
  local label=$1 app=$2 rts=$3 round=$4 dir pid sampler harness status=ok full=summary run seen=
  dir=$out/runs/$label/$round
  mkdir -p "$dir"
  [ "$round" = 1 ] && full=full
  harness=$bin/harness-$label/nse-harness
  if ((round > rounds - stats_rounds)); then
    rts="${rts:-$nse_rts} -S$dir/rts-stats.txt"
  fi
  echo "${rts:-haskell_init_nse}" > "$dir/rts.txt"
  xcrun simctl spawn "$SIM_UDID" "$harness0" send "$db_b" "round $round $label" > "$dir/send.log" 2>&1 || status="message not sent"
  "$sample" "harness-$label/" "/nse-harness" 40 300 "$dir/samples.csv" > "$dir/pid" 2> "$dir/sample.err" &
  sampler=$!
  # shellcheck disable=SC2086
  xcrun simctl spawn "$SIM_UDID" "$harness" nse "$db_a" "$pause" $rts > "$dir/harness.log" 2>&1 &
  run=$!
  local deadline=$((SECONDS + 40))
  until [ -s "$dir/pid" ]; do
    if [ "$SECONDS" -ge "$deadline" ] || ! kill -0 "$sampler" 2> /dev/null; then
      status="no harness process"
      break
    fi
    sleep 0.02
  done
  if [ -s "$dir/pid" ]; then
    pid=$(cat "$dir/pid")
    while kill -0 "$run" 2> /dev/null; do
      for name in $(sed -n 's/^MARK \([a-z]*\) .*/\1/p' "$dir/harness.log"); do
        case " $seen " in
          *" $name "*) ;;
          *)
            seen="$seen $name"
            [ "$name" = end ] || snapshot "$pid" "$dir" "$name" "$full"
            ;;
        esac
      done
      sleep 0.05
    done
  fi
  wait "$run" || status="$status; harness exit $?"
  kill "$sampler" 2> /dev/null || true
  wait "$sampler" 2> /dev/null || true
  grep -q '^RECEIVED items=[1-9]' "$dir/harness.log" || status="$status; no message received"
  echo "$status" > "$dir/status"
  echo "$label round $round: $status, peak $(tail -n 1 "$dir/samples.csv" 2> /dev/null | cut -d, -f3) bytes"
}

for ((round = 1; round <= rounds; round++)); do
  if ((round % 2)); then order=$(seq 0 $((${#labels[@]} - 1))); else order=$(seq $((${#labels[@]} - 1)) -1 0); fi
  for i in $order; do
    measure "${labels[$i]}" "${apps[$i]}" "${rts_opts[$i]}" "$round"
  done
done

for i in "${!labels[@]}"; do
  dir=$out/nse-executable/${labels[$i]}
  mkdir -p "$dir"
  "$sample" "/PlugIns/SimpleX NSE.appex/" "/SimpleX NSE" 20 15 "$dir/samples.csv" > "$dir/pid" 2> "$dir/sample.err" &
  sampler=$!
  xcrun simctl spawn "$SIM_UDID" "${apps[$i]}/PlugIns/SimpleX NSE.appex/SimpleX NSE" > "$dir/run.log" 2>&1 &
  run=$!
  sleep 8
  if [ -s "$dir/pid" ] && kill -0 "$(cat "$dir/pid")" 2> /dev/null; then
    snapshot "$(cat "$dir/pid")" "$dir" launched full
  fi
  kill "$run" 2> /dev/null || true
  [ -s "$dir/pid" ] && kill -9 "$(cat "$dir/pid")" 2> /dev/null || true
  wait "$sampler" 2> /dev/null || true
done

xcrun simctl shutdown "$SIM_UDID" || true
python3 "$here/summary.py" "$out" > "$out/summary.md"
cat "$out/summary.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$out/summary.md" >> "$GITHUB_STEP_SUMMARY"; fi
