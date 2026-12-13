# Desktop app memory by component

`.github/workflows/desktop-memory.yml`, started by hand, measures the desktop app's resident memory on Linux and splits it into rows that add up to the resident size.

| Job | Does |
|---|---|
| `plan` | the sessions of the matrix; earlier core and backend builds of the branch |
| `core`, `backend` | the core library and the CLI with the SMP server, as desktop-linux builds them; skipped when reused |
| `app` | `:desktop:createDistributable`, as the Linux releases are built |
| `measure` | per session: `prepare.sh`, `session.sh`, `report.py` for the session |
| `report` | `report.py` over all sessions |
| `heap-dumps` | `mat.sh`: Eclipse MAT on the inspect sessions' heap dumps; `desktop-memory-mat.yml` repeats it for an earlier run |

Data (`prepare.sh`): the chat database of `gen-large.py` (785 chats, 1,000,000 items, profile images) on the branch's schema; with the variant `files`, a photo for every image item; the generated user connected through the CLI with two CLI peers on a local SMP server, in the group Live.

Session (`session.sh`): a settling start, then the measured start, with three states and a snapshot after each (`snapshot.sh`). Modes: `observe` (nothing that changes the process), `inspect` (also live histograms, heap dumps, malloc_info and malloc_trim), `heaptrack` (the app under heaptrack, states 1 and 2).

Split (`breakdown.py`): file-backed mappings by file; anonymous pages (`residency.py`, from pagemap) by the address range that holds them: the Java heap, the GHC heap, the JVM's NMT reservations, other threads' stacks, malloc arenas, the rest.
