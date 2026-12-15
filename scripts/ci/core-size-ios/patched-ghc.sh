#!/usr/bin/env bash

set -euo pipefail

usage() {
  echo "usage: $0 export <ghc store path> <dir>" >&2
  echo "       $0 import <dir> <ghc derivation>" >&2
  exit 2
}

export_ghc() {
  local ghc=$1 dir=$2
  mkdir -p "$dir"
  nix-store -qR "$ghc" > "$dir/closure"
  grep -E -- '-ghc-[0-9.]+(-[a-z]+)?$' "$dir/closure" > "$dir/paths"
  grep -v -x -F -f "$dir/paths" "$dir/closure" > "$dir/references" || true
  echo "$ghc" > "$dir/ghc"
  nix-store --export $(cat "$dir/paths") > "$dir/ghc.closure"
  cat "$dir/paths"
  ls -la "$dir"
}

import_ghc() {
  local dir=$1 drv=$2 ghc
  if [ -f "$dir/ghc.closure" ] && nix-store -r $(cat "$dir/references") > /dev/null && nix-store --import < "$dir/ghc.closure" > /dev/null; then
    ghc=$(cat "$dir/ghc")
    echo "imported: $ghc" >&2
  else
    echo "building: $drv" >&2
    ghc=$(nix build --no-link --print-out-paths "$drv^out")
  fi
  echo "$ghc"
}

[ $# -ge 1 ] || usage
cmd=$1
shift
case "$cmd" in
  export) [ $# -eq 2 ] || usage; export_ghc "$@" ;;
  import) [ $# -eq 2 ] || usage; import_ghc "$@" ;;
  *) usage ;;
esac
