#!/bin/bash
set -uo pipefail

system=$1
out=$2
shift 2
mkdir -p "$out"
here=$(cd "$(dirname "$0")" && pwd)
status=0

checks=(
  "libraries/bytestring/cbits/is-valid-utf8.c|read_uint64(ptr + 24)"
  "compiler/GHC/Runtime/Interpreter/Process.hs|\`onException\` unlock i"
  "compiler/GHC/Unit/State.hs|Set.toList \$ Set.fromList \$ nonDetKeysUniqMap"
)

for arg in "$@"; do
  name=${arg%%=*}
  ref=${arg#*=}
  for target in aarch64-android armv7a-android; do
    for compiler in ghc9141 ghc9142; do
      key="$name $target $compiler"
      echo "::group::$key"
      args="{ haskellNix = builtins.getFlake \"$ref\"; system = \"$system\"; target = \"$target\"; compiler = \"$compiler\"; }"
      if dummy=$(nix build --impure --no-link --print-out-paths --expr "import $here/dummy-ghc.nix $args" 2> "$out/err.txt"); then
        prefix=$(basename "$(find "$dummy/bin" -name '*ghc' | head -1)")
        "$dummy/bin/$prefix" --info | grep -o -E '\("(target platform string|Target platform)","[^"]*"\)' | sed "s|^|$key dummy |" | tee -a "$out/dummy.txt"
      else
        tail -30 "$out/err.txt"
        echo "$key dummy error" | tee -a "$out/dummy.txt"
        status=1
      fi
      if src=$(nix build -L --impure --no-link --print-out-paths --expr "import $here/raw-src.nix $args" 2> "$out/err.txt"); then
        for check in "${checks[@]}"; do
          file=${check%%|*}
          pattern=${check#*|}
          echo "$key raw-src $file: $(grep -c -F -- "$pattern" "$src/$file") line(s) with '$pattern'" | tee -a "$out/raw-src.txt"
        done
      else
        tail -60 "$out/err.txt"
        echo "$key raw-src error" | tee -a "$out/raw-src.txt"
        status=1
      fi
      echo "::endgroup::"
    done
  done
done
exit $status
