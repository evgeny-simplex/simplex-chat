#!/bin/bash
set -euo pipefail

dir=$1
arches="aarch64 armv7a"
ks=$RUNNER_TEMP/test-key.p12

KS_PASS=$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')
echo "::add-mask::$KS_PASS"
export KS_PASS

"$JAVA_HOME/bin/keytool" -genkeypair -keystore "$ks" -storetype PKCS12 -storepass:env KS_PASS -keypass:env KS_PASS \
  -alias key0 -keyalg RSA -keysize 2048 -validity 10000 -dname 'CN=SimpleX Chat identical code folding reproducibility test'
keytool_sha256=$("$JAVA_HOME/bin/keytool" -list -v -keystore "$ks" -storepass:env KS_PASS -alias key0 | sed -n 's/^[[:space:]]*SHA256: //p')
echo "keytool certificate SHA-256: $keytool_sha256"

apksigner=$(find "$ANDROID_HOME/build-tools" -name apksigner | sort -V | tail -n 1)
echo "signing with $apksigner $("$apksigner" --version)"
echo "fingerprint with /usr/bin/apksigner $(/usr/bin/apksigner --version)"

for arch in $arches; do
  apk="$dir/simplex-$arch.apk"
  cp "$dir/simplex-$arch.apk.built" "$apk"
  "$apksigner" sign --ks "$ks" --ks-key-alias key0 --ks-pass env:KS_PASS --key-pass env:KS_PASS --v1-signing-enabled true "$apk"
  rm -f "$apk.idsig"
  "$apksigner" verify -v --print-certs "$apk" | grep -v '^WARNING: META-INF/'
done
rm -f "$ks"

fingerprint=''
for arch in $arches; do
  apk="$dir/simplex-$arch.apk"
  actual=$(/usr/bin/apksigner verify --print-certs "$apk" | grep 'SHA-256' | awk '{print $NF}' | fold -w2 | paste -sd: | tr '[:lower:]' '[:upper:]')
  echo "simplex-$arch.apk signing certificate SHA-256, as check_apk computes it: $actual"
  if [ "$actual" != "$keytool_sha256" ]; then
    echo "::error::simplex-$arch.apk: $actual differs from the keytool fingerprint $keytool_sha256"
    exit 1
  fi
  fingerprint=$actual
done

for arch in $arches; do
  name="simplex-$arch.apk"
  v="$RUNNER_TEMP/verify-$arch"
  mkdir -p "$v"
  cp "$dir/$name" "$v/$name.downloaded"
  cp "$dir/$name.built" "$v/$name.built"
  repro-apk zipalignment "$v/$name.downloaded"
  padding_option=''
  if repro-apk zipalignment "$v/$name.downloaded" | grep -q 'files with apksigner padding *: [1-9]'; then
    padding_option='--pad-like-apksigner'
  fi
  repro-apk zipalign --page-size 16 $padding_option --replace "$v/$name.built" "$v/$name.aligned"
  mv "$v/$name.aligned" "$v/$name.built"
  apksigcopier copy "$v/$name.downloaded" "$v/$name.built" "$v/$name.built-with-downloaded-signature"
  signed_hash=$(sha256sum "$v/$name.downloaded" | awk '{print $1}')
  copied_hash=$(sha256sum "$v/$name.built-with-downloaded-signature" | awk '{print $1}')
  echo "$name: signed $signed_hash, unsigned build with the copied signature $copied_hash"
  if [ "$signed_hash" != "$copied_hash" ]; then
    echo "::error::$name: verify_apk of the reproduce script would fail on the signing alone"
    exit 1
  fi
done

echo "fingerprint=$fingerprint" >> "$GITHUB_OUTPUT"
{
  echo "Signing certificate SHA-256: \`$fingerprint\`"
  echo
  echo '| APK | sha256 |'
  echo '|---|---|'
  for arch in $arches; do
    echo "| simplex-$arch.apk | \`$(sha256sum "$dir/simplex-$arch.apk" | awk '{print $1}')\` |"
  done
} >> "$GITHUB_STEP_SUMMARY"
