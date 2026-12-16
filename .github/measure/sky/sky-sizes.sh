#!/usr/bin/env bash
set -eu
cd .github/measure/sky
ghc --version
cabal --version
version=0.16.1
mkdir -p gen/Skylighting/Syntax
curl -sSL "https://hackage.haskell.org/package/skylighting-$version/skylighting-$version.tar.gz" | tar -xz
modules=$(sed -n 's/^ *Skylighting\.Syntax\.\([A-Za-z]*\)$/\1/p' sky-measure.cabal)
for m in $modules; do
  cp "skylighting-$version/src/Skylighting/Syntax/$m.hs" gen/Skylighting/Syntax/
  echo "LITERAL $m $(sed -n 's/.*unsafePackLenLiteral \([0-9]*\).*/\1/p' "gen/Skylighting/Syntax/$m.hs")"
done
echo "LITERALS all $(cat skylighting-$version/src/Skylighting/Syntax/*.hs | sed -n 's/.*unsafePackLenLiteral \([0-9]*\).*/\1/p' | awk '{s += $1} END {print s}')"
rm -rf "skylighting-$version"
cabal update
for exe in sky-base sky-nine sky-all; do
  start=$(date +%s)
  cabal build -j "exe:$exe"
  echo "BUILD $exe seconds=$(($(date +%s) - start))"
done
for exe in sky-base sky-nine sky-all; do
  bin=$(cabal list-bin "exe:$exe")
  cp "$bin" "$exe.stripped"
  strip "$exe.stripped"
  echo "BINARY $exe code+data=$(size "$bin" | awk 'NR==2 {print $1 + $2}') stripped=$(wc -c < "$exe.stripped") gzip9=$(gzip -9 -c "$exe.stripped" | wc -c)"
  python3 linkmap.py "$exe" "$exe.map"
  "$bin"
done
store=$(cabal path --store-dir 2>/dev/null || echo "$HOME/.local/state/cabal/store")
find "$store" -name 'libHS*.so' | sort | while read -r lib; do
  cp "$lib" lib.stripped
  strip lib.stripped
  echo "SHARED $(basename "$lib") size=$(wc -c < "$lib") stripped=$(wc -c < lib.stripped) gzip9=$(gzip -9 -c lib.stripped | wc -c)"
done
find "$store" -name 'libHS*.a' | sort | while read -r lib; do
  echo "STATIC $(basename "$lib") size=$(wc -c < "$lib")"
done
