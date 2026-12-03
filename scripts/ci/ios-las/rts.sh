#!/bin/bash

set -uo pipefail

out=$1
here=$(cd "$(dirname "$0")" && pwd)
ghc=$(cat "$out/ghc.txt")

"$ghc/bin/ghc" --info > "$out/ghc-info.txt"
grep -E '"(Project version|Host platform|Target platform|target os|RTS ways|Use LibFFI for adjustors)"' "$out/ghc-info.txt"

rts=$(dirname "$(dirname "$(find "$ghc/lib" -name ghcautoconf.h -path '*/rts-*/include/*' | head -1)")")
echo "rts: $rts"
grep -n 'LARGE_ADDRESS_SPACE' "$rts/include/ghcautoconf.h"
grep -n -E 'HOST_OS|HOST_ARCH' "$rts/include/ghcplatform.h"
cp "$rts/include/ghcautoconf.h" "$rts/include/ghcplatform.h" "$out/"
for a in "$rts"/libHSrts-*_thr.a; do
  echo "$a:"
  nm "$a" 2>/dev/null | grep -E ' [TtDdSsBbC] _(mblock_address_space|HEAP_ALLOCED_miss|mblock_cache|osReserveHeapMemory)$' | sort -u
done

work=$(mktemp -d)
cp "$here/Main.hs" "$work/"
(cd "$work" && "$ghc/bin/ghc" -O0 -threaded -rtsopts Main.hs -o t) || exit 1
t=$work/t

echo "== RTS help lines for -xr"
"$t" +RTS -? 2>&1 | grep -n -A1 -- '-xr' || echo "no -xr in the RTS help"

vm() {
  name=$1
  shift
  "$t" 0 20 "$@" > "$out/run-$name.txt" 2>&1 &
  pid=$!
  sleep 5
  sudo vmmap -w "$pid" > "$out/vmmap-$name.txt" 2>&1
  echo "== $name ($*): VM_ALLOCATE regions of 1 GiB or more"
  grep -E '^VM_ALLOCATE' "$out/vmmap-$name.txt" | grep -E '\[ *[0-9.]+[GT] ' || echo "none"
  kill "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
}

vm default
vm xr1G +RTS -xr1G -RTS

cap() {
  "$t" "$1" 0 +RTS -xr1G -RTS > "$out/cap-$1.txt" 2>&1
  echo "== $1 MiB live with -xr1G: exit $?"
  cat "$out/cap-$1.txt"
}

cap 700
cap 1500
exit 0
