# Layout engines alone (benchmarks B1 and B2)

The workflow `layout-bench` lays out the same trees with Yoga 3.2.1, Yoga main, Taffy 0.16.1
and box-constraints, and reports the times in the terms of a user: opening the chat list and a chat, one row, one changed row,
a hostile tree against a 16.7 ms frame, and the size added to an armeabi-v7a library.
It runs on pushes to the branches `ep/layout-bench` and `ep/layout-bench-b2`; the branches are never merged.
`jobs.txt` lists the jobs of a run: arm32, linux-x64, macos-arm64, windows-x64, emulator, sizes, taffy-harness.

| Engine | Source |
|---|---|
| yoga-3.2.1 | react/yoga 042f5013152eb81c1552dec945b88f7b95ca350f, tag v3.2.1 |
| yoga-main | react/yoga b38f93241eed496eeceeec049f4f9da6c4b86a86 |
| yoga-main-cache64 | yoga-main with 64 cached measurements per node in place of 8 (`MaxCachedMeasurements`, yoga/node/LayoutResults.h); linux-x64 only |
| taffy-0.16.1 | crates.io `taffy = "=0.16.1"`, default features; harness at DioxusLabs/taffy d0ab9cf7344d702d2d24774d31e5237bde989c14, tag v0.16.1 |
| box-constraints | `box-constraints/layout.c` in C: the box-constraints model of Jetpack Compose, SwiftUI and Flutter |

## box-constraints

Each node is measured once per pass: its parent passes it a minimum and a maximum width and height,
and its measurement returns its size. A second traversal places the children and sets each one's final size.

| Part | Rule |
|---|---|
| row, column | children without a weight are measured first, in order, each within the main-axis space left by the earlier ones; the rest is then divided among the weighted children by weight, a `BC_GROW` child sized to its whole share and a `BC_SHRINK` child to at most its share |
| size | fixed, a percentage of the parent's inner maximum, or from the content, between a minimum and a maximum; an aspect ratio sets one side from the other |
| stretch | a child with alignment stretch and no size on the cross axis is measured within the parent's maximum and placed at the parent's final cross size; the final size lies between its measured size and the maximum it was measured with, where a text keeps its lines |
| overlay | measured after its parent's final size and placed by its insets, as a layer of a stack |
| text | the measurer is called once per text per pass: exactly, at most, or unbounded on the width the parent passed |
| change | a node that is not dirty and receives the same limits keeps its size without a new measurement; a placed node that keeps its final size keeps its children's frames |
| frames | rounded to whole pixels as Yoga rounds them: positions relative to the parent, sizes from absolute edges, and a text's edges outward, so that a text is never narrowed; right to left mirrors each frame in its parent |

`box-constraints/bench.c` reads the trees of `gen.py` and maps their flexbox properties:
`dir` to row or column; `grow` to `BC_GROW` and `shrink` without `grow` to `BC_SHRINK`, with that weight;
`ai` and `as` to each child's alignment; `jc` to the main-axis packing; `pos=abs` with `ins` to an overlay.
`basis` is left out: every row of the chat list and chat trees has at most one child with a weight, which is given the same space with a basis of 0 or auto,
and the hostile tree, sized by its content, leaves no space to share.

## Scenarios

`gen.py` writes all trees to one file, so that every engine and every target reads the same trees.

| Scenario | Tree |
|---|---|
| list40, list785 | chat-list rows as `ChatPreviewView.kt` lays them out: avatar 72, name and time, a two-line preview, an unread badge in 20% of rows, a 36 × 36 preview for images and voice messages |
| chat60, chat1000 | messages of the seeded group Hiking (`seed.mjs` of the Android perf harness: senders, kinds and text lengths); the first 60 are chat60 |
| list40c, list785c, chat60c, chat1000c | the same rows with CSS's default shrink 1 on each row item without a fixed width, so that rows have two flexible items with bases from content, and `basis=fit` on the items that hold a message bubble; box-constraints reads `basis` as before, so its frames there follow neither rule |
| deep50, deep100 | Taffy's "super deep" tree: per level one container and two leaves, row direction, grow 1, margin 10, sized by content |

Message rows model the records I1 (the bubble as wide as its widest part, the quote stretched),
I2 and K17 (the role at the trailing edge of the bubble, after the name when the name is longer, by one fit-content column),
K2 (the image width caps the text, as a fixed maximum width), I7 and K3 (room for the time after the last line,
the time positioned absolutely at the bubble's bottom end) and I6 (bubble at most 84% of the row).
K19 belongs to the terminal layout and is not modelled.

Text is measured by the fixed test measurer of layout-step1.md, section 6: 8 px per character, 20 px per line,
lines wrapped at spaces, an emoji 2 characters wide; a text with a line limit is as wide as the available width
when it is cut. The measurer is the same code in C++, in Rust and in C.

Every property is set in both engines, so that the trees are equal: Taffy's CSS defaults (row, shrink 1,
automatic minimum size, static position) are replaced by Yoga's (column, shrink 0, minimum 0, relative position)
in the realistic scenarios; the hostile tree keeps each engine's default minimum size, as Taffy's bench does.
Taffy's `direction` is set on every node, as it is not inherited; Yoga gets the direction at the root.
Margins and paddings are given as start and end edges and mapped to left and right by direction for Taffy.

## Measures

Each executable prints one JSON line per measure; `run.py` runs every engine 3 times in a rotated order.

| Measure | Steps | User term |
|---|---|---|
| open | the whole tree built, then laid out once, repeated for 2 s or 31 times; build and layout timed apart | layout time added to opening the list or the chat |
| rows | each row alone under the root, best of 3 fresh trees | per-row p50 and p90 |
| change | 100 rows spread over the list: a 5-character word added to the row's text, the node marked dirty, the tree laid out again | one changed row; measure calls |
| whole | the hostile tree laid out once, repeated for 2 s; a run is stopped after 180 s | against a 16.7 ms frame |
| frames | absolute frames of every node in the first layout | equal frames on every target; right to left mirrored |

Text measurement costs time in an app, and the engines call the measurer a different number of times.
On arm32-linux and linux-x64, every engine runs again on the four chat scenarios, left to right, with options of the executables:

| Option | Effect |
|---|---|
| `--cost <µs>` | each measurement waits that long in a busy loop, as a platform measurer would take; 2, 10 and 50 µs |
| `--memo` | width memo: each text keeps its results by width mode and width; a call with a kept key returns at once, without the cost |
| `--line-memo` | line memo: each text keeps its line layouts; a layout at width W, or unbounded, serves every width from its longest shown line up to W, or without bound, and an unwrapped layout also serves max-content, as Yoga's `canUseCachedMeasurement` (yoga/algorithm/Cache.cpp) reuses a measurement |
| `--trace <file>` | every measure call of the first layout is written with its arguments; Taffy's with run mode, sizing mode, axis, known and available sizes |
| `--visits` | Yoga only, in place of the measures: one layout of the tree, with Yoga's events counted by the depth of the node, computed layouts and measurements apart from cache hits, and Yoga's counts of the pass; run on deep50, list40 and chat60 on linux-x64 |

The memos stand for a measurer that keeps the text layout of each call, as layout-step1.md 4.4 plans.
Their results are thrown away when the tree is built again and when a text changes.
The frames of every run with a memo are checked against those without it by their hash.

Yoga's capture tool records the chat trees with their measure calls, and Yoga main's replay tool
lays them out again, as a check of this harness against Yoga's own. Taffy's own harness runs its "super deep" bench
for Taffy at 50 and 100 levels and for Yoga at 50 levels (Yoga through the `yoga` crate 0.5.0, as that harness has it).

## Targets

| Target | Executables |
|---|---|
| arm32-linux | static armhf executables on the ubuntu-24.04-arm runner, a Neoverse-N2 server core running 32-bit code, not a phone core; Yoga built with clang for armv7a-linux-gnueabihf (Thumb, NEON), as the NDK builds it for Android; `probe32` checks first that 32-bit ARM code runs, and qemu-arm is used otherwise (target arm32-linux-qemu, times not comparable) |
| android-emu, android-emu-slow | armeabi-v7a executables by `adb shell` on the API 30 x86_64 emulator, which translates ARM code; slowed by a CPU quota of 1 ms in each 5 ms period per emulated core, the shortest period for 20% as the kernel refuses quotas under 1 ms; times relative only, and slowed times under 50 ms are not shown |
| linux-x64, macos-arm64, windows-x64 | native executables on GitHub's runners |

`taffy-0.16.1-flex` is Taffy with the features std, taffy_tree and flexbox only; `taffy-0.16.1` has the default features,
among them content_size, which "causes all algorithms to compute and output a content size for each node" (Taffy's Cargo.toml).

Size: shared libraries for armeabi-v7a, stripped, with a small layout through each engine (`probe.cpp`,
`taffy-probe`), against a C library of one function; built with -O2 and -Os, opt-level 3 and "s".
Yoga is linked with libc++ statically, with C++ exceptions and RTTI; Taffy with Rust's standard library and panic abort.
Taffy is built with its default features, with flexbox alone (as Yoga 3.2.1) and with flexbox and grid (as Yoga main).
