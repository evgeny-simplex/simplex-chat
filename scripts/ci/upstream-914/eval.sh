#!/bin/bash
set -uo pipefail

system=$1
out=$2
shift 2
evalSystem=${EVAL_SYSTEM:-$system}
mkdir -p "$out"
here=$(cd "$(dirname "$0")" && pwd)

for arg in "$@"; do
  name=${arg%%=*}
  ref=${arg#*=}
  echo "::group::$name $ref"
  started=$SECONDS
  nix eval --impure --json --expr "import $here/drvs.nix { haskellNix = builtins.getFlake \"$ref\"; system = \"$system\"; evalSystem = \"$evalSystem\"; }" > "$out/$name.json" 2> "$out/$name.err" || tail -30 "$out/$name.err"
  jq . "$out/$name.json"
  echo "$name evaluated in $((SECONDS - started)) s"
  echo "::endgroup::"
done

python3 "$here/compare.py" "$out" "$@" | tee "$out/summary.txt"
