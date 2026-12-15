#!/bin/bash

# Makes the test package of run.sh for AWS Device Farm (the APPIUM_PYTHON layout: tests/, requirements.txt, wheelhouse/),
# with the data of android-perf's start measurement: seed.sh's agent database and files, gen-large.py's chat database;
# with a release APK, also that APK as tests/data/release.apk; with a non-empty full-delete.txt beside the chat
# database, also that file. With EXTRA_DATA_ZIP, the chat database goes into that zip as devicefarm-data/files_chat.db,
# Device Farm's extra data, which it extracts to the phone's external storage, and the package has its SHA-256 in
# tests/data/files_chat.db.sha256. TARGET is the clang target of evict and dbbench, armv7a-linux-androideabi26 by default;
# with PR_CORE, a core tarball, its libsimplex.so and libsupport.so go into tests/data/pr-core.
# Usage: [EXTRA_DATA_ZIP=<out .zip>] scripts/ci/android/devicefarm/package.sh <seed.sh phone dir> <large chat .db> <out .zip> [<release .apk>]

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
android=$(cd "$here/.." && pwd)
phone=$1
large=$2
zip_out=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
pkg=$(mktemp -d)
mkdir -p "$pkg/tests/data" "$pkg/wheelhouse"
cp "$here/run.sh" "$here/check.sh" "$here/test_run.py" "$android/ui" "$android/screen-tree.py" "$android/prefs.py" \
  "$android/perf/prefs-edit.py" "$android/perf/start-report.py" "$pkg/tests/"
"${ANDROID_NDK_LATEST_HOME:?the NDK of the runner}/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" \
  --target="${TARGET:-armv7a-linux-androideabi26}" -O2 -Wall -Wextra -static "$here/evict.c" -o "$pkg/tests/evict"
"$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" \
  --target="${TARGET:-armv7a-linux-androideabi26}" -O2 -Wall -Wextra -fPIE -pie "$here/dbbench.c" -ldl -o "$pkg/tests/dbbench"
file "$pkg/tests/evict" "$pkg/tests/dbbench"
cp "$phone/files_agent.db" "$pkg/tests/data/"
if [ -n "${EXTRA_DATA_ZIP:-}" ]; then
  extra_out=$(cd "$(dirname "$EXTRA_DATA_ZIP")" && pwd)/$(basename "$EXTRA_DATA_ZIP")
  extra=$(mktemp -d)
  mkdir -p "$extra/devicefarm-data"
  cp "$large" "$extra/devicefarm-data/files_chat.db"
  sha256sum "$large" | cut -c 1-64 > "$pkg/tests/data/files_chat.db.sha256"
  rm -f "$extra_out"
  (cd "$extra" && zip -q -r -X "$extra_out" devicefarm-data)
  rm -rf "$extra"
  ls -la "$extra_out"
else
  cp "$large" "$pkg/tests/data/files_chat.db"
fi
if [ -s "$(dirname "$large")/full-delete.txt" ]; then
  cp "$(dirname "$large")/full-delete.txt" "$pkg/tests/data/"
fi
cp -r "$phone/app_files" "$pkg/tests/data/"
if [ -n "${4:-}" ]; then
  cp "$4" "$pkg/tests/data/release.apk"
fi
if [ -n "${MEASURED_APK:-}" ]; then
  cp "$MEASURED_APK" "$pkg/tests/data/measured.apk"
fi
if [ -n "${ASM_APK:-}" ]; then
  cp "$ASM_APK" "$pkg/tests/data/release-asm.apk"
fi
if [ -n "${PR_CORE:-}" ]; then
  mkdir -p "$pkg/tests/data/pr-core"
  tar -xzf "$PR_CORE" -C "$pkg/tests/data/pr-core" ./libsimplex.so ./libsupport.so
fi
echo "six==1.16.0" > "$pkg/requirements.txt"
pip download --quiet --no-deps --only-binary :all: -d "$pkg/wheelhouse" six==1.16.0
rm -f "$zip_out"
(cd "$pkg" && zip -q -r -X "$zip_out" tests requirements.txt wheelhouse)
rm -rf "$pkg"
ls -la "$zip_out"
unzip -l "$zip_out" | tail -n 25
