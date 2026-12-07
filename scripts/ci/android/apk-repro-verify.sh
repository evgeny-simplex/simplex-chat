#!/bin/bash
set -euo pipefail

first=$1
second=$2
work=$3
mkdir -p "$work"

build_tools=$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1)
export PATH="$build_tools:$JAVA_HOME_17_X64/bin:$PATH"
echo "apksigner $(apksigner --version), $build_tools"

keytool -genkeypair -keystore "$work/test.jks" -storepass testpass -keypass testpass -alias test \
  -keyalg RSA -keysize 2048 -validity 10000 -dname CN=test
apksigner sign --ks "$work/test.jks" --ks-pass pass:testpass --key-pass pass:testpass \
  --out "$work/first-signed.apk" "$first"
repro-apk zipalignment "$work/first-signed.apk"

padding=()
if repro-apk zipalignment "$work/first-signed.apk" | grep -q 'files with apksigner padding *: [1-9]'; then
  padding=(--pad-like-apksigner)
fi
repro-apk zipalign --page-size 16 "${padding[@]}" --replace "$second" "$work/second-aligned.apk"
apksigcopier copy "$work/first-signed.apk" "$work/second-aligned.apk" "$work/second-signed.apk"
sha256sum "$work/first-signed.apk" "$work/second-signed.apk"
if cmp -s "$work/first-signed.apk" "$work/second-signed.apk"; then
  echo "as REPRODUCE.md verifies: the second build with the signature of the first is equal to the signed first build"
else
  echo "as REPRODUCE.md verifies: the second build with the signature of the first differs from the signed first build"
fi
if apksigner verify "$work/second-signed.apk"; then
  echo "apksigner: the signature verifies on the second build"
else
  echo "apksigner: the signature does not verify on the second build"
fi

if apksigcopier compare --unsigned "$work/first-signed.apk" "$second"; then
  echo "apksigcopier compare: the signature of the first build verifies on the second build"
else
  echo "apksigcopier compare: the signature of the first build does not verify on the second build"
fi
if apksigcopier compare --unsigned "$work/first-signed.apk" "$work/second-aligned.apk"; then
  echo "apksigcopier compare, realigned as REPRODUCE.md: the signature of the first build verifies on the second build"
else
  echo "apksigcopier compare, realigned as REPRODUCE.md: the signature of the first build does not verify on the second build"
fi

apksigner sign --alignment-preserved --ks "$work/test.jks" --ks-pass pass:testpass --key-pass pass:testpass \
  --out "$work/first-preserved.apk" "$first"
repro-apk zipalignment "$work/first-preserved.apk"
if apksigcopier compare --unsigned "$work/first-preserved.apk" "$second"; then
  echo "apksigcopier compare, first signed with --alignment-preserved: the signature verifies on the second build"
else
  echo "apksigcopier compare, first signed with --alignment-preserved: the signature does not verify on the second build"
fi
apksigcopier copy "$work/first-preserved.apk" "$second" "$work/second-preserved.apk"
if cmp -s "$work/first-preserved.apk" "$work/second-preserved.apk"; then
  echo "first signed with --alignment-preserved: the second build with its signature is equal to it"
else
  echo "first signed with --alignment-preserved: the second build with its signature differs from it"
fi
