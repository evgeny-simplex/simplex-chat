#!/usr/bin/env bash
set -uo pipefail

mkdir -p plans
status=0
lib=(--constraint 'simplexmq +client_library' --constraint 'simplex-chat +client_library' lib:simplex-chat)

solve() {
  local name=$1
  shift
  echo "::group::$name: cabal build --dry-run $*"
  if ! cabal build --dry-run --builddir="plans/$name" "$@" 2>&1 | tee "plans/$name.log"; then
    echo "::error::$name: no build plan"
    status=1
  fi
  echo "::endgroup::"
}

solve ghc963-tests -w ghc-9.6.3 --enable-tests
solve ghc963-client-library -w ghc-9.6.3 "${lib[@]}"
solve ghc9141-client-library -w ghc-9.14.1 --allow-newer=android-support:base,simplex-chat:filepath "${lib[@]}"
solve ghc9141-standard -w ghc-9.14.1 --allow-newer=android-support:base,simplex-chat:filepath

python3 scripts/checks/plans.py plans/*/cache/plan.json | tee plans/summary.txt || status=1
exit $status
