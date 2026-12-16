#!/bin/bash

set -uo pipefail

build() {
  docker exec builder "$@" < /dev/null
}

out=$PWD/arm-profile
mkdir -p "$out"
picture=$PWD/tests/fixtures/test.jpg
harness=$PWD/picture-profile

build env SANDBOX_PATCHES='*' cbits/media-sandbox/tools/prepare.sh
build cabal build lib:simplex-chat --enable-tests
build cabal exec --enable-tests -- ghc -no-hs-main -threaded -O2 -optc-O2 scripts/ci/picture-profile.c -package simplex-chat -o picture-profile
ls -la "$harness" || exit 1
ldd "$harness"

sudo apt-get install -y "linux-tools-$(uname -r)" linux-tools-common bpftrace > "$out/apt.log" 2>&1 || tail -n 20 "$out/apt.log"
sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0

echo "ARMPROF timings, 300 rounds"
"$harness" "$picture" 300 | sed 's/^/ARMPROF /'

for rounds in 100 600; do
  perf stat -x, -e task-clock,context-switches,cpu-migrations,page-faults -o "$out/stat-$rounds.txt" "$harness" "$picture" "$rounds" preview > /dev/null
done
echo "ARMPROF perf stat, preview, 100 and 600 rounds"
cat "$out/stat-100.txt" "$out/stat-600.txt" | sed 's/^/ARMPROF /'
for rounds in 100 600; do
  perf stat -x, -e task-clock,page-faults -o "$out/tiny-$rounds.txt" "$harness" "$picture" "$rounds" tiny > /dev/null
done
echo "ARMPROF perf stat, 1 x 1 PNG, 100 and 600 rounds"
cat "$out/tiny-100.txt" "$out/tiny-600.txt" | sed 's/^/ARMPROF /'

perf record -F 4000 --call-graph dwarf,16384 -o "$out/perf.data" -- "$harness" "$picture" 600 preview > /dev/null 2> "$out/perf-record.log"
echo "ARMPROF perf report, self, preview"
perf report -i "$out/perf.data" --no-children --sort dso,sym --stdio --percent-limit 0.5 2> /dev/null | grep -v '^#' | grep -v '^$' | head -n 50 | sed 's/^/ARMPROF /'
echo "ARMPROF perf report, inclusive, preview"
perf report -i "$out/perf.data" --children --sort sym --stdio --percent-limit 2 -g none 2> /dev/null | grep -v '^#' | grep -v '^$' | head -n 60 | sed 's/^/ARMPROF /'

bpftrace -l "uprobe:$harness:*" > "$out/uprobes.txt" 2> /dev/null
functions="chat_image_open chat_image_next_frame chat_image_close host_start host_guarded allocate_memory free_memory wasm2c_image_instantiate w2c_image_0x5Finitialize w2c_image_probe w2c_image_start w2c_image_next sandbox_close wasm2c_image_free"
{
  for f in $functions; do
    if grep -qx "uprobe:$harness:$f" "$out/uprobes.txt"; then
      echo "uprobe:$harness:$f { @start_$f[tid] = nsecs; }"
      echo "uretprobe:$harness:$f /@start_$f[tid]/ { @ns_$f = stats(nsecs - @start_$f[tid]); delete(@start_$f[tid]); }"
    else
      echo "// no symbol $f" >&2
    fi
  done
  for f in mmap mprotect munmap madvise futex; do
    echo "tracepoint:syscalls:sys_enter_$f /pid == cpid/ { @start_$f[tid] = nsecs; }"
    echo "tracepoint:syscalls:sys_exit_$f /pid == cpid && @start_$f[tid]/ { @ns_sys_$f = stats(nsecs - @start_$f[tid]); delete(@start_$f[tid]); }"
  done
  echo "software:page-faults:1 /pid == cpid/ { @page_faults = count(); }"
} > "$out/phases.bt"
for which in preview tiny; do
  echo "ARMPROF bpftrace, 1000 rounds of $which"
  sudo bpftrace -c "$harness $picture 1000 $which" "$out/phases.bt" 2>&1 | grep -E '^@|no symbol' | sed 's/^/ARMPROF /'
done
exit 0
