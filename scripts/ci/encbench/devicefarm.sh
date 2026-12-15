#!/bin/bash

set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
if [ $# -ne 2 ]; then
  echo "usage: devicefarm.sh <app .apk> <out dir>" >&2
  exit 2
fi
apk=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)
dev=/data/local/tmp/encbench
app=chat.simplex.app

step() {
  local name=$1 begin
  shift
  begin=$(date +%s)
  timeout 240 adb shell "$*" > "$out/$name.tsv" 2>> "$out/log.txt"
  echo "$name: exit $?, $(( $(date +%s) - begin )) s" >> "$out/log.txt"
}

{
  for p in ro.product.model ro.product.board ro.board.platform ro.hardware ro.build.version.release ro.product.cpu.abilist; do
    echo "$p=$(adb shell getprop $p)"
  done
  adb shell uname -a
  adb shell 'for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "${c##*/} $(cat $c/cpufreq/cpuinfo_max_freq) $(cat $c/cpufreq/scaling_governor)"; done'
  adb shell cat /proc/cpuinfo
} > "$out/device.txt" 2>&1

read -r little big < <(adb shell 'for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "${c##*cpu} $(cat $c/cpufreq/cpuinfo_max_freq)"; done' | tr -d '\r' | sort -k2,2n -k1,1n | awk 'NR == 1 { l = $1 } { b = $1 } END { print l, b }')
echo "little cpu $little, big cpu $big" >> "$out/log.txt"

libs=$(mktemp -d)
unzip -o -q "$apk" 'lib/armeabi-v7a/*' -d "$libs" || python3 -m zipfile -e "$apk" "$libs"
ls -la "$libs/lib/armeabi-v7a" > "$out/apk-libs.txt"
adb shell rm -rf $dev
adb shell mkdir -p $dev/lib $dev/db-little $dev/db-big
adb push "$here/encbench" "$here/corebench" $dev/ >> "$out/log.txt"
for lib in "$libs"/lib/armeabi-v7a/*.so; do
  adb push "$lib" $dev/lib/ >> "$out/log.txt"
done
adb shell chmod 755 $dev/encbench $dev/corebench

adb shell monkey -p $app -c android.intent.category.LAUNCHER 1 >> "$out/log.txt" 2>&1
sleep 8
pid=$(adb shell pidof $app | tr -d '\r')
echo "app pid $pid" >> "$out/log.txt"
adb shell cat /proc/"$pid"/limits > "$out/app-limits.txt" 2>&1 || adb shell run-as $app cat /proc/"$pid"/limits > "$out/app-limits.txt" 2>&1
adb shell am force-stop $app

step info $dev/encbench all -1 info mlock check
step little $dev/encbench little "$little" sodium openssl crypton
step big $dev/encbench big "$big" sodium openssl crypton
step little-armcap0 OPENSSL_armcap=0 $dev/encbench little-armcap0 "$little" openssl
step little-armcap1 OPENSSL_armcap=1 $dev/encbench little-armcap1 "$little" openssl
step core-little LD_LIBRARY_PATH=$dev/lib $dev/corebench core-little "$little" $dev/lib $dev/db-little/simplex evp crypton core seal
step core-big LD_LIBRARY_PATH=$dev/lib $dev/corebench core-big "$big" $dev/lib $dev/db-big/simplex evp crypton core seal
step core-little-armcap0 OPENSSL_armcap=0 LD_LIBRARY_PATH=$dev/lib $dev/corebench core-little-armcap0 "$little" $dev/lib $dev/db-little/simplex2 evp
adb shell pkill -f $dev/ >> "$out/log.txt" 2>&1
adb shell rm -rf $dev
rm -rf "$libs"
ls -la "$out" >> "$out/log.txt"
