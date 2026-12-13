#!/bin/bash

# Rebuilds the app's JNI library (simplex-api.c) without -xn in the RTS options of initHS, as the Windows build starts
# the runtime, so that the core's oldest generation uses the copying collector; the rest of the app stays as built.
# Usage: scripts/ci/desktop-memory/copying-lib.sh <app dir>

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
src=$(cd "$here/../../../apps/multiplatform/common/src/commonMain/cpp/desktop" && pwd)
res=$(cd "$1/lib/app/resources" && pwd)
patched=$(mktemp --suffix .c)

python3 - "$src/simplex-api.c" "$patched" << 'EOF'
import sys
s = open(sys.argv[1]).read()
old = '    int argc = 5;\n    char *argv[] = {"simplex", "+RTS", "-A64m", "-H64m", "-xn", NULL};'
new = '    int argc = 4;\n    char *argv[] = {"simplex", "+RTS", "-A64m", "-H64m", NULL};'
assert s.count(old) == 1, "initHS's RTS options differ from the expected ones"
open(sys.argv[2], "w").write(s.replace(old, new))
EOF
diff "$src/simplex-api.c" "$patched" || true
gcc -shared -fPIC -I "$src/include" -I "$src/include/unix" -o "$res/libapp-lib.so" "$patched" -L "$res" -lsimplex -Wl,-rpath,'$ORIGIN'
if strings "$res/libapp-lib.so" | grep -qx -- '-xn'; then
  echo "error: -xn is still in libapp-lib.so"
  exit 1
fi
strings "$res/libapp-lib.so" | grep -x -E -- '-A64m|-H64m|\+RTS'
