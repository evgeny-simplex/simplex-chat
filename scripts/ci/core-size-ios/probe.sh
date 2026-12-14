#!/usr/bin/env bash

set -uo pipefail

ghc=$1
out=$2
here=$(cd "$(dirname "$0")" && pwd)
src="$here/probe"
mkdir -p "$out"

libdir=$("$ghc" --print-libdir)
echo "== $ghc"
"$ghc" --version
echo "libdir: $libdir"
"$ghc" --info | grep -E '"(C compiler command|C compiler flags|target has subsections via symbols|Tables next to code|LLVM clang command)"'
cc=$("$ghc" --info | sed -n 's/.*("C compiler command", *"\([^"]*\)").*/\1/p')
echo "assembler: $cc"
"$cc" --version | head -n 2

run() {
  perl -e 'alarm 120; exec @ARGV' "$@"
}

for variant in ncg svs alt; do
  dir="$out/$variant"
  mkdir -p "$dir"
  opts=()
  if [ "$variant" != ncg ]; then
    topdir=$(bash "$here/ncg-ghc.sh" topdir "$libdir" "$variant" "$out/topdir-$variant")
    opts+=("-B$topdir")
  fi
  echo "== $variant: build"
  "$ghc" -O1 -rtsopts -fforce-recomp -keep-s-files -outputdir "$dir" -i"$src" -o "$dir/probe" \
    ${opts[@]+"${opts[@]}"} "$src/Probe.hs" -optl-Wl,-map,"$dir/probe.map" > "$dir/build.log" 2>&1
  echo "build exit code: $?"
  tail -n 20 "$dir/build.log"
  for o in "$dir"/ProbeLib.o "$dir"/Main.o; do
    [ -f "$o" ] || continue
    echo "== $variant: $(basename "$o")"
    otool -hv "$o" | tail -n 1
    echo "alt-entry symbols: $(nm -m "$o" | grep -c 'alt entry' || true)"
    echo "dsp symbols: $(nm -m "$o" | grep -c '_dsp$' || true)"
    echo "subtractor relocations to dsp symbols: $(xcrun objdump --macho -r "$o" | grep -c 'SUB.*_dsp_' || true)"
  done
  s="$dir/ProbeLib.s"
  if [ -f "$s" ]; then
    echo "== $variant: ProbeLib.s, preventer lines: $(grep -c -- '_dsp$' "$s" || true)"
    grep -n -m 3 -- '- _dsp_' "$s" || true
    grep -n -m 3 '^\.subsections_via_symbols' "$s" || true
  fi
  if [ -f "$s.alt.s" ]; then
    echo "== $variant: rewritten ProbeLib.s, alt_entry lines: $(grep -c 'alt_entry' "$s.alt.s" || true)"
  fi
  if [ -x "$dir/probe" ]; then
    echo "== $variant: run"
    run "$dir/probe" +RTS -A64k -RTS > "$dir/run.txt" 2>&1
    echo "run exit code: $?"
    cat "$dir/run.txt"
    if [ -f "$dir/probe.map" ]; then
      echo "dead-stripped ProbeLib symbols: $(grep -A 100000 '# Dead Stripped Symbols' "$dir/probe.map" | grep -c 'ProbeLib' || true)"
      grep -A 100000 '# Dead Stripped Symbols' "$dir/probe.map" | grep -E 'ProbeLib_(unusedSum|classify)|dsp_' | head -n 20
      echo "kept dsp symbols: $(grep -B 100000 '# Dead Stripped Symbols' "$dir/probe.map" | grep -c '_dsp$' || true)"
      echo "dead dsp symbols: $(grep -A 100000 '# Dead Stripped Symbols' "$dir/probe.map" | grep -c '_dsp$' || true)"
    fi
  fi
  if [ "$variant" != ncg ]; then
    echo "== $variant: link with /usr/bin/clang"
    "$ghc" -O1 -rtsopts -outputdir "$dir" -i"$src" -o "$dir/probe-xcode" ${opts[@]+"${opts[@]}"} "$src/Probe.hs" \
      -pgml /usr/bin/clang -optl-Wl,-map,"$dir/probe-xcode.map" > "$dir/build-xcode.log" 2>&1
    echo "build exit code: $?"
    tail -n 20 "$dir/build-xcode.log"
    if [ -x "$dir/probe-xcode" ]; then
      run "$dir/probe-xcode" +RTS -A64k -RTS > "$dir/run-xcode.txt" 2>&1
      echo "run exit code: $?"
      cat "$dir/run-xcode.txt"
      echo "kept dsp symbols: $(grep -B 100000 '# Dead Stripped Symbols' "$dir/probe-xcode.map" | grep -c '_dsp$' || true)"
      echo "dead dsp symbols: $(grep -A 100000 '# Dead Stripped Symbols' "$dir/probe-xcode.map" | grep -c '_dsp$' || true)"
    fi
  fi
done
rm -rf "$out"/topdir-*
