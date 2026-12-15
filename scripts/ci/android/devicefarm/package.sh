#!/bin/bash

# Makes the test package of run.sh for AWS Device Farm (the APPIUM_PYTHON layout: tests/, requirements.txt, wheelhouse/),
# with the data of android-perf's start measurement: seed.sh's agent database and files, gen-large.py's chat database;
# with a release APK, also that APK as tests/data/release.apk and the measured APK as tests/data/measured.apk, as Device
# Farm's copy of the uploaded APK carries another signature, which the release APK cannot replace keeping the data.
# Usage: scripts/ci/android/devicefarm/package.sh <seed.sh phone dir> <large chat .db> <out .zip> [<release .apk> <measured .apk>]

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
android=$(cd "$here/.." && pwd)
phone=$1
large=$2
zip_out=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
pkg=$(mktemp -d)
mkdir -p "$pkg/tests/data" "$pkg/wheelhouse"
cp "$here/run.sh" "$here/test_run.py" "$android/ui" "$android/screen-tree.py" "$android/prefs.py" \
  "$android/perf/prefs-edit.py" "$android/perf/start-report.py" "$pkg/tests/"
"${ANDROID_NDK_LATEST_HOME:?the NDK of the runner}/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" \
  --target=armv7a-linux-android26 -O2 -Wall -Wextra -static "$here/evict.c" -o "$pkg/tests/evict"
cp "$phone/files_agent.db" "$pkg/tests/data/"
cp "$large" "$pkg/tests/data/files_chat.db"
cp -r "$phone/app_files" "$pkg/tests/data/"
if [ -n "${4:-}" ]; then
  cp "$4" "$pkg/tests/data/release.apk"
  cp "$5" "$pkg/tests/data/measured.apk"
fi
echo "six==1.16.0" > "$pkg/requirements.txt"
pip download --quiet --no-deps --only-binary :all: -d "$pkg/wheelhouse" six==1.16.0
rm -f "$zip_out"
(cd "$pkg" && zip -q -r -X "$zip_out" tests requirements.txt wheelhouse)
rm -rf "$pkg"
ls -la "$zip_out"
unzip -l "$zip_out" | tail -n 25
