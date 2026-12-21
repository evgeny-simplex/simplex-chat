#!/bin/bash

set -euo pipefail

out=$1
rounds=$2
shift 2
stats_rounds=${STATS_ROUNDS:-1}
notifications=${NSE_NOTIFICATIONS:-1}
pause=12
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
  if [ -f "${apps[$i]}/nse-harness" ]; then
    cp "${apps[$i]}/nse-harness" "$bin/harness-${labels[$i]}/nse-harness"
    touch "$bin/harness-${labels[$i]}/native"
  else
    xcrun --sdk iphonesimulator clang -O2 -Wall -target arm64-apple-ios15.0-simulator \
      -F "${apps[$i]}/Frameworks" -framework SimpleXChat -Wl,-rpath,"${apps[$i]}/Frameworks" \
      -o "$bin/harness-${labels[$i]}/nse-harness" "$here/harness.c"
  fi
done

runtime=com.apple.CoreSimulator.SimRuntime.iOS-$(xcrun --sdk iphonesimulator --show-sdk-version | tr . -)
SIM_UDID=$(xcrun simctl create nse-memory com.apple.CoreSimulator.SimDeviceType.iPhone-17 "$runtime")
echo "simulator $SIM_UDID, runtime $runtime"
xcrun simctl boot "$SIM_UDID"
xcrun simctl bootstatus "$SIM_UDID" -b

run_harness() {
  local harness=$1
  shift
  if [ -f "$(dirname "$harness")/native" ]; then
    "$harness" "$@"
  else
    SIMCTL_CHILD_NSE_PAGES="${NSE_PAGES:-}" SIMCTL_CHILD_NSE_DUMP="${NSE_DUMP:-}" SIMCTL_CHILD_NSE_NOTIFICATIONS="$notifications" SIMCTL_CHILD_NSE_KINDS="${NSE_KINDS:-}" SIMCTL_CHILD_NSE_IMAGE="${NSE_IMAGE:-}" SIMCTL_CHILD_NSE_MEDIA_SIZES="${NSE_MEDIA_SIZES:-}" xcrun simctl spawn "$SIM_UDID" "$harness" "$@"
  fi
}

data=$out/data
for label in "${labels[@]}"; do
  mkdir -p "$data/$label/a" "$data/$label/b"
  run_harness "$bin/harness-$label/nse-harness" setup "$data/$label/a/simplex_v1" "$data/$label/b/simplex_v1" > "$out/setup-$label.log" 2>&1 || {
    cat "$out/setup-$label.log"
    exit 1
  }
  echo "setup $label:"
  grep -E 'REQ|SETUP|FAIL' "$out/setup-$label.log"
done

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
  limited 5 sudo footprint "$pid" > "$dir/$name.footprint.txt" 2>&1
  limited 5 sudo vmmap -summary "$pid" > "$dir/$name.vmmap-summary.txt" 2>&1
  if [ "$full" = full ]; then
    limited 6 sudo vmmap -w "$pid" > "$dir/$name.vmmap.txt" 2>&1
  fi
}

measure() {
  local label=$1 app=$2 rts=$3 round=$4 dir pid sampler harness db_a status=ok full=summary run seen= dump= received cache= media=
  dir=$out/runs/$label/$round
  mkdir -p "$dir"
  [ "$round" = 1 ] && full=full
  [ -f "$app/nse-sqlite-cache" ] && cache=$(cat "$app/nse-sqlite-cache")
  [[ " ${DUMP_LABELS:-} " == *" $label "* ]] && dump=1
  [[ " ${MEDIA_LABELS:-} " == *" $label "* ]] && media=1
  harness=$bin/harness-$label/nse-harness
  if ((round > rounds - stats_rounds)); then
    [ -f "$app/nse-rts" ] && [ -z "$rts" ] && rts=$(cat "$app/nse-rts")
    rts="${rts:-$nse_rts} -S$dir/rts-stats.txt -l-ag -ol$dir/rts.eventlog --eventlog-flush-interval=1"
  fi
  echo "${rts:-haskell_init_nse}" > "$dir/rts.txt"
  db_a=$data/$label/a/simplex_v1
  run_harness "$harness" send "$data/$label/b/simplex_v1" "round $round $label" "$notifications" > "$dir/send.log" 2>&1 || status="message not sent"
  "$sample" "harness-$label/" "/nse-harness" 40 300 "$dir/samples.csv" > "$dir/pid" 2> "$dir/sample.err" &
  sampler=$!
  NSE_SQLITE_CACHE=$cache NSE_PAGES=$dir NSE_DUMP=$dump NSE_MEDIA_SIZES=$media NSE_NOTIFICATIONS=$notifications run_harness "$harness" nse "$db_a" "$pause" $rts > "$dir/harness.log" 2>&1 &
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
      for name in $(sed -n 's/^MARK \([a-z0-9]*\) .*/\1/p' "$dir/harness.log"); do
        case " $seen " in
          *" $name "*) ;;
          *)
            seen="$seen $name"
            case "$name" in
              launched | started | handled* | suspended*) snapshot "$pid" "$dir" "$name" "$full" ;;
            esac
            ;;
        esac
      done
      sleep 0.05
    done
  fi
  wait "$run" || status="$status; harness exit $?"
  kill "$sampler" 2> /dev/null || true
  wait "$sampler" 2> /dev/null || true
  received=$(sed -n 's/^RECEIVED items=[0-9]* ntfMessage=\([0-9]*\)$/\1/p' "$dir/harness.log" | tail -n 1)
  [ "${received:-0}" -ge "$notifications" ] || status="$status; ${received:-0} of $notifications messages received"
  echo "$status" > "$dir/status"
  echo "$label round $round: $status, peak $(tail -n 1 "$dir/samples.csv" 2> /dev/null | cut -d, -f3) bytes"
}

for ((round = 1; round <= rounds; round++)); do
  if ((round % 2)); then order=$(seq 0 $((${#labels[@]} - 1))); else order=$(seq $((${#labels[@]} - 1)) -1 0); fi
  for i in $order; do
    measure "${labels[$i]}" "${apps[$i]}" "${rts_opts[$i]}" "$round"
  done
done

xcrun simctl shutdown "$SIM_UDID" || true
python3 "$here/summary.py" "$out" > "$out/summary.md"
cat "$out/summary.md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$out/summary.md" >> "$GITHUB_STEP_SUMMARY"; fi
