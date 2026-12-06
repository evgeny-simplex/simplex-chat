#!/bin/bash
set -euo pipefail

out=$1
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out/files"

nix path-info --all --json > "$RUNNER_TEMP/paths.json"
jq -r 'to_entries[] | select(.value != null and .value.ultimate == true) | .key' "$RUNNER_TEMP/paths.json" | sort > "$out/files/built-paths.txt"
wc -l "$out/files/built-paths.txt"

while read -r p; do
  if [ -d "$p" ]; then
    find "$p" -type f -print0 | sort -z | xargs -0 -r sha256sum
    find "$p" -type l -printf '%p -> %l\n' | sort
  elif [ -f "$p" ]; then
    sha256sum "$p"
  fi
done < "$out/files/built-paths.txt" > "$out/files/file-hashes.txt"
wc -l "$out/files/file-hashes.txt"

grep '\.a$' "$out/files/file-hashes.txt" | awk '{print $2}' | xargs -r python3 "$here/ar-members.py" > "$out/files/ar-members.txt"
wc -l "$out/files/ar-members.txt"

mkdir -p "$out/files/outputs"
for name in network-lib-network-aarch64-unknown-linux-android-3.2.16.0 unix-time-lib-unix-time-aarch64-unknown-linux-android-0.6.0 hpke-lib-hpke-aarch64-unknown-linux-android-0.4.0; do
  p=$(grep -- "-$name\$" "$out/files/built-paths.txt" | head -1 || true)
  if [ -n "$p" ]; then
    tar -C "$(dirname "$p")" -czf "$out/files/outputs/$name.tar.gz" "$(basename "$p")"
  fi
done
ls -la "$out/files/outputs"

drvs=$(zcat "$out/drvs.json.gz" | jq -r 'keys[]')
for name in network-lib-network-aarch64-unknown-linux-android-3.2.16.0 tls-lib-tls-aarch64-unknown-linux-android-2.6.4; do
  drv=$(echo "$drvs" | grep -- "-$name.drv\$" | head -1)
  outp=$(nix derivation show "$drv" | jq -r '.[].outputs.out.path')
  for tmp in /nix/build-tmp /repro-tmp/build-tmp; do
    echo "::group::rebuild $name in $tmp"
    set +e
    TMPDIR=$tmp nix build -L --rebuild --keep-failed --no-link "$drv^out"
    status=$?
    set -e
    echo "::endgroup::"
    echo "rebuild $name in $tmp: nix exit status $status" | tee -a "$out/files/rebuilds.txt"
    if [ -e "$outp.check" ]; then
      tag=$(basename "$(dirname "$tmp")")
      find "$outp.check" -type f -print0 | sort -z | xargs -0 sha256sum > "$out/files/rebuild-$name-$tag.txt"
      tar -C "$(dirname "$outp")" -czf "$out/files/outputs/$name-check-$tag.tar.gz" "$(basename "$outp").check"
      chmod -R u+w "$outp.check"
      rm -rf "$outp.check"
    fi
  done
done
