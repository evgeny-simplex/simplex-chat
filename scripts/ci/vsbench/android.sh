#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
pil21=$(cd "$1" && pwd)
mkdir -p "$3"
out=$(cd "$3" && pwd)
ndk=${ANDROID_NDK_LATEST_HOME:?the NDK of the runner}
bin=$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin
cc=("$bin/clang" --target=armv7a-linux-androideabi26)
triple=armv7a-unknown-linux-androideabi26
"${cc[@]}" --version | head -n 1
opt --version | head -n 2

host=$(mktemp -d)/pil21
git -C "$pil21" worktree add --detach "$host"
make -C "$host/src" ../lib/sysdefs ../bin/picolisp
make -C "$pil21/src" base32.so.ll PIL="$host/pil"
(
  cd "$pil21/src"
  opt -O2 -mtriple=$triple -o base.so.bc base32.so.ll
  "${cc[@]}" -O3 -w -c -fPIC -emit-llvm -D_OS='"Linux"' -D_CPU='"armv7l"' -o lib.so.bc lib.so.c
  llvm-link -o picolisp.so.bc base.so.bc lib.so.bc
  llc -mtriple=$triple -relocation-model=pic -filetype=obj -o picolisp.so.o picolisp.so.bc
  "${cc[@]}" -shared -o "$out/picolisp.so" picolisp.so.o -lm -ldl
)
"${cc[@]}" -O2 -Wall -fPIE -pie "$here/vsbench.c" -ldl -o "$out/vsbench"
cp "$pil21/lib.l" "$here/vs.l" "$out/"

core=$(mktemp -d)
tar -xzf "$2" -C "$core"
cp "$core"/*.so "$out/"
"${cc[@]}" -shared -fPIC "$here/stub.c" -L"$out" -lsimplex -o "$out/libvsstub.so"
file "$out"/*
echo "libvsstub.so needed:"
llvm-readelf -d "$out/libvsstub.so" | grep -E 'NEEDED'
echo "picolisp.so undefined:"
llvm-nm -D --undefined-only "$out/picolisp.so"
echo "libsimplex.so needed:"
llvm-readelf -d "$out/libsimplex.so" | grep -E 'NEEDED|SONAME'
echo "libsimplex.so exports:"
llvm-nm -D --defined-only "$out/libsimplex.so" | grep -E ' (chat_vs_|hs_init_with_rtsopts)'
[ "$(llvm-nm -D --defined-only "$out/libsimplex.so" | grep -cE ' T chat_vs_(new|apply|emit|nop|stats|gc)$')" = 6 ]
