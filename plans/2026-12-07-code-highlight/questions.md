# Code highlighting and diffs of Claude's edits: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered, in [2-decisions.md](2-decisions.md): Q2 (D2), Q5 (D3, D4, D5) and Q8 (D14). Q1 was asked again as Q5, Q3 as Q6, and Q4 was merged into Q3. The diffs plan's Q1 to Q4 are D13, D9, D10 and D11. Open: Q7; Q6 after the move to GHC 9.14 (D6).

Decided: code in messages is highlighted in all three apps (D1), in GitHub's colours (D2); only the colour of the code changes (R2). Colouring only tagged blocks is rejected (D4), and Claude is asked to tag its blocks (D5). Claude's edits are shown as diffs in the same feature (D3, D7).

## Q7. A block without a tag

Today: all code is drawn in one colour (`src/Simplex/Chat/Markdown.hs:407-415, 830-837`; Kotlin `views/chat/item/MarkdownBlocks.kt:134-137`, `model/ChatModel.kt:5518`; iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:659-661, 962-966`).

**Tags.** A code block starts with three backticks, and the word right after them names the language: ```` ```haskell ````. In five Claude Code sessions, 207 of 684 blocks have it; in a sample of 40 of the others, 17 are shell commands, 3 are other code and 20 are output or plain text. Asked by one added sentence (D5), Claude tagged 31 of 31 blocks, output as `text` (1-people.md, section 1). Untagged blocks still come from people and other bots, and from Claude when it leaves a tag out.

**Why colours need the language.** Each language marks comments, strings and keywords in its own way:
- `--` starts a comment in Haskell; in a shell command it starts an option, as in `--test-options`.
- `#` starts a comment in shell and YAML; in SimpleX it starts a group name, as in `#Agent Square`.
- `'` starts a string in shell and TypeScript; in Haskell it is part of a name, as in `x'`.

The owner asked for the cost of guessing, and sees value in colouring at least strings and comments (2026-12-11, relayed by the lead).

**Guessers: accuracy and cost.** Measured on the same blocks: the 193 tagged blocks of the 9 languages, and the sample of 40. Times are medians over 718 blocks on this machine (an x86-64 server).

| Guesser | Runs in | Added to a download | Written here and kept | Time per block | Tagged blocks right | Commands right, of 17 | Output coloured as code, of 20 |
|---|---|---|---|---|---|---|---|
| tree-sitter, the grammar with the fewest parse errors | the core, C through FFI | +1.58–1.72 MB, measured for Q6 | a bridge, C 200–350 * and Haskell 60–120 *; 10 grammar repositories | 3.4 ms, native, 8 grammars | 130 (67%) | 17 | 20: each parses as shell or diff without an error |
| highlight.js 11.12.0 | the apps, JavaScript | 0.02 MB; Android also a JavaScript engine, QuickJS +0.67–0.72 MB per ABI; desktop +0.32–0.37 MB; iOS has JavaScriptCore | a bridge per platform, 100–200 * each | 1.6 ms, Node | 127 (66%) | 9 | 17 |
| VS Code's language detection 1.0.23 (guesslang's model) | the core or the apps | the model, 0.56 MB; its string hashing and sparse operations need TensorFlow Lite with its TensorFlow operations, +21.9–24.3 MB on Android, unless written here | its hashing and 3 layers, 200–400 * | 43 ms, TensorFlow.js on the CPU | 146 (76%) | 13, 7, 1 | 20, 10, 0 (confidence at least 0, 0.05, 0.2) |
| Magika 1.0.1, model `standard_v3_3` (Google) | the apps, ONNX Runtime | the model, 2.92 MB; ONNX Runtime +12.5–13.8 MB on Android, +7.2–13.4 MB on desktop | a bridge per platform, 100–200 * each | 26 ms, ONNX Runtime | 96 (50%), among all its types | 1 | 4 |
| GitHub's linguist, as linguist-js 3.0.4 | – | – | – | 1.7 ms | 4 (2%): by file name and extension; without them, only by a `#!` line | 0 | 0 |

tree-sitter, VS Code's detection and highlight.js pick among the 9 languages. Each guesser that coloured more than one command coloured 10 or more outputs as code. Sizes are compressed, as in a download: the runtimes' libraries from Maven Central (TensorFlow Lite 2.16.1, ONNX Runtime 1.32.0, QuickJS in Zipline 1.28.0), the models from their packages.

**Strings and comments only.** The rules of R5, in Haskell in the core. Measured on the same blocks; the strings and comments of the tagged blocks and the 17 commands are those of tree-sitter's parse of their language:
- 17 commands: no wrong colour; every string coloured.
- 20 outputs: no comment colour; quoted text coloured in 4, as `"anyUser"`.
- 3 other code blocks: right.
- 186 tagged blocks of 8 languages, taken as untagged: 1 wrong colour, a Haskell name with primes, `ci''`, read as the start of a string. 99% of the strings and 31% of the comments coloured: Haskell's comments after code and `{- … -}` are left plain.
- 35,316 inline code spans of the five sessions, on 2026-12-11: 865 (2.4%) get a colour; in 40 of them taken at random, each coloured part is a string or a comment.
- `#` and `--` at any line start, `//` and `/*` anywhere would also colour `--config` lines that continue a command (2 blocks), globs such as `lib/*.dylib` (3) and `#2` in output (1); so the rules require a space after `#` and `--`, and a line start or a space before `//` and `/*`.
- Cost: 70 lines of Haskell in the core, and nothing from others. The core library grows by 20–22 KB at `-O1` and 36–52 KB at `-O2`, compressed 10–11 KB and 16–20 KB, with GHC 9.14.1, 9.6.3 and 8.10.7 (CI run 48874314086 of `evgeny-simplex/simplex-chat`). Compiled, it takes 0.003 ms per test text of 92 characters on average; the rule written in Python here takes 0.2 ms per block (median over the 718 blocks). On the test texts, its strings and comments are those of the rule in Python measured above.

| Option | What people get |
|---|---|
| A. Strings and comments only, by the rules of R5, in untagged blocks and inline code. Mockup [1-02](images/1-02-untagged.svg), row Q7 A. | Strings and comments in commands and code are coloured; quoted text in some output too (4 of 20). Each download grows by 10–20 KB. |
| B. The language a guesser picks, and its colours. Row Q7 B. | Output is coloured as code (4 to 20 of 20), or few commands are coloured; +0.02 to 25 MB, as in the table. |
| C. One colour. Row Q7 C. | Never a wrong colour; untagged code stays plain. |

Recommendation: A.

## Q6. How it is built, and its size

Waits for the move to GHC 9.14 (D6). On 2026-12-09, its pull requests into master are open: simplex-chat#8446 (`master-914`) and simplex-chat/simplexmq#2116. On `master-914`, GHC 8.10.7 is removed (simplex-chat#8404), and every target, 32-bit Android included, is built with GHC 9.14.1 (`flake.nix:29`, `:74`, `:278`; `.github/workflows/build.yml:63`). There, B can use skylighting 0.16, which needs `base` 4.18 or newer; GHC 9.14.1 has `base` 4.22.0.0. After the merge, B is measured as A and C were, and this question is asked again.

Today: the core parses a code block and its language (`src/Simplex/Chat/Markdown.hs:674-683, 830-837`), and the apps draw it.

Sizes today, v7.1.7: the Android download is 93.4 MB (aarch64) and 100.9 MB (armv7a); in it, the core library `libsimplex.so` is 218.2 MB, stored compressed as 39.0 MB. The iOS app is 207.5 MB (App Store, 7.1.6). Desktop downloads are 224.7 MB (Windows) to 294.9 MB (Linux AppImage).

C in the core today: Haskell packages compile C sources into the core (cabal `c-sources`). These are SQLCipher (`direct-sqlcipher`, `cbits/sqlite3.c`, linked to OpenSSL's `libcrypto`), the cryptography of simplexmq (`sntrup761.c`, `sha512.c`, blst, libbbs, libsecp256k1) and mozjpeg (`jpeg-turbo`). Nix cross-compiles them for Android and iOS; OpenSSL comes from nixpkgs for each target (`flake.nix:188-197, 344-358, 426-428`). On master, 32-bit Android is built with GHC 8.10.7, all other targets with GHC 9.6.3 (`flake.nix:11, 344-346`; `.github/workflows/build.yml:948`).

Languages: every option starts with the 8 languages in real use: shell, Haskell, TypeScript and JavaScript, JSON, diff, Swift, Kotlin and YAML, 193 of the 207 tagged blocks ([1-05](images/1-05-languages.svg)). Overview of the four options: [1-06](images/1-06-build-options.svg). Sizes marked * are estimates; the others are measured.

The owner sees C, tree-sitter through FFI in a git submodule, as the likely best and fastest candidate. A and C are measured here on the same terms: C compiled for each platform of the core in CI; A as a prototype of 144 lines for the 8 languages, compiled with both GHC versions of master.

### A and C, side by side

| | A. Hand-written Haskell, in the core | C. tree-sitter, C through FFI, in the core |
|---|---|---|
| Code written here | Prototype: 144 lines. With tests and the link to the markdown parser: 300–500 * | The bridge in C: parsing, the queries, their predicates, the map to the classes, 200–350 *. The Haskell side: 60–120 * |
| Code from others | none | The library: 16,970 lines of C. The 9 grammars: 3,090,365 lines of generated C (101.5 MB) and 9,357 lines of hand-written scanners. Highlight queries: 1,639 lines |
| Licence | the core's | MIT, all ten repositories |
| Core library, per platform | +92 KB (GHC 8.10.7) and +124 KB (GHC 9.6.3) at `-O1`; 0.36–0.47 MB at `-O2` | +17.6–17.9 MB at `-Os` on each of Android aarch64 and armv7a, iOS, macOS, Linux and Windows; the library without grammars 0.20–0.30 MB |
| Download, per platform | +35–41 KB | +1.58–1.72 MB. Without Kotlin and Swift (10.3 of the 17.5 MB, for 8 of the 207 tagged blocks): about 0.7 MB * |
| Builds | one more Haskell module, with both GHC versions | 10 submodules or a copy of their generated code (below). The largest file, Kotlin's parser, compiles in 2.3–3.5 s with up to 745 MB of memory. The C is compiled alike for both GHC versions |
| How exact | rules for keywords, comments, strings, numbers and capitalised names: an interpolated string, as `"n=$x"`, is one string, and a keyword used as a name is coloured as a keyword | a full parse of each language; the queries name the parts that editors colour |
| Upkeep | the rules here; a language is added in 20–150 lines * | grammars and queries kept upstream. Each grammar's ABI (14 or 15) must be one the library reads (13 to 15). Swift's generated parser is kept only on its branch `with-generated-files`. Kotlin's last release is 0.3.8, of 2024-08-03; its main branch is maintained (2026-10-31) |

### C in detail

The parts, all MIT; compiled sizes at `-Os` for Android aarch64 (code and data):

| Part | Version | Generated parser | Scanner | Compiled | Kept by |
|---|---|---|---|---|---|
| library | v0.27.2, 2026-11-07 | – | – | 151 KB, of it the query engine 54 KB | tree-sitter |
| Kotlin | main, 2026-10-31 | 35.26 MB, 943,599 lines | 1,758 lines | 6.09 MB | fwcd, 47 contributors |
| Swift | `with-generated-files`, 2026-10-04 | 23.13 MB, 694,560 lines | 1,119 lines | 4.18 MB | alex-pinkus, 42 contributors |
| Haskell | v0.24.1, 2026-09-30 | 19.85 MB, 677,602 lines | 3,471 lines | 3.83 MB | tree-sitter |
| TypeScript | v0.23.2, 2024-11-11 | 8.75 MB, 282,437 lines | 13 lines | 1.41 MB | tree-sitter |
| shell | v0.25.1, 2025-12-02 | 9.91 MB, 350,631 lines | 1,217 lines | 1.36 MB | tree-sitter |
| JavaScript | v0.25.0, 2025-09-01 | 2.86 MB, 94,268 lines | 364 lines | 0.41 MB | tree-sitter |
| YAML | v0.7.2, 2025-10-07 | 1.29 MB, 41,384 lines | 1,415 lines | 0.19 MB | tree-sitter-grammars |
| diff | v0.2.0, 2026-08-14 | 0.14 MB, 4,823 lines | – | 0.05 MB | tree-sitter-grammars |
| JSON | v0.24.8, 2024-11-11 | 0.03 MB, 1,061 lines | – | 5 KB | tree-sitter |

**Highlighting.** Each grammar has a query, `highlights.scm` (16 to 449 lines), that names parts of the syntax tree: `comment`, `keyword…`, `type…`, `string…`, `number…`, `diff.plus`, `diff.minus`. A map by these prefixes gives the eight classes. The library's query engine (4,881 lines of C, 39–56 KB compiled) finds them. It leaves the queries' predicates to the caller: 40 in these queries, `#eq?` and `#any-of?` (comparisons of text) and 9 `#match?` (regular expressions, for which the core has no library), so the bridge evaluates or skips them. A walk of the syntax tree with a table of node names per language avoids the queries; those tables are then written here.

**The interface between Haskell and C**, one function:

```c
// text: UTF-8; tokens: start byte, end byte and class of each token; returns their number, or -1 for an unknown language
int32_t code_tokens(uint32_t language, const char *text, uint32_t length, uint32_t *tokens, uint32_t max_tokens);
```

```haskell
foreign import ccall unsafe "code_tokens"
  c_codeTokens :: Word32 -> CString -> Word32 -> Ptr Word32 -> Word32 -> IO Int32
```

**Building**, as simplexmq builds its C libraries today: they are git submodules (`cbits/libbbs`, `cbits/blst`, `cbits/libsecp256k1` in simplexmq's `.gitmodules`) compiled as cabal `c-sources`. Cabal fetches them with the package for the desktop builds and the iOS simulator test; Nix fetches them for Android and iOS (`scripts/nix/sha256map.nix`). Two places for the tree-sitter sources:
- In a package repository of its own, pinned in `cabal.project` as simplexmq is: the builds are unchanged.
- In simplex-chat itself: the Nix builds take the flake's own source (`flake.nix:48-50`), and Nix leaves its submodules out unless the build names it `.?submodules=1` (CI uses Nix 2.22.0, `scripts/ci/android/build-core.sh:11, 14`). The core builds of the app test workflows check out without submodules (`.github/workflows/ios-sim.yml:60`; `android-emu.yml:177, 209`).

A submodule brings its whole git history: 767 MB for the ten repositories (Haskell 284 MB, Kotlin 228 MB, TypeScript 146 MB), against 618 MB of simplex-chat. Shallow submodules, or a copy of only their `src` folders (101.5 MB of C), avoid it.

### B and D

| | B. skylighting, a Haskell library, in the core | D. In each app |
|---|---|---|
| What it is | On master, 0.14.7, the newest that builds with GHC 8.10.7: 15.0 MB of source for 164 languages, 0.94 MB for the 9 used; engine 3,077 lines; xml-conduit, colour and utf8-string, which the core does not list today | Kotlin `highlights` 1.0.0: 1,387 lines, a 121 KB jar, 17 languages without Haskell, JSON, YAML and diff, `//` and `#` taken as comments in every language. Swift: Highlightr (highlight.js, 1.09 MB of JavaScript, run in JavaScriptCore) or Splash (Swift only) |
| Written here | 100–200 lines * | 400–1,800 lines * |
| Core library; download | +5–10 MB *; +1–2 MB * | unchanged; +0.1–0.2 MB *, iOS +0.3 MB with Highlightr * |
| How exact | full syntax rules of each language (KDE's) | two tokenizers, which can differ in languages and colours between platforms |

Smaller C highlighters: kat, about 800 lines of C, highlights C only. Lexilla, the lexers of the Scintilla editor, is C++ with a C interface: 225 (diff) to 1,917 (C family) lines per language, 5,471 lines for six; it has no Swift or Kotlin lexer, and it adds C++ to the core's build.

Recommendation on master: A. For the same colours and languages, A adds 35–41 KB to each download against 1.58–1.72 MB for C, and 300–500 lines written here against about 3.1 million lines of C from others; the builds are unchanged. C colours the same classes from full parses, which matters where simple rules misread code: interpolated strings and keywords used as names. C without Kotlin and Swift adds about 0.7 MB.

Sources of the numbers: release assets of v7.1.7 (GitHub API); the iOS size from the App Store lookup API; `libsimplex.so` from the aarch64 APK; tree-sitter and its grammars from GitHub at the versions above, compiled in CI run 47898329737 of `evgeny-simplex/simplex-chat` (NDK clang 21.0, Apple clang 21.0, GCC 13.3, MinGW-w64 GCC 13); the Haskell prototype compiled in CI run 47898728099; skylighting from Hackage; Debian's build of skylighting 0.14.3, 36.8–38.7 MB installed with all languages (packages.debian.org); Prism 1.30.0 grammars, 27–235 lines per language; Lexilla, kat, Highlightr and Splash from GitHub; `highlights` from Maven Central. Guessers: from npm and PyPI at the versions in the table, run on this machine; tree-sitter's WASM grammars from the grammar releases above (Kotlin 0.3.8, Swift 0.7.3).
