#!/bin/bash

set -uo pipefail

build() {
  docker exec builder "$@" < /dev/null
}

out=$PWD/arm-copy
mkdir -p "$out"
sudo apt-get install -y imagemagick > "$out/apt.log" 2>&1 || tail -n 20 "$out/apt.log"
convert -size 4032x3024 -seed 1 plasma: -quality 90 "$out/photo.jpg"
convert -size 1600x1200 -seed 2 plasma: -quality 90 "$out/chat-photo.jpg"
ls -la "$out"

build env SANDBOX_PATCHES='*' cbits/media-sandbox/tools/prepare.sh
for variant in worker caller; do
  if [ "$variant" = caller ]; then
    cp scripts/ci/host-caller-copy.c cbits/media-sandbox/host.c
  fi
  build cabal build lib:simplex-chat --enable-tests > "$out/build-$variant.log" 2>&1 || { tail -n 40 "$out/build-$variant.log"; exit 1; }
  build cabal exec --enable-tests -- ghc -no-hs-main -threaded -O2 -optc-O2 scripts/ci/picture-profile.c -package simplex-chat -o "picture-profile-$variant"
  ls -la "picture-profile-$variant"
done
git checkout cbits/media-sandbox/host.c

for round in 1 2 3; do
  for variant in caller worker; do
    for picture in photo chat-photo; do
      "./picture-profile-$variant" "$out/$picture.jpg" 40 full | grep "PROFILE" | sed "s/^/ARMCOPY $round $variant $picture /"
    done
    "./picture-profile-$variant" tests/fixtures/test.jpg 200 preview | grep "PROFILE" | sed "s/^/ARMCOPY $round $variant /"
  done
done
exit 0
