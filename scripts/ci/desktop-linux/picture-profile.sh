#!/bin/bash

set -euo pipefail

mkdir -p "$1"
out=$(cd "$1" && pwd)
libs=$PWD/apps/multiplatform/common/src/commonMain/cpp/desktop/libs/linux-$(uname -m)
lib=$libs/libsimplex.so
picture=$out/screenshot.png
rounds=${PROFILE_ROUNDS:-20}

python3 -I - "$out/screenshot.ppm" << 'EOF'
import sys
w, h = 5120, 2880
def hash_(x, y):
    z = ((x * 73856093) ^ (y * 19349663))
    return ((z ^ (z >> 13)) * 1274126177) >> 20
rows = []
for y in range(h):
    if y % 360 < 72:
        rows.append(bytes((236, 239, 244)) * w)
        continue
    row = bytearray()
    for x in range(w):
        if y % 24 < 14 and x % 640 < 520 and hash_(x // 3, y // 3) & 3 == 0:
            row += b"\x1e\x20\x24"
        elif (x // 640) % 3 == 1:
            row += b"\xf7\xf8\xfa"
        else:
            row += b"\xff\xff\xff"
    rows.append(bytes(row))
with open(sys.argv[1], "wb") as f:
    f.write(b"P6\n%d %d\n255\n" % (w, h))
    f.writelines(rows)
EOF
convert "$out/screenshot.ppm" "$out/screenshot.png"
python3 -I - "$picture" << 'EOF' | tee "$out/png-filters.txt"
import struct, sys, zlib
data = open(sys.argv[1], "rb").read()
pos, idat, width, height = 8, b"", 0, 0
while pos < len(data):
    n, kind = struct.unpack(">I4s", data[pos:pos + 8])
    body = data[pos + 8:pos + 8 + n]
    if kind == b"IHDR":
        width, height, depth, colour = struct.unpack(">IIBB", body[:10])
        print(f"{width} x {height}, depth {depth}, colour type {colour}, {len(data)} bytes")
    elif kind == b"IDAT":
        idat += body
    pos += 12 + n
raw = zlib.decompress(idat)
stride = len(raw) // height
counts = {}
for y in range(height):
    counts[raw[y * stride]] = counts.get(raw[y * stride], 0) + 1
print("rows by filter type (0 none, 1 sub, 2 up, 3 average, 4 paeth):", dict(sorted(counts.items())))
EOF
harness=$out/picture-profile
report=$out/profile.md

gcc -O2 -o "$harness" scripts/ci/picture-profile.c "$libs"/libHSrts*_thr-*.so -L"$libs" -lsimplex -Wl,-rpath,"$libs"
sudo sysctl -w kernel.perf_event_paranoid=-1 kernel.kptr_restrict=0

phases() {
  echo "| Source | Phase | Median, µs | 90th percentile, µs | Max, µs |"
  echo "|---|---|---|---|---|"
  sed -n 's/^PROFILE //p' "$1"
}

counts() {
  local rounds=$1
  perf stat -x, -e task-clock,context-switches,cpu-migrations,page-faults -o "$out/stat-$rounds.txt" "$harness" "$picture" "$rounds" box > /dev/null
}

per_round() {
  python3 -I - "$out/stat-10.txt" "$out/stat-30.txt" << 'EOF'
import sys
def read(path):
    values = {}
    for line in open(path):
        fields = line.strip().split(",")
        if len(fields) > 2 and fields[0] and fields[0][0].isdigit():
            values[fields[2]] = float(fields[0])
    return values
few, many = read(sys.argv[1]), read(sys.argv[2])
print("| Event | Per open, frame and close |")
print("|---|---|")
for event in many:
    if event in few:
        print(f"| {event} | {(many[event] - few[event]) / 20:.1f} |")
EOF
}

functions="chat_image_open chat_image_next_frame chat_image_close host_start host_guarded wasm2c_image_instantiate w2c_image_0x5Finitialize w2c_image_probe w2c_image_start w2c_image_next sandbox_close wasm2c_image_free"

trace_script() {
  local available=$1 f
  for f in $functions; do
    if grep -qx "uprobe:$lib:$f" "$available"; then
      echo "uprobe:$lib:$f { @start_$f[tid] = nsecs; }"
      echo "uretprobe:$lib:$f /@start_$f[tid]/ { @ns_$f = stats(nsecs - @start_$f[tid]); delete(@start_$f[tid]); }"
    fi
  done
  for f in mmap mprotect munmap madvise futex; do
    echo "tracepoint:syscalls:sys_enter_$f /pid == cpid/ { @start_$f[tid] = nsecs; }"
    echo "tracepoint:syscalls:sys_exit_$f /pid == cpid && @start_$f[tid]/ { @ns_sys_$f = stats(nsecs - @start_$f[tid]); delete(@start_$f[tid]); }"
  done
  echo "tracepoint:exceptions:page_fault_user /pid == cpid/ { @page_faults = count(); }"
}

"$harness" "$picture" "$rounds" > "$out/phases.txt"
{
  echo "### A 5120 x 2880 PNG screenshot written by ImageMagick: its preview, at full size within 4320 x 4320, within 1080 x 1920, and a 1 x 1 PNG, opened, drawn and closed by the core, $rounds rounds"
  echo
  sed 's/^/    /' "$out/png-filters.txt"
  echo
  phases "$out/phases.txt"
} > "$report"

if sudo apt-get install -y "linux-tools-$(uname -r)" linux-tools-common > "$out/apt-perf.log" 2>&1; then
  counts 10
  counts 30
  sudo perf record -F 20000 -o "$out/perf.data" -- "$harness" "$picture" 30 box > /dev/null 2> "$out/perf-record.log"
  {
    echo
    echo "### perf stat, per round within 1080 x 1920"
    echo
    per_round
    echo
    echo "### perf record, CPU time within 1080 x 1920 by library and symbol, 50 rounds with the warm-up, after one prepare"
    echo
    echo '```'
    sudo perf report -i "$out/perf.data" --no-children --sort dso,sym --stdio --percent-limit 0.3 2> /dev/null | grep -v '^#' | grep -v '^$' | head -n 80
    echo '```'
  } >> "$report"
else
  echo "perf is not installable for kernel $(uname -r)" | tee -a "$report"
fi

if sudo apt-get install -y bpftrace > "$out/apt-bpftrace.log" 2>&1; then
  sudo bpftrace -l "uprobe:$lib:*" > "$out/uprobes.txt" 2> /dev/null || true
  trace_script "$out/uprobes.txt" > "$out/phases.bt"
  sudo bpftrace -c "$harness $picture 20 box" "$out/phases.bt" > "$out/bpftrace.txt" 2>&1 || true
  {
    echo
    echo "### bpftrace, wall time of the core's functions and system calls in 40 rounds within 1080 x 1920"
    echo
    echo '```'
    grep -E '^@|count' "$out/bpftrace.txt" | grep -v PROFILE
    echo '```'
  } >> "$report"
else
  echo "bpftrace is not installable" | tee -a "$report"
fi

cat "$report"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  cat "$report" >> "$GITHUB_STEP_SUMMARY"
fi
