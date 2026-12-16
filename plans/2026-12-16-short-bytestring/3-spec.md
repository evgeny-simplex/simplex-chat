# Unpinned IDs in the chat core: specification

References are to master 676efa9. The types, instances and their laws are in the simplexmq plan (1-people.md, link at its top), 3-spec.md §1.

## 4. Protocol and API

- The apps' API is unchanged (R1): `agentConnId`, `agentSndFileId` and `agentRcvFileId` are encoded by `StrEncoding` of `ShortByteString`, whose output equals that of `ByteString`.
- Commands that take agent IDs, such as `/_ntf conn messages`, parse them with the same instances.

## 5. Database

No migration. `ToField` and `FromField` of `AgentConnId`, `AgentSndFileId` and `AgentRcvFileId` (Types.hs:1733–1785) keep their definitions and write the same bytes through the `ShortByteString` instances of simplexmq.

## 6. Changes by module

| Module | Change |
|---|---|
| cabal.project, scripts/nix/sha256map.nix | simplexmq at the commit of its step 3 (simplexmq plan, §8) |
| Types.hs:1742 | `strP = AgentConnId <$> (strP <|> pure SB.empty)` |
| modules that apply a `ByteString` function to an agent ID | `SB.fromShort` at that call, found by the compiler |
| tests | agent IDs built from `ByteString` values: `SB.toShort` |

## 7. Tests

| Rule | Test |
|---|---|
| R1 | the whole core suite, reduced build with `/`, SQLite and PostgreSQL jobs: the recorded app fixtures (tests/fixtures/api) and the API docs are unchanged, so the step "Check generated files" passes |
| R1 | `/Mobile API Tests/` and `/JSON Tests/` |
| R2 | review: agent IDs are converted only at calls that require `ByteString` |
| R3 | the memory harness below, on master and on the final commit |

### Memory harness

The harness of the fork branch ep/core-memory (scripts/ci/core-memory: two CLIs and an SMP server, the measured CLI driven over its WebSocket API, `/proc` and the RTS eventlog read at marks), with these settings:

| Setting | Value |
|---|---|
| runner | ubuntu-24.04, x86-64, fork |
| CLI | `exe:simplex-chat` built from the measured commit with `--ghc-options=-O1`, which unpacks small strict fields as `-O2` does |
| SMP server | the smp-server of the simplexmq release v7.1.0, one for both runs |
| profile | 300 contacts of one peer, unencrypted databases, one snapshot for every run |
| RTS options | `-N1 -A256k -kc4k -H512k -F0.5 -Fd0.3 -c`, as `haskell_init_nse` (apps/ios/SimpleXChat/hs_init.c), with `-S`, `-l-ag` and `--disable-delayed-os-memory-return` |
| flow | `--maintenance`, then `/_start main=off` as the notification service starts the core; the peer sends one message to each contact; the measured CLI fetches them with `/_ntf conn messages`, one connection per request, as the notification service does for one notification |
| marks | after start; after every 50 fetches; 60 s after the last fetch |
| values | at each mark, from the last collection before it: `block_fragmentation_bytes` (eventlog `GC_STATS`), `mem_in_use_bytes` (`HEAP_SIZE`), `live_bytes` (`HEAP_LIVE`, major collections); their maximums over the run; VmRSS |

The three values are those of `GHC.Stats.gcdetails_*`: rts/Stats.c of GHC 9.14.2 (lines 486–496) sets them in `stats.gc`, and emits the same values in `GC_STATS`, `HEAP_LIVE` and `HEAP_SIZE` (lines 593–651).

## 8. Order of work

1. simplexmq steps 1–3 (simplexmq plan, §8).
2. This repository pinned to simplexmq step 3, with the changes of §6; the reduced build with `/`.
3. The harness on master and on the final commit; both results in the pull request.
