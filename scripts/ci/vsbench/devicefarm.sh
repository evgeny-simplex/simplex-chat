#!/bin/bash

set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
out=$(cd "$1" && pwd)
dev=/data/local/tmp/vs
seed=1

step() {
  local name=$1 begin
  shift
  begin=$(date +%s)
  timeout 900 adb shell "$*" > "$out/$name.log" 2>&1
  echo "$name: exit $?, $(( $(date +%s) - begin )) s" >> "$out/log.txt"
}

{
  for p in ro.product.model ro.product.board ro.board.platform ro.hardware ro.build.version.release ro.product.cpu.abilist; do
    echo "$p=$(adb shell getprop $p)"
  done
  adb shell uname -a
  adb shell 'for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "${c##*/} $(cat $c/cpufreq/cpuinfo_max_freq) $(cat $c/cpufreq/scaling_governor)"; done'
  adb shell cat /proc/cpuinfo
  adb shell cat /proc/meminfo
  adb shell dumpsys display | grep -iE 'refresh|fps' | head -n 20
} > "$out/device.txt" 2>&1

read -r little big < <(adb shell 'for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "${c##*cpu} $(cat $c/cpufreq/cpuinfo_max_freq)"; done' |
  tr -d '\r' | sort -k2,2n -k1,1n | awk '{ id[NR] = $1 } END { print id[1] "," id[2], id[NR - 1] "," id[NR] }')
echo "little cpus $little, big cpus $big" >> "$out/log.txt"

adb shell rm -rf $dev
adb shell mkdir -p $dev/out
for f in vsbench lib.l vs.l "$here"/*.so; do
  adb push "$here/$(basename "$f")" $dev/ >> "$out/log.txt" 2>&1
done
adb shell chmod 755 $dev/vsbench
adb shell ls -la $dev >> "$out/log.txt"

for core in little big; do
  cpus=${!core}
  step "pil-$core-time" "cd $dev && ./vsbench pil time out/a13-$core-pil-time $cpus $seed 2000 10000 $dev"
  step "hs-$core-time" "cd $dev && LD_LIBRARY_PATH=$dev ./vsbench hs time out/a13-$core-hs-time $cpus $seed 2000 10000 $dev/libvsstub.so -A4m -kc4k -xn -T"
  step "hsA1m-$core-time" "cd $dev && LD_LIBRARY_PATH=$dev ./vsbench hs time out/a13-$core-hsA1m-time $cpus $seed 2000 10000 $dev/libvsstub.so -A1m -kc4k -xn -T"
  step "hsA256k-$core-time" "cd $dev && LD_LIBRARY_PATH=$dev ./vsbench hs time out/a13-$core-hsA256k-time $cpus $seed 2000 10000 $dev/libvsstub.so -A256k -kc4k -xn -T"
done

adb pull $dev/out "$out/results" >> "$out/log.txt" 2>&1
adb shell rm -rf $dev
ls -la "$out" "$out/results" >> "$out/log.txt"
