#!/bin/bash

# Boots the AVD "perf" (install-sdk.sh) without a window, with KVM, waits until Android has booted, and restarts adbd as
# root. Animations keep the system's default scale, as on a phone; the screen stays on and unlocked.
# Usage: scripts/ci/android/perf/emulator.sh start <log dir> <ram MB> <cores>
#        scripts/ci/android/perf/emulator.sh throttle <percent of one host CPU per emulated core>
#                                            limits each of the emulator's vCPU threads to that share in a cgroup with a 10 ms
#                                            period, or the whole emulator when they cannot be told apart
#        scripts/ci/android/perf/emulator.sh reverse <port>...   forwards the emulator's 127.0.0.1:<port> to the runner's
# The emulator keeps running for later steps of the job.

set -euo pipefail

boot_secs=600

wait_boot() {
  local started=$1 deadline=$((SECONDS + boot_secs))
  until [ "$(adb shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" = 1 ]; do
    if ! pgrep -f -- '-avd perf' > /dev/null || [ "$SECONDS" -ge "$deadline" ]; then
      echo "error: Android did not boot in $((SECONDS - started)) s"
      return 1
    fi
    sleep 2
  done
  until adb shell pm path android > /dev/null 2>&1; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "error: no package manager $((SECONDS - started)) s after the start"
      return 1
    fi
    sleep 2
  done
}

start() {
  local log=$1/emulator.log started
  mkdir -p "$1"
  echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules
  sudo udevadm control --reload-rules
  sudo udevadm trigger --name-match=kvm
  emulator -accel-check

  local flags=(-avd perf -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics -gpu swiftshader_indirect -camera-back none -camera-front none -memory "$2" -cores "$3")
  echo "emulator ${flags[*]}"
  started=$SECONDS
  nohup emulator "${flags[@]}" < /dev/null > "$log" 2>&1 &
  wait_boot "$started"
  echo "booted in $((SECONDS - started)) s"

  adb root
  adb wait-for-device
  wait_boot "$started"
  adb shell id
  adb shell svc power stayon true
  adb shell wm dismiss-keyguard
  adb shell settings put global stay_on_while_plugged_in 7
  adb shell getprop | grep -E 'ro.build.version.(sdk|release)|ro.build.type|ro.debuggable|ro.product.cpu.abilist|native.bridge|dalvik.vm.(heap|isa|dex2oat|usejit)|ro.config.low_ram|persist.traced' || true
  adb shell settings get global window_animation_scale || true
  adb shell settings get global animator_duration_scale || true
  adb shell wm size
  adb shell wm density
  adb shell cat /proc/cpuinfo | grep -E '^(processor|model name)' | sort | uniq -c
  adb shell cat /proc/meminfo | head -n 3
  nproc
  grep -m 1 'model name' /proc/cpuinfo
}

# The vCPU threads of qemu run the guest's code; the others draw the screen (swiftshader) and emulate devices. Only the
# vCPU threads are limited, so that drawing keeps the host's speed, as a phone's GPU does its own work.
throttle() {
  local percent=$1 pid cg=/sys/fs/cgroup/perf tids
  pid=$(pgrep -f 'qemu-system-x86_64.*-avd perf' | head -n 1)
  echo "qemu pid $pid, threads by name:"
  ps -L -o comm= -p "$pid" | sort | uniq -c
  tids=$(for t in $(ls "/proc/$pid/task"); do
    if sudo cat "/proc/$pid/task/$t/stack" 2> /dev/null | grep -q 'kvm_vcpu\|vcpu_run\|kvm_arch_vcpu'; then echo "$t"; fi
  done)
  echo "vCPU threads by kernel stack: $(wc -w <<< "$tids")"
  sudo mkdir -p "$cg"
  echo "+cpu" | sudo tee /sys/fs/cgroup/cgroup.subtree_control > /dev/null
  echo "$pid" | sudo tee "$cg/cgroup.procs" > /dev/null
  if [ -z "$tids" ]; then
    # drawing and device emulation are then limited too
    echo "::warning::no vCPU threads among qemu's: the whole emulator is limited to $percent% of a host core per emulated core"
    echo "$((percent * 100 * $(adb shell nproc | tr -d '\r'))) 10000" | sudo tee "$cg/cpu.max"
    return 0
  fi
  # each vCPU thread goes into a threaded child of the process's cgroup with its own quota per 10 ms, so that each
  # emulated core runs at that share of a host core
  local t
  for t in $tids; do
    sudo mkdir -p "$cg/vcpu-$t"
    echo threaded | sudo tee "$cg/vcpu-$t/cgroup.type" > /dev/null
  done
  echo "+cpu" | sudo tee "$cg/cgroup.subtree_control" > /dev/null
  for t in $tids; do
    echo "$t" | sudo tee "$cg/vcpu-$t/cgroup.threads" > /dev/null
    echo "$((percent * 100)) 10000" | sudo tee "$cg/vcpu-$t/cpu.max" > /dev/null
    echo "vCPU thread $t: cpu.max $(sudo cat "$cg/vcpu-$t/cpu.max")"
  done
}

reverse() {
  local port
  for port in "$@"; do
    adb reverse "tcp:$port" "tcp:$port"
  done
  adb reverse --list
}

case "${1:-}" in
  start) start "$2" "$3" "$4" ;;
  throttle) throttle "$2" ;;
  reverse)
    shift
    reverse "$@"
    ;;
  *)
    echo "usage: $0 start <log dir> <ram MB> <cores> | throttle <percent> | reverse <port>..."
    exit 1
    ;;
esac
