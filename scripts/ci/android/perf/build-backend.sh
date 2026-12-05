#!/bin/bash

# Builds the CLI of this branch, and the SMP and XFTP servers of the simplexmq commit that cabal.project pins, for the
# seeded chats of the measurement.
# Usage: scripts/ci/android/perf/build-backend.sh <output .tar.gz>

set -euo pipefail

mkdir -p "$(dirname "$1")"
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"

ghc --version
cabal --version

cat > cabal.project.local << EOF
ignore-project: False
jobs: \$ncpus

package direct-sqlcipher
    flags: +openssl
EOF

cabal build exe:simplex-chat

simplexmq_tag=$(sed -n '/simplex-chat\/simplexmq.git/{n;s/^ *tag: *//p}' cabal.project)
smq=$(mktemp -d)
git -C "$smq" init -q
git -C "$smq" fetch -q --depth 1 https://github.com/simplex-chat/simplexmq.git "$simplexmq_tag"
git -C "$smq" checkout -q FETCH_HEAD
git -C "$smq" submodule update -q --init --recursive
cp cabal.project.local "$smq"
(cd "$smq" && cabal build exe:smp-server exe:xftp-server)

pkg=$(mktemp -d)
cp "$(cabal list-bin exe:simplex-chat)" "$pkg"
for exe in smp-server xftp-server; do
  cp "$(cd "$smq" && cabal list-bin "exe:$exe" | tail -n 1)" "$pkg"
done
ldd "$pkg"/*

tar -C "$pkg" -czf "$out" .
ls -la "$out"
