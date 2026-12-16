#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
java -version
if [ -n "${VERSION_CODE:-}" ]; then
  sed -i "s/android.version_code=.*/android.version_code=${VERSION_CODE}/" apps/multiplatform/gradle.properties
  grep version_code apps/multiplatform/gradle.properties
fi
started=$SECONDS
(cd apps/multiplatform && ./gradlew --no-daemon --max-workers=1 -Psimplex.assets.dir=../../assets :android:minifyFossReleaseWithR8 :android:minifyGoogleReleaseWithR8)
echo "TIME minify both flavors: $((SECONDS - started)) s"
python3 "$here/report.py" apps/multiplatform/android/build/outputs/mapping/fossRelease/mapping.txt apps/multiplatform/android/build/outputs/mapping/googleRelease/mapping.txt
