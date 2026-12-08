#!/bin/bash
set -uo pipefail

src=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out/include"
printf '#define SIZEOF_UNSIGNED_LONG 4\n#define SIZEOF_UNSIGNED_LONG_LONG 8\n' > "$out/include/MachDeps.h"
: > "$out/include/ghcplatform.h"
cp "$src/cbits/is-valid-utf8.c" "$out/master.c"
cp "$src/cbits/is-valid-utf8.c" "$out/fixed.c"
patch "$out/fixed.c" "$here/bytestring-fix.patch"

cat > "$out/main.c" << 'EOF'
#include <stdint.h>
#include <stdio.h>
#include <string.h>

int bytestring_is_valid_utf8(uint8_t const *const src, size_t const len);

int main(void) {
  static uint8_t buf[128] __attribute__((aligned(16)));
  memset(buf, 'a', sizeof buf);
  for (int k = 0; k < 8; k++) {
    printf("offset %d: valid %d\n", k, bytestring_is_valid_utf8(buf + k, 64));
    fflush(stdout);
  }
  return 0;
}
EOF

clang --version | head -1
arm-linux-gnueabihf-gcc --version | head -1
arm-linux-gnueabihf-gcc -Q --help=target | grep -E '^ +-m(arch|fpu|float-abi|thumb|unaligned-access)[= ]'
qemu-arm --version | head -1

for cc in clang gcc; do
  for version in master fixed; do
    name=$version-$cc
    echo "::group::$name"
    case $cc in
      clang) clang --target=arm-linux-gnueabihf -march=armv7-a -mfloat-abi=hard -O2 -I "$out/include" -c "$out/$version.c" -o "$out/$name.o" ;;
      gcc) arm-linux-gnueabihf-gcc -O2 -I "$out/include" -c "$out/$version.c" -o "$out/$name.o" ;;
    esac
    arm-linux-gnueabihf-gcc -O2 "$out/main.c" "$out/$name.o" -o "$out/$name"
    arm-linux-gnueabihf-objdump -d --no-show-raw-insn "$out/$name.o" > "$out/$name.s"
    grep -E $'\t(ldrd|ldm[a-z]*)\t' "$out/$name.s"
    loads=$(grep -c -E $'\t(ldrd|ldm[a-z]*)\t' "$out/$name.s")
    qemu-arm -L /usr/arm-linux-gnueabihf "$out/$name" > "$out/$name.txt" 2>&1
    code=$?
    cat "$out/$name.txt"
    echo "$name: $loads ldrd/ldm instruction(s), exit code $code, $(grep -c 'valid 1' "$out/$name.txt") of 8 offsets valid" | tee -a "$out/summary.txt"
    echo "::endgroup::"
  done
done
cat "$out/summary.txt"
