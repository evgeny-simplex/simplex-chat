#!/bin/bash

set -uo pipefail

core=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
out=$(cd "$out" && pwd)

"$here/build-mac.sh" "$core" "$out/core" > "$out/build-core.log" 2>&1 || { cat "$out/build-core.log"; exit 1; }
HARNESS_FFI=system "$here/build-mac.sh" "$core" "$out/system" > "$out/build-system.log" 2>&1 || { cat "$out/build-system.log"; exit 1; }
for h in core system; do
  echo "== $h: libraries"
  otool -L "$out/$h/libsimplexcore.dylib"
  echo "== $h: libffi trampoline paths"
  grep -a -o -E '/[[:alnum:]/._-]*libffi-trampolines\.dylib' "$out/$h/libsimplexcore.dylib" | sort -u
  nm -m "$out/$h/libsimplexcore.dylib" | grep -E ' _ffi_closure_alloc$' || true
done

nix_path=$(grep -a -o -E '/nix/store/[[:alnum:]._-]*/lib/libffi-trampolines\.dylib' "$out/core/libsimplexcore.dylib" | head -1)
ls -la /usr/lib/libffi* 2> /dev/null || echo "no /usr/lib/libffi* files on disk"
cc -O2 -Wall -o "$out/dlopen" "$here/dlopen.c"
echo "== dlopen"
"$out/dlopen" "${nix_path:-/nix/store/none/lib/libffi-trampolines.dylib}" /usr/lib/libffi-trampolines.dylib /usr/lib/libffi.dylib
echo "== dlopen with DYLD_FALLBACK_LIBRARY_PATH=/usr/lib"
DYLD_FALLBACK_LIBRARY_PATH=/usr/lib "$out/dlopen" "${nix_path:-/nix/store/none/lib/libffi-trampolines.dylib}"

setup() {
  local name=$1
  shift
  local data=$out/data-$name
  rm -rf "$data"
  mkdir -p "$data/a" "$data/b"
  local status=0
  "$@" setup "$data/a/simplex_v1" "$data/b/simplex_v1" > "$out/setup-$name.log" 2>&1 || status=$?
  echo "== setup $name: exit status $status"
  grep -E 'SETUP|FAIL|Assertion|REQ ' "$out/setup-$name.log" || tail -n 5 "$out/setup-$name.log"
}

echo "== setup core under lldb"
data=$out/data-lldb
mkdir -p "$data/a" "$data/b"
lldb --batch -o "process handle SIGPIPE -n true -p true -s false" -o run -k "bt 60" -k "quit 1" -- "$out/core/nse-harness" setup "$data/a/simplex_v1" "$data/b/simplex_v1" > "$out/setup-lldb.log" 2>&1
echo "lldb exit status $?"
grep -v -E '^(EVT|CMD|DB) ' "$out/setup-lldb.log" | tail -n 90

setup core "$out/core/nse-harness"
(
  export DYLD_FALLBACK_LIBRARY_PATH=/usr/lib
  setup fallback "$out/core/nse-harness"
)
setup system "$out/system/nse-harness"
