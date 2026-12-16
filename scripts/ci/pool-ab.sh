#!/bin/bash

set -uo pipefail

build() {
  docker exec builder "$@" < /dev/null
}

picture=$PWD/tests/fixtures/test.jpg

harness() {
  build cabal build lib:simplex-chat --enable-tests
  build cabal exec --enable-tests -- ghc -no-hs-main -threaded -O2 -optc-O2 -fforce-recomp scripts/ci/picture-profile.c -package simplex-chat -o "picture-profile-$1"
  ls -la "picture-profile-$1" || exit 1
}

build env SANDBOX_PATCHES='*' cbits/media-sandbox/tools/prepare.sh
build cabal build lib:simplex-chat --enable-tests -v2 2>&1 | grep -E -- "-optc|cbits/media-sandbox/(host|module)\.c" | sed 's/^/POOLAB ghc /' | head -n 20
harness pool
printf 'package simplex-chat\n    ghc-options: -optc-DSANDBOX_FRESH -optc-v\n' >> cabal.project.local
touch cbits/media-sandbox/host.c cbits/media-sandbox/module.c
build cabal build lib:simplex-chat --enable-tests -v2 2>&1 | grep -E "cc1 |COLLECT_GCC_OPTIONS|gcc version|Target:" | sed 's/^/POOLAB gcc /' | head -n 40
harness fresh
for round in 1 2 3; do
  for core in pool fresh; do
    "./picture-profile-$core" "$picture" 300 | sed "s/^/POOLAB $core $round /"
  done
done
exit 0
