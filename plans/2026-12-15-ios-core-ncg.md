# Smaller iOS core with GHC's native code generator

## Problem

On master-914 the iOS app bundle is 194.7 MB uncompressed;
the SimpleXChat framework, which contains the core, is 129.9 MB of it.
App Store Connect warns when the download size of a device variant exceeds 200 MB.
Xcode's linker removes unused code per atom, and in an object without the Mach-O flag `MH_SUBSECTIONS_VIA_SYMBOLS`
each section is one atom.
GHC's native code generator does not set this flag on aarch64 (GHC issue 24962),
so the linker keeps the whole code of each Haskell module that it links, GHC's own libraries included.

## Change

haskell.nix, fork branch ep/ghc914-aarch64-darwin-dead-strip, proposed to simplex-chat/haskell.nix `simplex`:
a patch of GHC 9.14 for aarch64-darwin targets.

- configure and ghc-toolchain no longer exclude AArch64 from "target has subsections via symbols",
  so GHC flags each object it assembles, the objects of its own libraries and RTS included.
- The AArch64 printer marks each info label `.alt_entry`,
  so a proc, its info tables and its continuations are one atom that starts at the proc's dead strip preventer label;
  the `.long info - dsp` after each proc is removed.
- Jump tables are placed in `__text` after their proc, so in its atom.

This repository:

- flake.nix and flake.lock pin that branch.
  The Nix outputs for aarch64-darwin are built with the patched GHC: the iOS release cores
  and `aarch64-darwin:lib:simplex-chat`; the derivations of the other platforms are unchanged.
- Xcode project: the Debug configuration of SimpleXChat has the export list of Release (`EXPORTED_SYMBOLS_FILE`),
  so the simulator app of ios-sim is linked with the core's unused code removed, as the release app is.
- CI, nix-ghc.yml, job nix-ghc of build.yml, for changes of the Nix files:
  - the GHC of the iOS release job, built with Nix, or taken from an earlier run of the branch;
  - the iOS release core built with it, and the app archived with that core, with the sizes in the job summary;
  - simplex-chat-test and simplexmq-test built by cabal with that GHC, run whole;
  - ios-sim then runs with that core in place of its cabal core.

```mermaid
flowchart LR
  P["haskell.nix patch<br>alt_entry per info label<br>subsections via symbols"] --> G["GHC 9.14.2<br>aarch64-darwin"]
  G --> L["GHC's libraries and RTS<br>flagged"]
  G --> N["Nix: iOS release core<br>every package flagged"]
  L --> N
  N --> X["Xcode ld -dead_strip<br>export list of SimpleXChat"]
  G --> C["cabal with-compiler<br>simplex-chat-test, simplexmq-test<br>linked with -dead_strip"]
```

```mermaid
flowchart LR
  M["maybe-release<br>Nix files changed"] --> GC["nix-ghc / compiler<br>build or earlier run"]
  GC --> CO["nix-ghc / core<br>release core, archive, sizes"]
  GC --> T1["nix-ghc / tests<br>simplex-chat-test"]
  GC --> T2["nix-ghc / tests<br>simplexmq-test"]
  CO --> S["ios-sim<br>input core"]
  T1 --> S
  T2 --> S
```

## Conditions

- The pin is to the fork branch until the haskell.nix pull request is merged;
  then flake.nix and flake.lock pin simplex-chat/haskell.nix `simplex` at the merge.
- simplex-chat/haskell.nix#11 patches the darwin GHC 9.14 too (RTS option `--keep-cafs`); the two patches change
  different files, and the branches merge without conflicts. When #11 is merged, `simplex` is merged into this
  haskell.nix branch, and the pin follows it.
- Every aarch64-darwin GHC 9.14 output changes, so the release builder builds the GHC once per haskell.nix pin,
  and every aarch64-darwin package, which cache.zw3rk.com does not hold for this GHC.

## Tests

- nix-ghc: simplex-chat-test and simplexmq-test, each package and GHC's libraries compiled by the patched GHC,
  the executables linked with `-dead_strip`.
- ios-sim with the release core: onboarding, both layouts, images resized by the core and sent, snapshots.
- build-ios: SimpleX Unit Tests with the export list in the Debug configuration.
- The release core built in nix-ghc, the app archived in the Release configuration, and its sizes.
- Before merge: the app with this core on an iPhone.
