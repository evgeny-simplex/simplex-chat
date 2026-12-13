# Desktop app memory by component

`.github/workflows/desktop-memory.yml` runs on each push to `ep/desktop-memory` and `ep/desktop-memory-*`, with the sessions of `config.json`, and measures the desktop app's resident memory on Linux, split into rows that add up to the resident size. With `mat_run` set to an earlier run's id, it only analyses that run's heap dumps.

| Job | Does |
|---|---|
| `plan` | the sessions of the matrix; earlier core and backend builds of the branch |
| `core`, `backend` | the core library and the CLI with the SMP server, as desktop-linux builds them; skipped when reused |
| `app` | `:desktop:createDistributable`, as the Linux releases are built |
| `measure` | per session: `prepare.sh`, `session.sh`, `report.py` for the session |
| `report` | `report.py` over all sessions |
| `heap-dumps` | `mat.sh`: Eclipse MAT on the inspect sessions' heap dumps, of this run or of `mat_run` |

Data (`prepare.sh`): the chat database of `gen-large.py` (785 chats, 1,000,000 items, profile images) on the branch's schema; with the variant `files`, a photo for every image item; the generated user connected through the CLI with two CLI peers on a local SMP server, in the group Live.

Session (`session.sh`): a settling start, then the measured start, with three states and a snapshot after each (`snapshot.sh`). Modes: `observe` (nothing that changes the process), `inspect` (also live histograms, heap dumps, malloc_info and malloc_trim), `heaptrack` (the app under heaptrack, states 1 and 2).

Split (`breakdown.py`): file-backed mappings by file; anonymous pages (`residency.py`, from pagemap) by the address range that holds them: the Java heap, the GHC heap, the JVM's NMT reservations, other threads' stacks, malloc arenas, the rest.
