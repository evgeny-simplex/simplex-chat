#!/bin/bash

set -euo pipefail

out=$1
mkdir -p "$out"
work=$(mktemp -d)
cd "$work"
curl -fsSL -o ghc-src.tar.xz https://downloads.haskell.org/~ghc/9.14.1/ghc-9.14.1-src.tar.xz
tar xf ghc-src.tar.xz
cd ghc-9.14.1

./configure --disable-large-address-space > "$out/configure.log" 2>&1
grep -n -i 'unrecognized\|large' "$out/configure.log" || echo "no mention of the option in the configure output"

run() {
  name=$1
  shift
  started=$SECONDS
  hadrian/build --flavour=quickest -j "$@" _build/stage1/rts/build/include/ghcautoconf.h > "$out/hadrian-$name.log" 2>&1 || { tail -50 "$out/hadrian-$name.log"; exit 1; }
  echo "== $name ($*), $(((SECONDS - started) / 60)) min:"
  grep -n 'LARGE_ADDRESS_SPACE' _build/stage1/rts/build/include/ghcautoconf.h
  grep -n -i 'large.address' _build/stage1/rts/build/config.log | head -5 || true
  grep -n -i 'large-address\|configuration flags' "$out/hadrian-$name.log" | head -5 || true
  cp _build/stage1/rts/build/include/ghcautoconf.h "$out/ghcautoconf-$name.h"
}

run default
run option '*.rts.cabal.configure.opts += --configure-option=--disable-large-address-space'
