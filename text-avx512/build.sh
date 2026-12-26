#!/bin/bash
# usage: text-avx512/build.sh <text commit>
set -euxo pipefail
TEXT_REF=$1
T=$PWD/text-avx512
W=$PWD/w
EXE=
[ "$RUNNER_OS" = Windows ] && EXE=.exe
mkdir -p "$W/out"
cd "$W"

git clone -q https://github.com/haskell/text.git base
git -C base checkout -q "$TEXT_REF"
cp -a base patched
git -C patched apply "$T/avx512-os.patch"
git -C patched diff
cp -a "$T/probe-hs" probe-hs

ghc --version
ghc --info | grep -i '"C compiler'
cabal update

for v in base patched; do
  ghc -O2 -no-hs-main -outputdir "c-$v" -o "out/probe-c-$v$EXE" "$T/probe.c" "$v/cbits/measure_off.c"
  "./out/probe-c-$v$EXE"
  printf 'packages: %s probe-hs\n' "$v" > "cabal.project.$v"
  cabal build -j --project-file="cabal.project.$v" --builddir="dist-$v" exe:probe
  cp "$(cabal list-bin --project-file="cabal.project.$v" --builddir="dist-$v" exe:probe)" "out/probe-hs-$v$EXE"
  "./out/probe-hs-$v$EXE"
done

if [ "$RUNNER_OS" = Linux ]; then
  sudo apt-get update -qq
  sudo apt-get install -y -qq qemu-user-static > /dev/null
  qemu-x86_64-static -version | head -1
  for v in base patched; do
    for p in probe-c probe-hs; do
      echo "== qemu-x86_64-static -cpu Westmere $p-$v"
      rc=0
      qemu-x86_64-static -cpu Westmere "./out/$p-$v" || rc=$?
      echo "exit=$rc"
    done
  done
fi

if [ "$RUNNER_OS" = macOS ]; then
  for v in base patched; do
    cc -O2 -c -o "out/measure_off-$v.o" "$v/cbits/measure_off.c"
    otool -tv "out/measure_off-$v.o" | tail -n +2 > "out/measure_off-$v.txt"
    cp "$(find "c-$v" -name measure_off.o)" "out/measure_off-ghc-$v.o"
  done
  for o in measure_off measure_off-ghc; do
    if cmp "out/$o-base.o" "out/$o-patched.o"; then echo "$o.o: base and patched byte-identical"; else echo "$o.o: base and patched DIFFER"; fi
  done
  diff out/measure_off-base.txt out/measure_off-patched.txt || true
fi

if [ "$RUNNER_OS" = Windows ]; then
  ucrt=$(ls -d "/c/Program Files (x86)/Windows Kits/10/Redist/"10.*/ucrt/DLLs/x64 | tail -1)
  cp "$ucrt"/*.dll out/
  ldd out/probe-hs-patched.exe || true
fi

printf 'packages: patched\ntests: True\n' > cabal.project.tests
cabal build -j --project-file=cabal.project.tests --builddir=dist-tests test:tests
cabal test -j --project-file=cabal.project.tests --builddir=dist-tests --test-show-details=direct test:tests
