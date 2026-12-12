#!/bin/bash

set -euo pipefail

apks=$(cd "$1" && pwd)
zipalign=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -n 1)/zipalign
tmp=$(mktemp -d)

echo "| APK | bytes | dex files | dex bytes | dex bytes compressed | repacked as released, bytes | dex SHA-256 |"
echo "|---|---|---|---|---|---|---|"
for apk in "$apks"/*.apk; do
  name=$(basename "$apk" .apk)
  read -r count raw packed < <(unzip -lv "$apk" | awk '$NF ~ /^classes[0-9]*\.dex$/ { n++; raw += $1; packed += $3 } END { print n + 0, raw + 0, packed + 0 }')
  dex_sha=$(for d in $(unzip -Z1 "$apk" | grep -E '^classes[0-9]*\.dex$' | sort -V); do unzip -p "$apk" "$d"; done | sha256sum | cut -c 1-16)
  rm -rf "$tmp/unpacked" "$tmp/repacked.apk"
  unzip -oqd "$tmp/unpacked" "$apk"
  find "$tmp/unpacked" -type f -exec chmod 644 {} +
  find "$tmp/unpacked" -type d -exec chmod 755 {} +
  find "$tmp/unpacked" -exec touch -h -d '@1764547200' {} +
  (
    cd "$tmp/unpacked"
    find . -type f -print0 | sort -z | xargs -0 zip -X -rq5 "$tmp/repacked.apk"
    find res resources.arsc -type f -print0 | sort -z | xargs -0 zip -X -rq0 "$tmp/repacked.apk"
  )
  "$zipalign" -p -f 4 "$tmp/repacked.apk" "$tmp/aligned.apk"
  echo "| $name | $(stat -c %s "$apk") | $count | $raw | $packed | $(stat -c %s "$tmp/aligned.apk") | $dex_sha |"
done
rm -rf "$tmp"
