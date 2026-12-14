#!/bin/bash

# Takes a snapshot of the app's memory into <out dir>/<label>:
#   status.txt, smaps_rollup.txt, smaps.txt   the kernel's view of the process
#   residency.json                            resident, swapped and zero page runs of its anonymous mappings (residency.py)
#   threads.txt                               "tid<TAB>name<TAB>syscall", with each thread's stack pointer
#   nmt.txt                                   VM.native_memory detail: NMT categories and the JVM's address ranges
#   heap-info.txt, histogram-all.txt          GC.heap_info, and GC.class_histogram -all, which counts unreachable objects
#                                             too and runs no GC
#   meta.json                                 label, time, pid, VmRSS
# With "inspect", then, each followed by the resident size: malloc_info through gdb (malloc-info.xml); a class histogram
# of live objects and a heap dump of live objects (GC.class_histogram, GC.heap_dump, each a full GC); malloc_trim
# (System.trim_native_heap).
# The JVM's commands go through jcmd of JAVA_HOME, which attaches through the listener that -XX:+StartAttachListener
# starts with the JVM.
# Usage: scripts/ci/desktop-memory/snapshot.sh <pid> <out dir> <label> <observe|inspect|heaptrack>

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
pid=$1
dir=$2/$3
label=$3
mode=$4
jcmd=$JAVA_HOME/bin/jcmd
mkdir -p "$dir"

rss() {
  awk '/^VmRSS/ { print $2 }' "/proc/$pid/status"
}

epoch=$(date +%s.%N)
cat "/proc/$pid/status" > "$dir/status.txt"
cat "/proc/$pid/smaps_rollup" > "$dir/smaps_rollup.txt"
sudo cat "/proc/$pid/smaps" > "$dir/smaps.txt"
sudo python3 "$here/residency.py" "$pid" > "$dir/residency.json"
for task in /proc/"$pid"/task/*; do
  printf '%s\t%s\t%s\n' "${task##*/}" "$(cat "$task/comm" 2> /dev/null)" "$(sudo cat "$task/syscall" 2> /dev/null)"
done > "$dir/threads.txt"
if [ "$mode" != heaptrack ]; then
  "$jcmd" "$pid" VM.native_memory detail > "$dir/nmt.txt" 2>&1 || true
fi
"$jcmd" "$pid" GC.heap_info > "$dir/heap-info.txt" 2>&1 || true
"$jcmd" "$pid" GC.class_histogram -all > "$dir/histogram-all.txt" 2>&1 || true
printf '{"label": "%s", "epoch": %s, "pid": %s, "status_rss": %s}\n' "$label" "$epoch" "$pid" "$(($(awk '/^VmRSS/ { print $2 }' "$dir/status.txt") * 1024))" > "$dir/meta.json"
echo "snapshot $label: VmRSS $(rss) kB, $(wc -l < "$dir/threads.txt") threads"

if [ "$mode" = inspect ]; then
  # gdb runs the calls in the process; the other threads go on running meanwhile, so none waits for a lock held by a stopped one
  timeout 120 sudo gdb -p "$pid" -batch -nx \
    -ex 'set $f = (void *) fopen("'"$dir"'/malloc-info.xml", "w")' \
    -ex 'call (int) malloc_info(0, $f)' \
    -ex 'call (int) fclose($f)' > "$dir/gdb.log" 2>&1 || echo "gdb: status $?"
  echo "after malloc_info: VmRSS $(rss) kB" | tee -a "$dir/after.txt"
  "$jcmd" "$pid" GC.class_histogram > "$dir/histogram-live.txt" 2>&1 || true
  echo "after GC.class_histogram: VmRSS $(rss) kB" | tee -a "$dir/after.txt"
  "$jcmd" "$pid" GC.heap_info > "$dir/heap-info-after-gc.txt" 2>&1 || true
  sudo cat "/proc/$pid/smaps" > "$dir/smaps-after-gc.txt"
  "$jcmd" "$pid" GC.heap_dump -gz=1 "$2/heap-$label.hprof.gz" > "$dir/heap-dump.txt" 2>&1 || true
  echo "after GC.heap_dump: VmRSS $(rss) kB" | tee -a "$dir/after.txt"
  "$jcmd" "$pid" System.trim_native_heap > "$dir/trim.txt" 2>&1 || true
  echo "after System.trim_native_heap: VmRSS $(rss) kB" | tee -a "$dir/after.txt"
  sudo cat "/proc/$pid/smaps" > "$dir/smaps-after-trim.txt"
fi
