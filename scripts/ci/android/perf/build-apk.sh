#!/bin/bash

# Builds the unsigned release APK of one ABI from an app checkout, as scripts/android/build-android.sh prepares a
# released one: native libraries compressed in the APK and extracted at install. With r8, R8 also shrinks and optimizes
# the code, keeping its names.
# Usage: scripts/ci/android/perf/build-apk.sh <app checkout> <core .tar.gz> <arm64-v8a|armeabi-v7a> <off|r8> <output .apk>
# R8 stops at classes that the app's dependencies name but do not ship; the rules AGP writes for them are added and
# the build repeated once.

set -euo pipefail

src=$(cd "$1" && pwd)
core=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
abi=$3
minify=$4
mkdir -p "$(dirname "$5")"
out="$(cd "$(dirname "$5")" && pwd)/$(basename "$5")"
here=$(cd "$(dirname "$0")" && pwd)

(cd "$src" && "$here/../install-core.sh" "$core" "$abi")

app=$src/apps/multiplatform
sed -i 's/${extract_native_libs}/true/' "$app/android/src/main/AndroidManifest.xml"
sed -i 's/jniLibs.useLegacyPackaging =.*/jniLibs.useLegacyPackaging = true/' "$app/android/build.gradle.kts"
case "$minify" in
  off) ;;
  # names are kept so that method traces of both builds read alike; R8 still shrinks, inlines and merges
  r8)
    sed -i 's/isMinifyEnabled = false/isMinifyEnabled = true/' "$app/android/build.gradle.kts"
    printf '\n-dontobfuscate\n' >> "$app/android/proguard-rules.pro"
    ;;
  *)
    echo "error: minify is off or r8, not \"$minify\""
    exit 1
    ;;
esac
grep -nE 'isMinifyEnabled|useLegacyPackaging' "$app/android/build.gradle.kts"
grep -n 'extractNativeLibs' "$app/android/src/main/AndroidManifest.xml"

build() {
  (cd "$app" && ./gradlew --no-daemon --console=plain -Dorg.gradle.jvmargs="-Xmx6g -Dfile.encoding=UTF-8" \
    -Psimplex.assets.dir=../../assets -Pandroid.injected.build.abi="$abi" -Pandroid.injected.testOnly=false :android:assembleFossRelease)
}

# a failed download of a dependency (Maven Central answers 429 to busy runners) is retried once, after a minute
if ! build; then
  missing=$app/android/build/outputs/mapping/fossRelease/missing_rules.txt
  if [ "$minify" = r8 ] && [ -s "$missing" ]; then
    echo "::group::missing_rules.txt added to proguard-rules.pro"
    cat "$missing"
    echo "::endgroup::"
    cat "$missing" >> "$app/android/proguard-rules.pro"
  else
    sleep 60
  fi
  build
fi

# with an injected ABI the APK is under build/intermediates
mapfile -t apks < <(find "$app/android/build" -name '*.apk' -path '*/foss/release/*')
if [ ${#apks[@]} -ne 1 ]; then
  echo "error: ${#apks[@]} APKs, not one: ${apks[*]}"
  exit 1
fi
cp "${apks[0]}" "$out"
unzip -l "$out" | grep -E ' lib/|classes[0-9]*\.dex'
ls -la "$out"
