#!/bin/bash

# Records the segments, sections and load-time fixups of the binaries of an app's notification service extension:
# the extension executable and the SimpleXChat framework, which contains the core library.
# Usage: scripts/ci/nse-memory/binary.sh <SimpleX.app> <out dir>

set -uo pipefail

app=$1
out=$2
mkdir -p "$out"
nse="$app/PlugIns/SimpleX NSE.appex/SimpleX NSE"
fw="$app/Frameworks/SimpleXChat.framework/SimpleXChat"

for bin in "$nse" "$fw"; do
  name=$(basename "$bin" | tr ' ' '-')
  ls -l "$bin" > "$out/$name.ls.txt"
  size -m -l "$bin" > "$out/$name.size.txt" 2>&1
  otool -l "$bin" > "$out/$name.load-commands.txt" 2>&1
  otool -L "$bin" > "$out/$name.libraries.txt" 2>&1
  xcrun dyld_info -fixups "$bin" > "$out/$name.fixups.txt" 2>&1
  python3 - "$out/$name.fixups.txt" > "$out/$name.fixup-pages.txt" 2>&1 <<'EOF'
import collections, sys
fixups, pages = collections.Counter(), collections.defaultdict(set)
for line in open(sys.argv[1], errors="replace"):
    f = line.split()
    if len(f) >= 4 and f[2].startswith("0x"):
        fixups[f[0], f[1], f[3]] += 1
        pages[f[0]].add(int(f[2], 16) // 16384)
for (seg, sect, kind), n in sorted(fixups.items()):
    print(f"{seg} {sect} {kind}: {n} fixups")
for seg, p in sorted(pages.items()):
    print(f"{seg}: {len(p)} pages with fixups ({len(p) * 16384 / 1048576:.1f} MiB)")
EOF
  echo "== $bin"
  cat "$out/$name.ls.txt"
  grep -E '^Segment|^	Section (__data|__bss|__common|__const|__got|__la_symbol_ptr|__auth_ptr|__auth_got)' "$out/$name.size.txt"
  cat "$out/$name.fixup-pages.txt"
  grep -c LC_DYLD_CHAINED_FIXUPS "$out/$name.load-commands.txt" | sed 's/^/LC_DYLD_CHAINED_FIXUPS: /'
done
exit 0
