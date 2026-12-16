#!/bin/bash

set -euo pipefail

out=$RUNNER_TEMP/google
mkdir -p "$out"

build() {
  scripts/ci/android/install-core.sh ~/core/android-core-arm64-v8a.tar.gz arm64-v8a
  sed -i 's/abiFilters(.*/abiFilters("arm64-v8a")/' apps/multiplatform/android/build.gradle.kts
  grep -n -E 'abiFilters\(|isMinifyEnabled' apps/multiplatform/android/build.gradle.kts
  grep -n 'org.gradle.jvmargs' apps/multiplatform/gradle.properties
  local started=$SECONDS heap=""
  (cd apps/multiplatform && ./gradlew --no-daemon --console=plain -Dorg.gradle.jvmargs="-Xmx4096m -Dfile.encoding=UTF-8" -Psimplex.assets.dir=../../assets :android:bundleGoogleRelease) &
  local gradle=$!
  for _ in $(seq 1 120); do
    heap=$(ps -eo args | grep '[o]rg.gradle.launcher.daemon.bootstrap.GradleDaemon' | grep -o -E -- '-Xmx[0-9]+[mMgG]|-Dfile\.encoding=[^ ]+' | tr '\n' ' ' || true)
    [ -z "$heap" ] || break
    sleep 5
  done
  echo "HEAP the Gradle daemon of bundleGoogleRelease runs with: ${heap:-not seen}"
  wait "$gradle"
  echo "TIME bundleGoogleRelease: $((SECONDS - started)) s"
  local aab
  aab=$(find apps/multiplatform/android/build/outputs/bundle/googleRelease -name '*.aab' | head -n 1)
  ls -l "$aab"
  unzip -p "$aab" BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map | sha256sum
  sha256sum apps/multiplatform/android/build/outputs/mapping/googleRelease/mapping.txt
  curl -fsSL -o "$out/bundletool.jar" https://github.com/google/bundletool/releases/download/1.17.2/bundletool-all-1.17.2.jar
  sha256sum "$out/bundletool.jar"
  keytool -genkeypair -keystore "$out/ci.jks" -storepass cicicici -keypass cicicici -alias ci \
    -keyalg RSA -keysize 2048 -validity 30 -dname CN=ci > /dev/null
  java -jar "$out/bundletool.jar" build-apks --bundle="$aab" --output="$out/app.apks" --mode=universal \
    --ks="$out/ci.jks" --ks-pass=pass:cicicici --ks-key-alias=ci --key-pass=pass:cicicici
  unzip -o "$out/app.apks" universal.apk -d "$out"
  ls -l "$out/universal.apk"
  unzip -l "$out/universal.apk" | grep -E 'classes[0-9]*\.dex|lib/'
  unzip -p "$out/universal.apk" classes.dex | grep -ao '"pg-map-id":"[0-9a-f]*"' | head -n 1
  unzip -p "$out/universal.apk" classes.dex | grep -ao 'com/android/billingclient/api/BillingClient' | head -n 1 || echo "BillingClient keeps no name in the dex"
  grep -E '^com\.android\.billingclient\.api\.(BillingClient|BillingClientImpl|BillingResult) -> ' apps/multiplatform/android/build/outputs/mapping/googleRelease/mapping.txt || true
}

smoke() {
  echo "Play Store on the image: $(adb shell pm list packages com.android.vending | tr -d '\r')"
  echo "Google Play services on the image: $(adb shell pm list packages com.google.android.gms | tr -d '\r')"
  APP_PACKAGE=chat.simplex.app scripts/ci/android/smoke-test.sh "$out/universal.apk" "$out/smoke"
  adb shell dumpsys package chat.simplex.app | grep -E 'versionName|versionCode|flags=' | head -n 5
  echo "::group::Play Billing and badge store lines in logcat"
  grep -n -E 'BillingClient|BillingBroadcast|BadgeStore|billing' "$out/smoke/app.log" | head -n 60 || true
  echo "::endgroup::"
  echo "::group::errors of the app and of Android's runtime in logcat"
  grep -n -E ' [EF] (SIMPLEX|AndroidRuntime|BillingClient) *:' "$out/smoke/app.log" | head -n 60 || true
  echo "::endgroup::"
}

"$1"
