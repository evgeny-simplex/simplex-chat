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

list_bin() {
  local name=$1
  shift
  echo "::group::$name: cabal list-bin $*"
  echo "== $name: cabal list-bin $*" >> plans/list-bin.log
  if ! cabal list-bin --builddir="plans/$name" "$@" 2>&1 | tee -a plans/list-bin.log; then
    echo "::error::$name: cabal list-bin failed"
    status=1
  fi
  echo "::endgroup::"
}

solve ghc963-tests -w ghc-9.6.3 --enable-tests
solve ghc963-standard -w ghc-9.6.3
solve ghc963-postgres-tests -w ghc-9.6.3 --enable-tests "${pg[@]}"
solve ghc963-postgres -w ghc-9.6.3 "${pg[@]}"
solve ghc963-client-library -w ghc-9.6.3 "${lib[@]}"

list_bin ghc963-tests -w ghc-9.6.3 --enable-tests simplex-chat-test
list_bin ghc963-standard -w ghc-9.6.3 simplex-chat-test
list_bin ghc963-postgres-tests -w ghc-9.6.3 --enable-tests "${pg[@]}" simplex-chat-test
list_bin ghc963-postgres -w ghc-9.6.3 "${pg[@]}" simplex-chat-test

python3 scripts/checks/compare-plans.py plans/ghc963-tests/cache/plan.json plans/ghc963-standard/cache/plan.json | tee plans/summary.txt || status=1
python3 scripts/checks/compare-plans.py plans/ghc963-postgres-tests/cache/plan.json plans/ghc963-postgres/cache/plan.json | tee -a plans/summary.txt || status=1
python3 scripts/checks/plans.py plans/*/cache/plan.json | tee -a plans/summary.txt || status=1
exit $status
