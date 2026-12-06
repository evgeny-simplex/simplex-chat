#!/bin/bash

# Usage: scripts/ci/hn-ghc9142/inspect.sh <output dir of compiler.sh> <program prefix> [utf8]
# Prints the target settings, the large address space setting of the RTS headers, the RTS symbols that depend on it,
# the patches of the llc of the settings and, with utf8, the 8-byte loads of bytestring_is_valid_utf8.

set -uo pipefail

out=$1
prefix=$2
ghc=$(cat "$out/ghc.txt")

echo "== ghc --info"
"$ghc/bin/${prefix}ghc" --info > "$out/ghc-info.txt"
grep -E '"(Project version|Target platform|target os|target arch|target word size|LLVM llc command|LLVM opt command|RTS ways)"' "$out/ghc-info.txt"

echo "== target platform string"
find "$ghc/lib" -name settings -type f | while read -r s; do
  echo "$s:"
  grep -n 'target platform string' "$s"
done

echo "== RTS headers"
find "$ghc/lib" -name ghcautoconf.h | while read -r h; do
  echo "$h:"
  grep -n 'LARGE_ADDRESS_SPACE' "$h"
  cp "$h" "$out/"
done
find "$ghc/lib" -name ghcplatform.h | while read -r h; do
  echo "$h:"
  grep -n -E 'HOST_(OS|ARCH)' "$h"
  cp "$h" "$out/"
done

case $(uname) in
  Darwin)
    nm=nm
    sym=_
    ;;
  *)
    llvm=$(nix build --no-link --print-out-paths "$HN_HEAD#legacyPackages.x86_64-linux.llvmPackages_19.llvm^out") || exit 1
    nm=$llvm/bin/llvm-nm
    sym=
    ;;
esac

echo "== RTS symbols"
find "$ghc/lib" -name 'libHSrts-*_thr.a' | while read -r a; do
  echo "$a:"
  "$nm" "$a" 2>/dev/null | grep -E " [TtDdSsBbC] ${sym}(mblock_address_space|osReserveHeapMemory|HEAP_ALLOCED_miss|mblock_cache|mblock_map)\$" | sort -u
done

llc=$(grep -o -E '"LLVM llc command","/nix/store/[^"]*"' "$out/ghc-info.txt" | cut -d'"' -f4)
if [ -n "$llc" ]; then
  echo "== llc"
  deriver=$(nix-store -q --deriver "$(echo "$llc" | cut -d/ -f1-4)")
  echo "$llc, derivation $deriver, patches:"
  nix-store -q --references "$deriver" | grep -E '\.patch$'
fi

if [ "${3:-}" = utf8 ]; then
  echo "== bytestring_is_valid_utf8"
  find "$ghc/lib" -name 'libHSbytestring-*.a' ! -name '*_p.a' | while read -r a; do
    "$llvm/bin/llvm-objdump" -d --disassemble-symbols=bytestring_is_valid_utf8 "$a" > "$out/is-valid-utf8.txt" 2>&1
    echo "$a: $(grep -c -E '^ +[0-9a-f]+:' "$out/is-valid-utf8.txt") instructions, of them ldrd or ldm: $(grep -c -E '\s(ldrd|ldm[a-z]*)\s' "$out/is-valid-utf8.txt")"
  done
fi
exit 0
