#!/bin/bash
set -euo pipefail

cores=$1
first=$2
out=$3
src=$PWD
mp=$src/apps/multiplatform
rel=$mp/android/build/outputs/apk/foss/release
work=$RUNNER_TEMP/release-path
ks=$work/release.jks
compare_entries=$src/scripts/ci/android/apk-entries-compare.py
mkdir -p "$out" "$work"
exec > >(tee "$out/probe.log") 2>&1

export JAVA_HOME=$JAVA_HOME_17_X64
export PATH="$JAVA_HOME/bin:$PATH"

retry() {
  "$@" || { sleep 300 && "$@"; } || { sleep 600 && "$@"; }
}

sha() {
  python3 -c 'import hashlib, sys; [print(hashlib.sha256(open(p, "rb").read()).hexdigest(), p) for p in sys.argv[1:]]' "$@"
}

release_name() {
  case $1 in
    arm64-v8a) echo simplex.apk ;;
    armeabi-v7a) echo simplex-armv7a.apk ;;
  esac
}

if [ "$(uname)" = Linux ]; then
  sudo locale-gen en_US.UTF-8
fi
uname -sm
touch "$work/case_test" "$work/CASE_TEST"
echo "names for case_test and CASE_TEST: $(ls "$work" | grep -ic '^case_test$')"
rm -f "$work/case_test" "$work/CASE_TEST"
java -version 2>&1 | head -n 1
zip -v | sed -n 2p
echo "sort in en_US.UTF-8: $(printf 'A\nb\nB\na\n_c\n' | LC_ALL=en_US.UTF-8 sort | tr '\n' ' ')"
echo "sort in C: $(printf 'A\nb\nB\na\n_c\n' | LC_ALL=C sort | tr '\n' ' ')"
echo "ANDROID_HOME=$ANDROID_HOME"
git -C "$src" log -1 --format='commit %H'

libs=$mp/common/src/commonMain/cpp/android/libs
for abi in arm64-v8a armeabi-v7a; do
  mkdir -p "$libs/$abi"
  tar -C "$libs/$abi" -xzf "$cores/$abi"/*.tar.gz
done
ls -la "$libs"/*
sha "$libs"/*/libsimplex.so "$first"/*.apk

printf 'compression.level=5\n' > "$mp/local.properties"
keytool -genkeypair -keystore "$ks" -storepass release -keypass release -alias key0 \
  -keyalg RSA -keysize 4096 -validity 10000 -dname CN=release

gradle_release() {
  (
    cd "$mp"
    export TZ=Pacific/Auckland LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
    ./gradlew -Psimplex.assets.dir=../../assets \
      -Pandroid.injected.signing.store.file="$ks" \
      -Pandroid.injected.signing.store.password=release \
      -Pandroid.injected.signing.key.alias=key0 \
      -Pandroid.injected.signing.key.password=release \
      :android:assembleFossRelease
  )
}

started=$SECONDS
(cd "$mp" && retry ./gradlew)
retry gradle_release
echo "release path built in $(((SECONDS - started) / 60)) min"
ls -la "$rel"
echo "--- environment of compress-and-sign-apk.sh under Gradle"
cat "$rel/compress-env.txt"
cp "$rel"/simplex.apk "$rel"/simplex-armv7a.apk "$rel"/*-zipaligned "$rel/compress-env.txt" "$out/"

tools=("$ANDROID_HOME"/build-tools/*/)
bt=${tools[${#tools[@]}-1]}
echo "build tools of compress-and-sign-apk.sh: $bt, apksigner $("$bt/apksigner" --version)"

python3 -m venv "$work/venv"
printf '%s\n' \
  'apksigcopier==1.1.1 --hash=sha256:0834bb7d6f3607bb0994cf8cd2e26b8f0c9d481e13b75872e0fa9cec052e519b' \
  'repro-apk==0.3.0 --hash=sha256:09091a5e6d725d73ad418aa98ec72d0737452d3ce3803b56dd5c270b887fceb9' \
  'click==8.5.0 --hash=sha256:255bc9599cf7748b4b1a446ccc735421bd08a2ae529a8b88597d3de5664ee360' \
  > "$work/requirements.txt"
"$work/venv/bin/pip" install -q --require-hashes --only-binary=:all: -r "$work/requirements.txt"
export PATH="$work/venv/bin:$bt:$PATH"

sign() {
  apksigner sign --ks "$ks" --ks-key-alias key0 --ks-pass pass:release --key-pass pass:release "$@"
}

compare() {
  local abi=$1
  local signed=$out/$(release_name "$abi")
  local zipaligned=$out/android-foss-$abi-release.apk-zipaligned
  local unsigned=$first/simplex-chat-$abi.apk
  local d=$work/compare-$abi
  local pad=''
  mkdir -p "$d"
  echo "=== $abi"
  sha "$unsigned" "$zipaligned" "$signed"
  if cmp -s "$zipaligned" "$unsigned"; then
    echo "$abi: the release path's APK before signing equals build-android.sh's APK"
  else
    echo "$abi: the release path's APK before signing differs from build-android.sh's APK"
    python3 "$compare_entries" "$zipaligned" "$unsigned"
  fi
  echo "--- release path's signed APK against build-android.sh's APK"
  python3 "$compare_entries" "$signed" "$unsigned"
  apksigner verify -v "$signed" | grep -E '^Verif|^Number of signers'
  sign --out "$d/resigned.apk" "$zipaligned"
  if cmp -s "$d/resigned.apk" "$signed"; then
    echo "$abi: signing the APK before signing again gives the release path's APK"
  else
    echo "$abi: signing the APK before signing again gives another APK"
  fi

  repro-apk zipalignment "$signed" > "$d/zipalignment.txt"
  grep 'files with' "$d/zipalignment.txt" || true
  if grep -q 'files with apksigner padding *: [1-9]' "$d/zipalignment.txt"; then
    pad=--pad-like-apksigner
  fi
  repro-apk zipalign --page-size 16 $pad --replace "$unsigned" "$d/aligned.apk"
  apksigcopier copy "$signed" "$d/aligned.apk" "$d/copied.apk"
  if cmp -s "$d/copied.apk" "$signed"; then
    echo "$abi, as docs/REPRODUCE.md verifies ($pad): build-android.sh's APK with the copied signature equals the release path's APK"
  else
    echo "$abi, as docs/REPRODUCE.md verifies ($pad): build-android.sh's APK with the copied signature differs from the release path's APK"
  fi
  if apksigcopier compare --unsigned "$signed" "$unsigned"; then
    echo "$abi, as F-Droid verifies, the signature copied without realignment: verifies"
  else
    echo "$abi, as F-Droid verifies, the signature copied without realignment: does not verify"
  fi

  sign --alignment-preserved --out "$d/preserved.apk" "$zipaligned"
  echo "--- the APK before signing, signed with --alignment-preserved, against build-android.sh's APK"
  python3 "$compare_entries" "$d/preserved.apk" "$unsigned"
  if apksigcopier compare --unsigned "$d/preserved.apk" "$unsigned"; then
    echo "$abi, signed with --alignment-preserved, as F-Droid verifies: verifies"
  else
    echo "$abi, signed with --alignment-preserved, as F-Droid verifies: does not verify"
  fi
  if apksigcopier copy "$d/preserved.apk" "$unsigned" "$d/preserved-copied.apk"; then
    if cmp -s "$d/preserved-copied.apk" "$d/preserved.apk"; then
      echo "$abi, signed with --alignment-preserved: build-android.sh's APK with the copied signature equals it"
    else
      echo "$abi, signed with --alignment-preserved: build-android.sh's APK with the copied signature differs from it"
    fi
  fi
}

direct() {
  local loc=$1
  local d=$work/direct-$loc
  local abi
  mkdir -p "$d"
  for abi in arm64-v8a armeabi-v7a; do
    cp "$first/simplex-chat-$abi.apk" "$d/android-foss-$abi-release.apk"
  done
  env TZ=Pacific/Auckland LANG="$loc" LC_ALL="$loc" "$src/scripts/android/compress-and-sign-apk.sh" 5 "$d" "$ANDROID_HOME" "$ks" release key0 release
  for abi in arm64-v8a armeabi-v7a; do
    if cmp -s "$d/android-foss-$abi-release.apk" "$out/$(release_name "$abi")"; then
      echo "compress-and-sign-apk.sh called directly in $loc, $abi: equal to the release path's APK"
    else
      echo "compress-and-sign-apk.sh called directly in $loc, $abi: differs from the release path's APK"
      python3 "$compare_entries" "$d/android-foss-$abi-release.apk" "$out/$(release_name "$abi")"
    fi
  done
}

for abi in arm64-v8a armeabi-v7a; do
  compare "$abi"
done
direct en_US.UTF-8
direct C
