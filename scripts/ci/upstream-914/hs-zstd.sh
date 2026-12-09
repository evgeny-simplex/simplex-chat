#!/bin/bash
set -uo pipefail

src=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
cd "$src"
printf 'packages: .\n' > cabal.project
status=0

exports() {
  local lib
  lib=$(find dist-newstyle -name 'libHSzstd-*.so' | head -1)
  echo "library: $lib"
  nm -D --defined-only "$lib" | awk '{print $3}' | grep -v -E '^zstdzm' | sort > "$out/exports-$1.txt"
  echo "$1: $(wc -l < "$out/exports-$1.txt") exported names besides the Haskell ones, of them $(grep -c -E '^(ZSTD_|ZDICT_|XXH|FSE_|HUF_|HIST_|POOL_|ERR_)' "$out/exports-$1.txt") with the prefixes of zstd" | tee -a "$out/summary.txt"
  head -20 "$out/exports-$1.txt"
}

ghc --version
cabal --version
cabal update

echo "::group::master"
cabal build --enable-shared lib:zstd || status=1
exports master
echo "::endgroup::"

git apply "$here/hs-zstd-hidden.patch"
git diff
rm -rf dist-newstyle

echo "::group::with the patch"
cabal build --enable-shared lib:zstd || status=1
exports fixed
echo "::endgroup::"

echo "::group::tests with the patch"
cabal test --enable-shared --enable-executable-dynamic --test-show-details=direct || status=1
ldd "$(find dist-newstyle -type f -name tests -perm -u+x | head -1)" | grep -E 'libHSzstd|libzstd' || true
echo "::endgroup::"

cat "$out/summary.txt"
exit $status
