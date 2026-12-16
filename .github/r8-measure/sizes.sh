#!/bin/bash

set -euo pipefail

out=$RUNNER_TEMP/r8
here=$(cd "$(dirname "$0")" && pwd)
abis=${ABIS:-arm64-v8a armeabi-v7a}
quoted=$(printf '"%s", ' $abis)
quoted=${quoted%, }
mkdir -p "$out/upload"
keytool -genkeypair -keystore "$RUNNER_TEMP/ci.jks" -storepass cicicici -keypass cicicici -alias ci \
  -keyalg RSA -keysize 2048 -validity 30 -dname CN=ci > /dev/null
signing=(-Pandroid.injected.signing.store.file="$RUNNER_TEMP/ci.jks" -Pandroid.injected.signing.store.password=cicicici
  -Pandroid.injected.signing.key.alias=ci -Pandroid.injected.signing.key.password=cicicici)

build() {
  local name=$1 started=$SECONDS abi
  for abi in $abis; do
    (cd "$name" && scripts/ci/android/install-core.sh ~/core/android-core-$abi.tar.gz "$abi")
  done
  sed -i "s/include(.*/include($quoted)/; s/abiFilters(.*/abiFilters($quoted)/" "$name/apps/multiplatform/android/build.gradle.kts"
  grep -n -E 'include\(|abiFilters\(|isMinifyEnabled' "$name/apps/multiplatform/android/build.gradle.kts"
  printf 'compression.level=5\n' > "$name/apps/multiplatform/local.properties"
  (cd "$name/apps/multiplatform" && ./gradlew --no-daemon --console=plain -Psimplex.assets.dir=../../assets "${signing[@]}" :android:assembleFossRelease)
  echo "TIME $name assembleFossRelease, $abis, compression 5: $((SECONDS - started)) s"
  mkdir -p "$out/$name"
  cp "$name"/apps/multiplatform/android/build/outputs/apk/foss/release/simplex*.apk "$out/$name/"
  ls -la "$name"/apps/multiplatform/android/build/outputs/apk/foss/release
}

build master
build branch

echo "::group::sizes"
python3 "$here/report.py" "$out"/master/simplex*.apk "$out"/branch/simplex*.apk
echo "::endgroup::"

mappings=branch/apps/multiplatform/android/build/outputs/mapping/fossRelease
ls -la "$mappings"
python3 "$here/report.py" "$mappings/mapping.txt"
gzip -9nc "$mappings/mapping.txt" > "$out/upload/simplex-android-foss-mapping.txt.gz"
ls -l "$out/upload/simplex-android-foss-mapping.txt.gz"
sha256sum "$out/upload/simplex-android-foss-mapping.txt.gz"
cp "$out/branch/simplex.apk" "$out/upload/"

echo "::group::classes compared by identity, each listed once when not merged"
grep -E '^chat\.simplex\.common\.(model\.CIDirection|views\.chat\.CIInfoTab|views\.helpers\.WallpaperType)(\$[A-Za-z]+)? -> ' "$mappings/mapping.txt" || true
echo "::endgroup::"
echo "::group::names kept"
grep -E '^chat\.simplex\.common\.platform\.CoreKt -> |^chat\.simplex\.app\.(MessagesFetcherWorker|SimplexService\$ServiceStartWorker|SimplexApp|MainActivity) -> |WebRTCInterface -> ' "$mappings/mapping.txt" || true
grep -E ' (chatMigrateInit|chatRecvMsgWait|chatSendCmdRetry|initHS|postMessage)\(.*\) -> ' "$mappings/mapping.txt" || true
echo "::endgroup::"
echo "::group::R8 configuration: rules that keep names"
grep -n -E 'native <methods>|JavascriptInterface|androidx\.work\.(ListenableWorker|Worker)|kotlinx\.serialization|^-keepattributes|^-dontobfuscate|^-keep class \* extends android' "$mappings/configuration.txt" | head -n 80 || true
echo "::endgroup::"

started=$SECONDS
(cd branch/apps/multiplatform && ./gradlew --no-daemon --console=plain -Psimplex.assets.dir=../../assets :android:bundleGoogleRelease)
echo "TIME branch bundleGoogleRelease: $((SECONDS - started)) s"
aab=$(find branch/apps/multiplatform/android/build/outputs/bundle/googleRelease -name '*.aab' | head -n 1)
ls -l "$aab"
unzip -l "$aab" | grep -E 'BUNDLE-METADATA|dex' || true
unzip -p "$aab" BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map | sha256sum
python3 "$here/report.py" branch/apps/multiplatform/android/build/outputs/mapping/googleRelease/mapping.txt
