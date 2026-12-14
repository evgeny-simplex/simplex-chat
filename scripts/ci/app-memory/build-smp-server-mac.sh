#!/bin/bash

set -euo pipefail

mkdir -p "$(dirname "$1")"
out="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
openssl_dir=$(brew --prefix openssl@3)
ghc --version
cabal --version

simplexmq=$(mktemp -d)/simplexmq
git clone --quiet --filter=blob:none https://github.com/simplex-chat/simplexmq.git "$simplexmq"
git -C "$simplexmq" checkout --quiet "$(awk '/simplexmq.git/ {getline; print $2; exit}' cabal.project)"
git -C "$simplexmq" submodule update --init --quiet
git -C "$simplexmq" log -1 --format='simplexmq %H %s'
cat > "$simplexmq/cabal.project.local" <<EOF
ignore-project: False

package simplexmq
    extra-include-dirs: $openssl_dir/include
    extra-lib-dirs: $openssl_dir/lib
EOF
(cd "$simplexmq" && cabal build -j exe:smp-server)
cp "$(cd "$simplexmq" && cabal list-bin exe:smp-server | tail -n 1)" "$out"
otool -L "$out"
ls -la "$out"
