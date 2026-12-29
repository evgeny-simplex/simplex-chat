#!/bin/bash

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$3"
out=$(cd "$3" && pwd)
work=$out/package-work
rm -rf "$work" "$out/picture-experiment-tests.zip"
mkdir -p "$work/package"
cp "$1" "$work/package/picture-experiment-app.apk"
cp "$2" "$work/package/picture-experiment-tests.apk"
cp "$here/session.sh" "$here/power.cfg" "$work/package/"
echo '{"name": "picture-experiment", "version": "1.0.0"}' > "$work/package/package.json"
tar -C "$work" -czf "$work/picture-experiment-1.0.0.tgz" package
(cd "$work" && zip -q -0 "$out/picture-experiment-tests.zip" picture-experiment-1.0.0.tgz)
rm -rf "$work"
cp "$1" "$out/picture-experiment-app.apk"
cp "$here/testspec.yml" "$out/testspec.yml"
(cd "$out" && sha256sum picture-experiment-app.apk picture-experiment-tests.zip testspec.yml > sha256.txt)
ls -la "$out"
cat "$out/sha256.txt"
