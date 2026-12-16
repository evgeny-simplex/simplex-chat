#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
folder=.
code=$(sed -n 's/^android.version_code=//p' apps/multiplatform/gradle.properties)
mappings=apps/multiplatform/android/build/outputs/mapping/fossRelease

echo "== the release step of build.yml for F-Droid's arm64-v8a APK, version code $((code + 1))"
(
  cd apps/multiplatform
  code=$(($(sed -n 's/^android.version_code=//p' gradle.properties) + 1))
  sed -i "s/^android.version_code=.*/android.version_code=$code/" gradle.properties
  ./gradlew --no-daemon --max-workers=1 -Psimplex.assets.dir=../../assets :android:minifyFossReleaseWithR8
)
python3 "$here/report.py" "$mappings/mapping.txt"
git checkout -- apps/multiplatform

fdroid() {
  local android_arch=$1 vercode=$2
  echo "== build-android.sh's changes for $android_arch, version code $vercode"
  sed -i.bak 's/${extract_native_libs}/true/' "$folder/apps/multiplatform/android/src/main/AndroidManifest.xml"
  sed -i.bak 's/jniLibs.useLegacyPackaging =.*/jniLibs.useLegacyPackaging = true/' "$folder/apps/multiplatform/android/build.gradle.kts"
  sed -i.bak '/android {/a lint {abortOnError = false}' "$folder/apps/multiplatform/android/build.gradle.kts"
  sed -i.bak '/^tasks {/Q' "$folder/apps/multiplatform/android/build.gradle.kts"
  sed -i.bak "s/android.version_code=.*/android.version_code=${vercode}/" "$folder/apps/multiplatform/gradle.properties"
  sed -i.bak "s/include(.*/include(\"${android_arch}\")/" "$folder/apps/multiplatform/android/build.gradle.kts"
  git diff --stat
  (cd apps/multiplatform && ./gradlew --no-daemon --max-workers=1 -Psimplex.assets.dir=../../assets clean :android:minifyFossReleaseWithR8)
  python3 "$here/report.py" "$mappings/mapping.txt"
  git checkout -- apps/multiplatform
  find apps/multiplatform -name '*.bak' -delete
}

fdroid arm64-v8a $((code + 1))
fdroid armeabi-v7a "$code"
