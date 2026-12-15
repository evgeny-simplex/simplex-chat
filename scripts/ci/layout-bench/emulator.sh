#!/bin/bash

set -euo pipefail

fetch() {
  local zip
  zip=$(mktemp)
  curl -fsSL --retry 3 -o "$zip" "https://dl.google.com/android/repository/$2"
  echo "$3  $zip" | sha256sum -c
  mkdir -p "$1"
  unzip -q "$zip" -d "$1"
  rm "$zip"
}

sdk() {
  local sdk=$1
  fetch "$sdk" emulator-linux_x64-16428233.zip b08fc43d8608d2955f607f1b287beb525041e730086bdca3af152accac3af9c1
  fetch "$sdk" platform-tools_r37.0.1-linux.zip d230f13842f60f782a8645f9c813f8f845bf36089ea7289f28c48f17979313f1
  fetch "$sdk/system-images/android-30/google_apis" sys-img/google_apis/x86_64-30_r16.zip daae27654be74ae83a484daea4db2c0c77b4f4ad661a645bd5f36d96ce03e4d5
  mkdir -p "$sdk/avd/lb.avd"
  printf '%s\n' avd.ini.encoding=UTF-8 "path=$sdk/avd/lb.avd" target=android-30 > "$sdk/avd/lb.ini"
  printf '%s\n' avd.ini.encoding=UTF-8 AvdId=lb abi.type=x86_64 hw.cpu.arch=x86_64 hw.cpu.ncore=4 hw.ramSize=2048 \
    disk.dataPartition.size=6G hw.gpu.enabled=yes hw.gpu.mode=swiftshader_indirect \
    image.sysdir.1=system-images/android-30/google_apis/x86_64/ tag.id=google_apis PlayStore.enabled=false > "$sdk/avd/lb.avd/config.ini"
}

start() {
  local deadline=$((SECONDS + 600))
  echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules
  sudo udevadm control --reload-rules
  sudo udevadm trigger --name-match=kvm
  emulator -accel-check
  nohup emulator -avd lb -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics -gpu swiftshader_indirect \
    -camera-back none -camera-front none -memory 2048 -cores 4 < /dev/null > "$1" 2>&1 &
  until [ "$(adb shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" = 1 ]; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      tail -n 50 "$1"
      return 1
    fi
    sleep 2
  done
  adb shell getprop ro.build.version.sdk
  adb shell getprop ro.product.cpu.abilist
  adb shell getprop ro.dalvik.vm.native.bridge
  adb shell grep -m 1 "'model name'" /proc/cpuinfo
  nproc
  grep -m 1 'model name' /proc/cpuinfo
}

throttle() {
  local percent=$1 pid cg=/sys/fs/cgroup/lb cores tids="" deadline=$((SECONDS + 300)) t
  pid=$(pgrep -f 'qemu-system-x86_64.*-avd lb' | head -n 1)
  cores=$(adb shell nproc | tr -d '\r')
  until [ "$(wc -w <<< "$tids")" -ge "$cores" ] || [ "$SECONDS" -ge "$deadline" ]; do
    tids=$(printf '%s\n' $tids $(sudo grep -l 'kvm_vcpu\|vcpu_run\|kvm_arch_vcpu' /proc/"$pid"/task/*/stack 2> /dev/null | cut -d / -f 5) | sort -n -u)
    sleep 0.2
  done
  if [ "$(wc -w <<< "$tids")" != "$cores" ]; then
    echo "::error::$(wc -w <<< "$tids") vCPU threads found by kernel stack for the guest's $cores processors"
    return 1
  fi
  sudo mkdir -p "$cg"
  echo "+cpu" | sudo tee /sys/fs/cgroup/cgroup.subtree_control > /dev/null
  echo "$pid" | sudo tee "$cg/cgroup.procs" > /dev/null
  for t in $tids; do
    sudo mkdir -p "$cg/vcpu-$t"
    echo threaded | sudo tee "$cg/vcpu-$t/cgroup.type" > /dev/null
  done
  echo "+cpu" | sudo tee "$cg/cgroup.subtree_control" > /dev/null
  for t in $tids; do
    echo "$t" | sudo tee "$cg/vcpu-$t/cgroup.threads" > /dev/null
    echo "1000 $((100000 / percent))" | sudo tee "$cg/vcpu-$t/cpu.max" > /dev/null
    echo "vCPU thread $t: cpu.max $(sudo cat "$cg/vcpu-$t/cpu.max")"
  done
}

throttled() {
  local d
  for d in /sys/fs/cgroup/lb/vcpu-*; do
    echo "$(basename "$d"): $(sudo cat "$d/cpu.stat" | tr '\n' ' ')"
  done
}

case "${1:-}" in
  sdk) sdk "$2" ;;
  start) start "$2" ;;
  throttle) throttle "$2" ;;
  throttled) throttled ;;
  *)
    echo "usage: $0 sdk <sdk dir> | start <log file> | throttle <percent> | throttled"
    exit 1
    ;;
esac
