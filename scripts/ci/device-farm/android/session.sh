#!/bin/bash

set -uo pipefail

package=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
operations=${PICTURE_EXPERIMENT_OPERATIONS:-send,row,full,preview,anim}
conditions=${PICTURE_EXPERIMENT_CONDITIONS:-main,background,little,big}
seed=${PICTURE_EXPERIMENT_SEED:-1}
repeat=${PICTURE_EXPERIMENT_REPEAT:-0.05}
encrypted=${PICTURE_EXPERIMENT_ENCRYPTED:-1}
minutes=${PICTURE_EXPERIMENT_MINUTES:-83}
deadline=$((SECONDS + minutes * 60))
reserve=600
overrun_seconds=300
stop_seconds=180
idle_seconds=30
monitor_seconds=10
start_seconds=120
app=chat.simplex.app
tests=chat.simplex.app.test
runner=$tests/androidx.test.runner.AndroidJUnitRunner
results=/data/user/0/$app/cache/picture-experiment
remote=/data/local/tmp/picture-experiment
trace=/data/misc/perfetto-traces/picture-experiment.pftrace
perfetto_pid=

section() {
  echo
  echo "=== $1, $SECONDS s"
}

shell() {
  adb shell "$@" < /dev/null 2>&1 | tr -d '\r'
}

uptime_ns() {
  local uptime
  uptime=$(shell cat /proc/uptime)
  uptime=${uptime%% *}
  echo "${uptime%.*}${uptime#*.}0000000"
}

state() {
  local dir=$out/state-$1
  mkdir -p "$dir"
  for property in ro.product.manufacturer ro.product.model ro.product.device ro.soc.manufacturer ro.soc.model ro.build.fingerprint ro.build.type ro.build.version.release ro.build.version.sdk ro.dalvik.vm.native.bridge pm.dexopt.install; do
    echo "$property: $(shell getprop "$property")"
  done > "$dir/properties.txt"
  shell 'for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "${c##*/} capacity=$(cat $c/cpu_capacity 2>/dev/null) max=$(cat $c/cpufreq/cpuinfo_max_freq 2>/dev/null) cur=$(cat $c/cpufreq/scaling_cur_freq 2>/dev/null) governor=$(cat $c/cpufreq/scaling_governor 2>/dev/null) related=$(cat $c/cpufreq/related_cpus 2>/dev/null)"; done' > "$dir/cpus.txt"
  shell 'for s in /dev/cpuset/*/; do [ -f $s/cpus ] && echo "$s $(cat $s/cpus)"; done' > "$dir/cpusets.txt"
  shell uname -a > "$dir/uname.txt"
  shell dumpsys thermalservice > "$dir/thermalservice.txt"
  shell dumpsys battery > "$dir/battery.txt"
  shell dumpsys powerstats > "$dir/powerstats.txt"
  shell dumpsys power | grep -E 'mWakefulness=|Display Power|mStayOn=|mIsPowered=' > "$dir/power.txt"
  shell dumpsys window policy | grep -E 'showing=|occluded=|secure=|mIsShowing=' > "$dir/keyguard.txt"
  shell 'top -b -n 1 | head -n 40' > "$dir/top.txt"
  cat "$dir/properties.txt" "$dir/cpus.txt" "$dir/power.txt" "$dir/keyguard.txt"
  grep -m 1 'Thermal Status' "$dir/thermalservice.txt"
  grep -E '^ *(level|temperature|status|USB powered):' "$dir/battery.txt"
}

install_apps() {
  adb uninstall "$tests" < /dev/null > /dev/null 2>&1
  adb uninstall "$app" < /dev/null > /dev/null 2>&1
  adb install -r -t "$package/picture-experiment-app.apk" < /dev/null || return 1
  adb install -r -t "$package/picture-experiment-tests.apk" < /dev/null || return 1
  sha256sum "$package"/*.apk | tee "$out/apks.txt"
  shell dumpsys package "$app" > "$out/package-app.txt"
  shell dumpsys package "$tests" > "$out/package-tests.txt"
  grep -m 4 -E 'versionName=|pkgFlags=|privateFlags=' "$out/package-app.txt"
  shell pm list instrumentation | grep -F "$runner"
}

start_trace() {
  { cat "$package/power.cfg"; echo "duration_ms: $(((deadline - SECONDS) * 1000))"; } > "$out/power.cfg"
  shell mkdir -p "$remote"
  adb push "$out/power.cfg" "$remote/power.cfg" < /dev/null > /dev/null
  shell rm -f "$trace"
  shell "cat $remote/power.cfg | perfetto --txt -c - -o $trace --background" > "$out/perfetto-start.txt"
  perfetto_pid=$(grep -E '^[0-9]+$' "$out/perfetto-start.txt" | tail -n 1)
  echo "perfetto: ${perfetto_pid:-not started}"
  cat "$out/perfetto-start.txt"
}

stop_trace() {
  local waited=0
  if [ -z "$perfetto_pid" ]; then
    return
  fi
  shell kill -TERM "$perfetto_pid"
  while [ "$waited" -lt 30 ] && adb shell kill -0 "$perfetto_pid" < /dev/null > /dev/null 2>&1; do
    sleep 1
    waited=$((waited + 1))
  done
  adb pull "$trace" "$out/trace.pftrace" < /dev/null
  shell rm -f "$trace"
}

idle() {
  local start end
  start=$(uptime_ns)
  sleep "$idle_seconds"
  end=$(uptime_ns)
  printf 'IDLE\t%s\t%s\t%s\n' "$1" "$start" "$end" >> "$out/idle.tsv"
  echo "idle $1: $start to $end ns of CLOCK_BOOTTIME"
}

start_app() {
  local pid ticks previous=0 waited=0 quiet=0
  shell am start -W -n "$app/.MainActivity" | grep -E '^(Status|TotalTime|WaitTime):'
  pid=$(shell pidof -s "$app")
  while [ "$waited" -lt "$start_seconds" ] && [ "$quiet" -lt 3 ]; do
    sleep 2
    waited=$((waited + 2))
    ticks=$(shell cat "/proc/$pid/stat" | awk '/\) / { sub(/^.*\) /, ""); print $12 + $13 }')
    if [ -z "$ticks" ]; then
      break
    fi
    if [ $((ticks - previous)) -le 10 ]; then
      quiet=$((quiet + 1))
    else
      quiet=0
    fi
    previous=$ticks
  done
  echo "app: process ${pid:-not found}, ${ticks:-no} CPU ticks after $waited s, the last $((quiet * 2)) s with at most 10 ticks per 2 s"
  shell am force-stop "$app"
}

monitor() {
  while kill -0 "$$" 2> /dev/null; do
    shell 'cat /proc/uptime; dumpsys thermalservice; dumpsys power | grep -m 1 mWakefulness=' | awk '
      NR == 1 && $1 ~ /^[0-9]+\.[0-9][0-9]$/ { sub(/\./, "", $1); time = $1 "0000000" }
      /^Current temperatures from HAL:/ { current = 1; next }
      current && time != "" && /Temperature\{/ {
        value = $0; sub(/.*mValue=/, "", value); sub(/,.*/, "", value)
        kind = $0; sub(/.*mType=/, "", kind); sub(/,.*/, "", kind)
        name = $0; sub(/.*mName=/, "", name); sub(/,.*/, "", name)
        print "TEMPERATURE\t" time "\t" name "\t" kind "\t" value
        next
      }
      { current = 0 }
      time != "" && /mWakefulness=/ { sub(/.*mWakefulness=/, ""); print "WAKEFULNESS\t" time "\t" $0 }
    ' >> "$out/monitor.tsv"
    sleep "$monitor_seconds"
  done
}

instrument() {
  local name=$1 seconds=$2 status
  shift 2
  timeout "$seconds" adb shell am instrument -w -e class chat.simplex.app.PictureExperimentTest "$@" "$runner" < /dev/null | tr -d '\r' > "$out/$name.log"
  status=${PIPESTATUS[0]}
  if [ "$status" -eq 124 ]; then
    echo "$name: stopped at its limit of $seconds s"
    shell am force-stop "$app"
  fi
  sed -n 's/^EXPERIMENT //p' "$out/$name.log" > "$out/$name.tsv"
  echo "$name: $(grep -c $'^GROUP\t' "$out/$name.tsv") groups, $(grep -c $'^SAMPLE\t' "$out/$name.tsv") samples, $(grep $'^END\t' "$out/$name.tsv" | tr '\t' ' ' || echo 'no END')"
  grep -E '^(OK|FAILURES|INSTRUMENTATION_)' "$out/$name.log" | head -n 5
}

section "device"
shell svc power stayon true
shell input keyevent KEYCODE_WAKEUP
shell wm dismiss-keyguard
state start

section "install"
if ! install_apps; then
  echo "error: the apps did not install"
  exit 1
fi

section "app"
start_app

section "trace"
start_trace
: > "$out/monitor.tsv"
monitor &
monitor_pid=$!
echo "monitor: the temperatures and the wakefulness every $monitor_seconds s"

section "idle"
idle before

section "groups"
budget=$((deadline - SECONDS - reserve))
if [ "$budget" -lt $((overrun_seconds + 60)) ]; then
  echo "error: $minutes minutes leave no time for the groups"
  exit 1
fi
instrument main "$((deadline - SECONDS - stop_seconds))" -e operations "$operations" -e conditions "$conditions" -e seed "$seed" -e repeat "$repeat" -e deadline "$((budget - overrun_seconds))" -e encrypted "$encrypted" -e out "$results/main.tsv"

section "idle"
idle after

section "trace"
stop_trace

section "memory"
awk -F '\t' '$1 == "SAMPLE" { order = $5 == "send" ? 0 : 1; print order "\t" $5 "/" $6 "/" $8 }' "$out/main.tsv" | sort -u | cut -f 2 > "$out/memory.txt"
measured=0
while read -r measurement; do
  left=$((deadline - SECONDS - 120))
  if [ "$left" -lt 60 ]; then
    echo "no time left for $measurement and the rest"
    break
  fi
  measured=$((measured + 1))
  instrument "memory-$measured" "$((left < 300 ? left : 300))" -e memory "$measurement" -e encrypted "$encrypted" -e out "$results/memory-$measured.tsv"
done < "$out/memory.txt"

section "monitor"
kill "$monitor_pid" 2> /dev/null
awk -F '\t' '
  $1 == "TEMPERATURE" { temperatures++ }
  $1 == "WAKEFULNESS" { wakefulness[$3]++ }
  END { printf "monitor: %d temperatures, wakefulness:", temperatures; for (state in wakefulness) printf " %s %d", state, wakefulness[state]; print "" }
' "$out/monitor.tsv"

section "device"
state end
adb logcat -d -b crash < /dev/null > "$out/crash.txt" 2>&1
shell rm -rf "$remote"

complete=true
for file in "$out"/main.tsv "$out"/memory-*.tsv; do
  if [ -f "$file" ] && ! grep -q $'^END\t' "$file"; then
    echo "error: $(basename "$file") has no END line"
    complete=false
  fi
done
if [ "$measured" -ne "$(wc -l < "$out/memory.txt")" ]; then
  echo "error: $measured of $(wc -l < "$out/memory.txt") peak-memory measurements ran"
  complete=false
fi
section "done"
ls -la "$out"
[ "$complete" = true ]
