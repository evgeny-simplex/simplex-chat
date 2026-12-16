#!/bin/bash

set -uo pipefail

build() {
  docker exec builder "$@" < /dev/null
}

gen=cbits/media-sandbox/generated
build env SANDBOX_PATCHES='*' cbits/media-sandbox/tools/prepare.sh
ls -la "$gen" | sed 's/^/LAYOUT /'
wc -l "$gen/image-wasm.h" "$gen/image-wasm.c" | sed 's/^/LAYOUT /'
echo "LAYOUT ===== image-wasm.h"
sed 's/^/LAYOUT h /' "$gen/image-wasm.h"
for f in init_instance_import init_globals init_tables init_memories init_elem_instances init_data_instances wasm2c_image_instantiate wasm2c_image_free; do
  echo "LAYOUT ===== $f"
  awk -v name="$f" '$0 ~ "^(static )?(void|bool|u32|u64) " name "\\(" { on = 1 } on { print "LAYOUT c " NR ": " $0 } on && /^}/ { on = 0 }' "$gen/image-wasm.c"
done
echo "LAYOUT ===== file-scope definitions outside functions, without const"
awk '/^[a-zA-Z_].*\) *\{ *$/ { fn = 1 } fn && /^}/ { fn = 0; next } !fn && /^(static |extern |_Thread_local |thread_local )?[a-zA-Z_][a-zA-Z0-9_ ]*[ *]+[a-zA-Z_][a-zA-Z0-9_]*(\[[^]]*\])* *(=.*)?;/ && !/const/ && !/\(/ { print "LAYOUT c " NR ": " $0 }' "$gen/image-wasm.c" | head -n 200
echo "LAYOUT ===== thread-local, drop and segment names"
grep -n -E "_Thread_local|thread_local|__thread|_dropped|data_segment_dropped|elem_segment_dropped|wasm_rt_(data|elem)_drop|DATA_DROP|ELEM_DROP" "$gen/image-wasm.c" | head -n 60 | sed 's/^/LAYOUT c /'
echo "LAYOUT ===== macros"
grep -n -E "^#(define|if|ifdef|ifndef|else|elif|endif)" "$gen/image-wasm.c" | head -n 200 | sed 's/^/LAYOUT c /'
exit 0
