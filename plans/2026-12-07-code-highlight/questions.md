# Code highlighting in messages: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Q2 is answered in [2-decisions.md](2-decisions.md) (D2); Q4 is merged into Q3.

Decided: code in messages is highlighted in all three apps (D1), in GitHub's colours (D2). Only the colour of the code changes; the card is unchanged (R2).

## Q1. Which code gets colours

Today: all code is drawn in one colour (`src/Simplex/Chat/Markdown.hs:407-415, 830-837`; Kotlin `views/chat/item/MarkdownBlocks.kt:134-137`, `model/ChatModel.kt:5518`; iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:659-661, 962-966`).

**The language tag.** A code block starts with three backticks, and the word right after them names the language: ```` ```haskell ````. Claude Code writes this word for most code it writes. In five Claude Code sessions on the owner's agent machine, 207 of 684 blocks have it. The other 477 are mostly commands and output: in a sample of 40 of them, 17 are shell commands, 3 are other code and 20 are output or plain text. Inline code, `like this`, has no tag.

**Why colours need the language.** Each language marks comments, strings and keywords in its own way, so with the rules of one language another language is coloured wrong:
- `--` starts a comment in Haskell; in a shell command it starts an option, as in `--test-options`.
- `#` starts a comment in shell and YAML; in SimpleX it starts a group name, as in `#Agent Square`.
- `'` starts a string in shell and TypeScript; in Haskell it is part of a name, as in `x'`.
- `do` and `let` are keywords in Haskell; `function` and `const` are keywords in TypeScript.

**A guesser** is code that detects the language from the text itself. A common one is the automatic detection of highlight.js, a highlighter used by many websites. Tested here (highlight.js 11.12.0) on the blocks of the same sessions:
- among its 193 languages, it named the right language for 31 of 193 tagged blocks (16%), and for 1 of 56 Haskell blocks;
- among only the 9 languages built first (Q3), it was right for 127 of 193 (66%), and it gave a language to 17 of the 20 blocks of output or plain text in the sample.

**Rules without a language.** Two rules hold in almost every language: numbers, and text in double quotes. Other marks are unsafe without the language: in the 474 untagged blocks of the test, `//` (a comment in TypeScript, Swift and Kotlin) is inside a web address in 48, `#` follows other text on its line in 47, and `'` is inside a word, as in `owner's`, in 45. Numbers are in 250 of them, and text in double quotes in 110.

| Option | What people get |
|---|---|
| A. Only blocks with a tag are coloured, by the rules of their language. Untagged blocks and inline code are drawn as today. Mockup [1-02](images/1-02-untagged.svg), row A. | Output and plain text are never coloured as code. Commands in untagged blocks are drawn in one colour. |
| B. As A, and the plugin asks Claude to tag every block: `sh` for commands, `text` for output. Row B. | In session groups, commands are coloured too, and output is drawn in one colour. One sentence is added to the plugin's instructions for Claude; Claude can still leave out a tag. Other senders: as A. |
| C. As A, and an untagged block is coloured by the language a guesser picks among the built languages. Row C. | Untagged commands are coloured, as in the mockup. In the test above, a third of the code would get the wrong language, and 17 of 20 outputs would get colours of some language. |
| D. As A, and in untagged blocks and inline code only numbers and double-quoted text are coloured. Row D. | Strings in commands are coloured; comments are not dimmed. Numbers in output are coloured: in the sample, in 10 of 20 blocks of output or plain text. |

Recommendation: A. Most code that Claude writes is tagged; with the other options, output is coloured as code, or code is coloured by the wrong language.

## Q3. How it is built, and its size

Today: the core parses a code block and its language (`src/Simplex/Chat/Markdown.hs:674-683, 830-837`), and the apps draw it.

Sizes today, v7.1.7: the Android download is 93.4 MB (aarch64) and 100.9 MB (armv7a); in it, the core library `libsimplex.so` is 218.2 MB, stored compressed as 39.0 MB. The iOS app is 207.5 MB (App Store, 7.1.6). Desktop downloads are 224.7 MB (Windows) to 294.9 MB (Linux AppImage).

C in the core today: Haskell packages compile C sources into the core (cabal `c-sources`). These are SQLCipher (`direct-sqlcipher`, `cbits/sqlite3.c`, linked to OpenSSL's `libcrypto`), the cryptography of simplexmq (`sntrup761.c`, `sha512.c`, blst, libbbs, libsecp256k1) and mozjpeg (`jpeg-turbo`). Nix cross-compiles them for each platform; OpenSSL comes from nixpkgs for each target (`flake.nix:188-197, 344-358, 426-428`). 32-bit Android is built with GHC 8.10.7, all other targets with GHC 9.6.3 (`flake.nix:11, 344-346`; `.github/workflows/build.yml:948`).

Languages: options A, C and D start with the 8 languages in real use: shell, Haskell, TypeScript and JavaScript, JSON, diff, Swift, Kotlin and YAML, 193 of the 207 tagged blocks ([1-05](images/1-05-languages.svg)). Option B covers about 160 at once. Sizes marked * are estimates. Overview: [1-06](images/1-06-build-options.svg).

| | A. Hand-written, in the core | B. skylighting, in the core | C. tree-sitter: C through FFI, in the core | D. In each app |
|---|---|---|---|---|
| Written in | Haskell, as the markdown parser | Haskell; syntax rules from the KDE editors | C: the tree-sitter library and a generated parser for each language; Haskell bindings | Kotlin for Android and desktop; Swift for iOS |
| Lines written here | 600–1,200 *: shared rules for strings, numbers and comments, and 20–150 lines per language for its keywords and markers | 100–200 *: a map from its token types to the colour classes | 300–600 *, Haskell and C: bindings, a query per language, the map to the classes. The Hackage bindings (`tree-sitter` 0.9.0.3, 2022-04-12) are marked unstable and contain an old version of the library | 400–1,800 *: in Kotlin, Haskell, JSON, YAML and diff, which the library lacks; in Swift, the glue to a library or the whole tokenizer |
| Code added from others | none | skylighting 0.14.7: 15.0 MB of source for 164 languages, 0.94 MB for the 9 used; its engine of 3,077 lines; xml-conduit, colour and utf8-string, which the core does not list today | the library, 0.85 MB of C; generated parsers, 98 MB of C: Kotlin 35.3, Swift 23.1, Haskell 19.9, shell 9.9, TypeScript 8.7, YAML 1.3, diff 0.14, JSON 0.03 MB | Kotlin `highlights` 1.0.0: 1,387 lines, a 121 KB jar, 17 languages; Swift: Highlightr (highlight.js, 1.09 MB of JavaScript, run in JavaScriptCore) or Splash (Swift only) |
| Core library | +0.6–1.2 MB * | +5–10 MB * | +21 MB, from builds of the same parsers for aarch64 Linux (PyPI) | unchanged |
| Android download | +0.1–0.2 MB * | +1–2 MB * | +2.6 MB per architecture * | +0.1–0.2 MB * |
| iOS and desktop | about as Android * | about as Android * | about +2.6 MB to download and +21 MB installed * | iOS +0.3 MB with Highlightr * |
| Builds and CI | plain Haskell, both GHC versions | pinned to 0.14.7: versions 0.15 and later need GHC 9.6, and 32-bit Android uses 8.10.7 | 98 MB of generated C compiled for each target: Android (2), iOS, macOS, Linux, Windows | two more dependencies, Gradle and Swift |
| Upkeep | rules kept here; a language is added in 20–150 lines * | KDE's rules, kept upstream; a language is added by one import | grammars kept upstream; parsers regenerated with the tree-sitter tool and matched to the library's version (Swift ships parsers for two versions) | two tokenizers, which can differ in languages and colours between platforms |
| How exact | keywords, comments, strings and numbers by simple rules | full syntax rules of each language | full parsers of each language | as A; the Kotlin library takes `//` and `#` as comments in every language |

Smaller C highlighters: kat, about 800 lines of C, highlights C only. Lexilla, the lexers of the Scintilla editor, is C++ with a C interface: 225 (diff) to 1,917 (C family) lines per language, 5,471 lines for six; it has no Swift or Kotlin lexer, and it adds C++ to the core's build.

Recommendation: A. It is the smallest addition to the apps and to the builds, and the colours are the same on every platform.

Sources of the numbers: release assets of v7.1.7 (GitHub API); the iOS size from the App Store lookup API; `libsimplex.so` from the aarch64 APK; skylighting tarballs from Hackage; Debian's build of skylighting 0.14.3, 36.8–38.7 MB installed with all languages, by architecture, with static and shared libraries (packages.debian.org); tree-sitter sources from GitHub, compiled sizes from the PyPI wheels `tree-sitter-*` for aarch64 Linux; Prism 1.30.0 grammars, 27–235 lines per language and 943 for these eight, as a measure of hand-written rules; Lexilla, kat, Highlightr and Splash from GitHub; `highlights` from Maven Central.
