#!/usr/bin/env bash
# Usage: ts-sizes.sh TARGET CC SIZE STRIP SHARED_EXT [EXTRA_CFLAGS...]
set -eu
target=$1 cc=$2 sizetool=$3 striptool=$4 ext=$5
shift 5
extra=("$@")
work=$PWD/ts-work
mkdir -p "$work/src" "$work/obj"
cd "$work/src"

fetch() {
  name=$1 url=$2
  if [ ! -d "$name" ]; then
    mkdir "$name"
    curl -sSL "$url" | tar -xz -C "$name" --strip-components=1
  fi
}

fetch runtime https://github.com/tree-sitter/tree-sitter/archive/refs/tags/v0.27.2.tar.gz
fetch bash https://github.com/tree-sitter/tree-sitter-bash/archive/refs/tags/v0.25.1.tar.gz
fetch haskell https://github.com/tree-sitter/tree-sitter-haskell/archive/refs/tags/v0.24.1.tar.gz
fetch json https://github.com/tree-sitter/tree-sitter-json/archive/refs/tags/v0.24.8.tar.gz
fetch typescript https://github.com/tree-sitter/tree-sitter-typescript/archive/refs/tags/v0.23.2.tar.gz
fetch javascript https://github.com/tree-sitter/tree-sitter-javascript/archive/refs/tags/v0.25.0.tar.gz
fetch diff https://github.com/tree-sitter-grammars/tree-sitter-diff/archive/refs/tags/v0.2.0.tar.gz
fetch kotlin https://github.com/fwcd/tree-sitter-kotlin/archive/d6af96d2e23ef0a8ff5ab512864378cf08fba311.tar.gz
fetch yaml https://github.com/tree-sitter-grammars/tree-sitter-yaml/archive/refs/tags/v0.7.2.tar.gz
fetch swift https://github.com/alex-pinkus/tree-sitter-swift/archive/82bb3a533e0801fd2bbaa11dc49676e10bf41948.tar.gz

grammar_dir() {
  case $1 in
    typescript) echo typescript/typescript/src ;;
    *) echo "$1/src" ;;
  esac
}

now() { python3 -c 'import time; print(time.time())'; }

compile() {
  opt=$1 out=$2 src=$3
  shift 3
  start=$(now)
  if [ -x /usr/bin/time ] && /usr/bin/time -f '%M' true 2>/dev/null; then
    mem=$( { /usr/bin/time -f '%M' "$cc" -c -std=c11 -fPIC "$opt" -ffunction-sections -fdata-sections "${extra[@]}" "$@" -o "$out" "$src" 2>&1 >/dev/null; } | tail -1)
  else
    "$cc" -c -std=c11 -fPIC "$opt" -ffunction-sections -fdata-sections "${extra[@]}" "$@" -o "$out" "$src"
    mem=-
  fi
  secs=$(echo "$(now) - $start" | bc)
  bytes=$("$sizetool" "$out" | awk 'NR==2 {print $1 + $2}')
  echo "RESULT $target $opt $(basename "$(dirname "$out")")/$(basename "$out") code+data=$bytes seconds=$secs maxrss_kb=$mem"
}

for opt in -Os -O2; do
  o=$work/obj/$opt
  mkdir -p "$o/runtime"
  for f in runtime/lib/src/*.c; do
    case $(basename "$f") in lib.c|wasm_store.c) continue ;; esac
    compile "$opt" "$o/runtime/$(basename "$f" .c).o" "$f" -Iruntime/lib/include -Iruntime/lib/src -D_POSIX_C_SOURCE=200112L -D_DEFAULT_SOURCE
  done
  for g in bash haskell json typescript javascript diff kotlin yaml swift; do
    d=$(grammar_dir "$g")
    mkdir -p "$o/$g"
    compile "$opt" "$o/$g/parser.o" "$d/parser.c" -I"$d"
    for s in "$d"/scanner.c; do
      [ -f "$s" ] && compile "$opt" "$o/$g/scanner.o" "$s" -I"$d"
    done
  done
  if [ "$ext" != none ]; then
    lib=$work/obj/libts$opt.$ext
    case $ext in
      dylib) "$cc" -shared "${extra[@]}" -Wl,-dead_strip -o "$lib" $(find "$o" -name '*.o') ;;
      *) "$cc" -shared "${extra[@]}" -Wl,--gc-sections -o "$lib" $(find "$o" -name '*.o') ;;
    esac
    cp "$lib" "$lib.stripped"
    "$striptool" -S "$lib.stripped" 2>/dev/null || "$striptool" "$lib.stripped"
    gz=$(gzip -9 -c "$lib.stripped" | wc -c)
    echo "LIBRARY $target $opt linked=$(wc -c < "$lib") stripped=$(wc -c < "$lib.stripped") gzip9=$gz"
    rt=$work/obj/librt$opt.$ext
    case $ext in
      dylib) "$cc" -shared "${extra[@]}" -Wl,-dead_strip -o "$rt" "$o"/runtime/*.o ;;
      *) "$cc" -shared "${extra[@]}" -Wl,--gc-sections -o "$rt" "$o"/runtime/*.o ;;
    esac
    "$striptool" -S "$rt" 2>/dev/null || "$striptool" "$rt"
    echo "RUNTIME $target $opt stripped=$(wc -c < "$rt") gzip9=$(gzip -9 -c "$rt" | wc -c)"
  fi
done
"$cc" --version | head -1
