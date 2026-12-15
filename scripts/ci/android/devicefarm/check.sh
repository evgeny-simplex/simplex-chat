#!/bin/bash

set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
data_dir=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
package=chat.simplex.app
abi=${ABI:-armeabi-v7a}
db_key=${DB_KEY:?the passphrase of the databases}

log() {
  echo "$(date -u +%H:%M:%S) $*" | tee -a "$out/run.log"
}

fail() {
  log "error: $*"
  exit 1
}

on_phone() {
  adb shell "run-as $package sh -c '$1'" | tr -d '\r'
}

to_phone() {
  adb push "$1" /data/local/tmp/simplex-in > /dev/null || fail "adb push of $1 failed"
  adb shell "cat /data/local/tmp/simplex-in | run-as $package sh -c '$2'"
  adb shell rm -f /data/local/tmp/simplex-in
}

bench_on_phone() {
  local dir
  dir=$(awk '{ print $3 }' <<< "$1")
  on_phone "LD_LIBRARY_PATH=\$PWD/$dir ./dbbench $1" | tee -a "$out/bench.tsv"
}

log "phone: $(adb shell getprop ro.product.model | tr -d '\r'), Android $(adb shell getprop ro.build.version.release | tr -d '\r'), ABIs $(adb shell getprop ro.product.cpu.abilist | tr -d '\r')"
adb shell cat /proc/cpuinfo > "$out/cpuinfo.txt" 2>&1
adb shell dumpsys package "$package" | grep -E 'primaryCpuAbi|versionName|pkgFlags' | tr -d '\r' | tee -a "$out/run.log"
if ! on_phone id | tee -a "$out/run.log" | grep -q 'uid='; then
  log "run-as: no access before the first start; the app is started once"
  adb shell monkey -p "$package" -c android.intent.category.LAUNCHER 1 > /dev/null
  sleep 10
  adb shell am force-stop "$package"
  on_phone id | tee -a "$out/run.log" | grep -q 'uid=' || fail "run-as does not reach the app's data"
fi

on_phone "rm -f files_chat.db* files_agent.db*"
to_phone "$data_dir/files_agent.db" "cat > files_agent.db"
adb shell "cat /sdcard/devicefarm-data/files_chat.db | run-as $package sh -c 'cat > files_chat.db'"
[ "$(on_phone "sha256sum files_chat.db" | cut -c 1-64)" = "$(cut -c 1-64 "$data_dir/files_chat.db.sha256")" ] || fail "files_chat.db differs from the package's SHA-256"
log "databases: $(on_phone "ls -l files_agent.db files_chat.db" | tr '\n' ' ')"

libs=$(mktemp -d)
for name in today asm; do
  lib_apk=$data_dir/release.apk
  [ "$name" = asm ] && lib_apk=$data_dir/release-asm.apk
  unzip -o -q "$lib_apk" "lib/$abi/libsimplex.so" "lib/$abi/libsupport.so" "lib/$abi/libapp-lib.so" -d "$libs/$name" || fail "no core libraries in $lib_apk"
  log "$name libsimplex.so: $(sha256sum "$libs/$name/lib/$abi/libsimplex.so" | cut -c 1-64)"
  to_phone "$libs/$name/lib/$abi/libsimplex.so" "mkdir -p bench/$name && cat > bench/$name/libsimplex.so"
  to_phone "$libs/$name/lib/$abi/libsupport.so" "cat > bench/$name/libsupport.so"
  to_phone "$libs/$name/lib/$abi/libapp-lib.so" "cat > bench/$name/libapp-lib.so"
done
rm -rf "$libs"
log "pr libsimplex.so: $(sha256sum "$data_dir/pr-core/libsimplex.so" | cut -c 1-64)"
to_phone "$data_dir/pr-core/libsimplex.so" "mkdir -p bench/pr && cat > bench/pr/libsimplex.so"
to_phone "$data_dir/pr-core/libsupport.so" "cat > bench/pr/libsupport.so"
on_phone "cp bench/today/libapp-lib.so bench/pr/"
to_phone "$here/dbbench" "cat > dbbench && chmod 700 dbbench"
on_phone "ls -l dbbench bench/*" | tee -a "$out/run.log"

cores=(today asm pr)
for name in "${cores[@]}"; do
  bench_on_phone "check-$name -1 bench/$name info files_chat.db $db_key"
  bench_on_phone "check-$name -1 bench/$name info files_agent.db $db_key"
  bench_on_phone "check-$name -1 bench/$name scan files_chat.db $db_key \"SELECT count(*) FROM chat_items\""
done
grep -q '^error' "$out/bench.tsv" && fail "dbbench did not read the databases with the key"
[ "$(grep -c $'\tinfo\tpage_count=' "$out/bench.tsv")" = $((2 * ${#cores[@]})) ] || fail "dbbench did not read the page counts of both databases with each core"
[ "$(grep -c $'\tscan\t.*\tfirst_value=1000000\t' "$out/bench.tsv")" = ${#cores[@]} ] || fail "dbbench did not count the 1,000,000 chat items with each core"

read -r little big < <(adb shell 'for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "${c##*cpu} $(cat $c/cpufreq/cpuinfo_max_freq)"; done' | tr -d '\r' | sort -k2,2n -k1,1n | awk 'NR == 1 { l = $1 } { b = $1 } END { print l, b }')
log "bench: little cpu $little, big cpu $big"
on_phone "mkdir -p benchtmp"
for name in "${cores[@]}"; do
  for cpu in "$little" "$big"; do
    bench_on_phone "$name-cpu$cpu $cpu bench/$name open files_agent.db $db_key 3"
    bench_on_phone "$name-cpu$cpu $cpu bench/$name synthetic benchtmp $db_key 2048 5"
  done
done
on_phone "rm -rf benchtmp"
grep -q '^error' "$out/bench.tsv" && fail "dbbench failed in key derivation or synthetic reads"
log "done"
