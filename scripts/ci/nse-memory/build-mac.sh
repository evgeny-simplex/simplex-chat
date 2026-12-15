#!/bin/bash

set -euo pipefail

core=$1
out=$2
variants=" ${3:-} "
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
mkdir -p "$out/lib"
out=$(cd "$out" && pwd)
unzip -o -q "$core" -d "$out/lib"
chmod u+w "$out"/lib/*.a
python3 "$here/sim-platform.py" mac "$out"/lib/*.a
ghc_lib=$(ls "$out"/lib/libHSsimplex-chat-*-ghc*.a)
sources=("${HS_INIT:-$repo/apps/ios/SimpleXChat/hs_init.c}")
if [ -n "${NSE_RTS:-}" ]; then echo "$NSE_RTS" > "$out/nse-rts"; fi
if [ -n "${NSE_SQLITE_CACHE:-}" ]; then echo "$NSE_SQLITE_CACHE" > "$out/nse-sqlite-cache"; fi
order=
if [[ "$variants" == *" static "* ]]; then
  python3 "$here/static-evac.py" "$ghc_lib"
  sources+=("$here/keep-cafs.c")
fi
if [[ "$variants" == *" pinned "* ]]; then
  python3 "$here/pinned-empty.py" "$ghc_lib" 16
fi
if [[ "$variants" == *" order "* ]]; then
  ghc=${ghc_lib##*-ghc}
  order=$here/order-ghc${ghc%.a}.txt
fi

ffi=("$out/lib/libffi.a")
if [ "${HARNESS_FFI:-core}" = system ]; then ffi=(-lffi); fi
echo "libffi: ${ffi[*]}"

exported=(chat_migrate_init_key chat_send_cmd_retry chat_recv_msg_wait chat_close_store chat_reopen_store)
undefined=()
for s in "${exported[@]}"; do undefined+=("-Wl,-u,_$s"); done

xcrun clang -dynamiclib -flto -arch arm64 -mmacosx-version-min=13.0 \
  -install_name @rpath/libsimplexcore.dylib \
  -I "$repo/apps/ios/SimpleXChat" "${sources[@]}" \
  "${undefined[@]}" \
  -Wl,-exported_symbols_list,"$repo/apps/ios/SimpleXChat/exported_symbols.txt" -Wl,-exported_symbol,_keepCAFs \
  -Wl,-exported_symbol,_sqlite3_config -Wl,-exported_symbol,_sqlite3_memory_used -Wl,-exported_symbol,_sqlite3_memory_highwater \
  -Wl,-exported_symbol,_mblocks_allocated -Wl,-exported_symbol,_peak_mblocks_allocated \
  -Wl,-dead_strip ${order:+"-Wl,-order_file,$order"} \
  "$ghc_lib" "${ffi[@]}" "$out/lib/libgmp.a" \
  -liconv -lz -lc++ -lcharset -framework Security -framework CoreFoundation \
  -o "$out/libsimplexcore.dylib"

xcrun clang -O2 -Wall -arch arm64 -mmacosx-version-min=13.0 \
  -L "$out" -lsimplexcore -Wl,-rpath,"$out" \
  -o "$out/nse-harness" "$here/harness.c"

rm -rf "$out/lib"
ls -la "$out"
size -m -l "$out/libsimplexcore.dylib" | grep -E '^Segment|^	Section (__data|__const|__bss|__common)'
otool -l "$out/libsimplexcore.dylib" | grep -c LC_DYLD_CHAINED_FIXUPS | sed 's/^/LC_DYLD_CHAINED_FIXUPS: /'
nm -m "$out/libsimplexcore.dylib" | grep -E '_rtsSupportsKeepCAFs$|_keepCAFs$' || true
