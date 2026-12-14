#!/bin/bash

# Rebuilds the app's JNI library (simplex-api.c) for a measured session:
#   - each ReleaseStringUTFChars of a buffer that encode_to_utf8_chars allocated with malloc becomes free(): HotSpot's
#     ReleaseStringUTFChars frees through os::free, which is ::free without Native Memory Tracking and, with it, checks
#     an NMT header that a malloc'd buffer lacks and aborts the JVM ("NMT corruption ... header canary broken");
#   - with "copying", initHS's RTS options without -xn, as the Windows build starts the runtime, so that the core's
#     oldest generation uses the copying collector.
# The rest of the app stays as built.
# Usage: scripts/ci/desktop-memory/measurement-lib.sh <app dir> [copying]

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
src=$(cd "$here/../../../apps/multiplatform/common/src/commonMain/cpp/desktop" && pwd)
res=$(cd "$1/lib/app/resources" && pwd)
copying=${2:-}
patched=$(mktemp --suffix .c)

python3 - "$src/simplex-api.c" "$patched" "$copying" << 'EOF'
import re, sys
s = open(sys.argv[1]).read()
release = re.compile(r"\(\*env\)->ReleaseStringUTFChars\(env,\s*\w+,\s*(_\w+)\);")
n = len(release.findall(s))
assert n == s.count("ReleaseStringUTFChars") and n > 0, "ReleaseStringUTFChars of another form: %d matched" % n
s = release.sub(r"free((void *) \1);", s)
if sys.argv[3] == "copying":
    old = '    int argc = 5;\n    char *argv[] = {"simplex", "+RTS", "-A64m", "-H64m", "-xn", NULL};'
    new = '    int argc = 4;\n    char *argv[] = {"simplex", "+RTS", "-A64m", "-H64m", NULL};'
    assert s.count(old) == 1, "initHS's RTS options differ from the expected ones"
    s = s.replace(old, new)
open(sys.argv[2], "w").write(s)
print("ReleaseStringUTFChars replaced: %d" % n)
EOF
diff "$src/simplex-api.c" "$patched" || true
gcc -shared -fPIC -I "$src/include" -I "$src/include/unix" -o "$res/libapp-lib.so" "$patched" -L "$res" -lsimplex -Wl,-rpath,'$ORIGIN'
if [ "$copying" = copying ] && strings "$res/libapp-lib.so" | grep -qx -- '-xn'; then
  echo "error: -xn is still in libapp-lib.so"
  exit 1
fi
strings "$res/libapp-lib.so" | grep -x -E -- '-A64m|-H64m|-xn|\+RTS'
