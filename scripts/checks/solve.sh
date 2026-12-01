#!/usr/bin/env bash
set -uo pipefail

mkdir -p plans
status=0
lib=(--constraint 'simplexmq +client_library' --constraint 'simplex-chat +client_library' lib:simplex-chat)
pg=(--constraint 'simplexmq +client_postgres' --constraint 'simplex-chat +client_postgres')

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

grep -n "allow-newer" cabal.project cabal.project.local && status=1

solve ghc9141-tests -w ghc-9.14.1 --enable-tests
solve ghc9141-postgres-tests -w ghc-9.14.1 --enable-tests "${pg[@]}"
solve ghc9141-client-library -w ghc-9.14.1 "${lib[@]}"

python3 scripts/checks/plans.py plans/*/cache/plan.json | tee plans/summary.txt || status=1
exit $status
