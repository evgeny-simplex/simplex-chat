# Smaller code of the app cores

The app cores grow toward the iOS size limit, which stops new features.

## Decisions

| Build | ghc-options of the library |
|---|---|
| with `client_library`: the Android, iOS and Windows cores | `-O1 -funfolding-use-threshold=30 -funfolding-creation-threshold=250`, after the stanza's `-O2` |
| without `client_library`: the CLI, bots, directory and store services, the desktop cores of Linux and macOS | `-O2`, unchanged |

- simplexmq: the same flags in its client library (simplexmq pull request, pinned here until it is merged).
- flake.nix: the `-O1` appended for the armv7a core removed, as the cabal flags apply to it.

## Acceptance

| Measured against master | Where |
|---|---|
| libsimplex.so of arm64 and armv7a | the Nix Android cores of build.yml (Linux apps, Android armv7a) |
| the iOS core | the Nix iOS core of a build.yml dispatch (ios-core) |
| CPU and allocation per received and sent message, start, image resizing | the CLI with the same flags, A/B in one session on one box |

Measured before, x86-64, code reachable from the C API: 39.8 → 32.2 MB (−19%).

## Measured

A/B of master's code with and without the flags, x86-64, one box, interleaved, 3 rounds:

| Per message, 300 messages | master | flags |
|---|---|---|
| CPU, received | 15.0 ms | 15.0 ms |
| CPU, sent | 19.1 ms | 19.1 ms |
| allocation, received | 2.76 MB | 2.82 MB (+2.2%) |
| allocation, sent | 3.75 MB | 3.87 MB (+3.1%) |

Start with the chat list of 300 contacts and 60 groups: 85–89 ms on master, 84–88 ms with the flags.

| Image resizing (C API) | master | flags |
|---|---|---|
| preview of 12,500 bytes from a 140 KB JPEG | 110.7 ms<br>6.5 MB allocated | 120.9 ms (+9%)<br>29.0 MB allocated |
| preview of 12,500 bytes from a PNG with alpha | 132.9 ms | 138.0 ms (+3.8%) |
| image of 255 KB, both files | 600 ms, 92 ms | 602 ms, 92 ms |
| peak live heap of the JPEG preview | 4.11 MB | 4.13 MB |

- Accepted: a preview is made once per sent image or profile picture.
- If not accepted: `{-# OPTIONS_GHC -O2 -funfolding-use-threshold=90 -funfolding-creation-threshold=750 #-}` in src/Simplex/Chat/Image.hs.

GHC command lines (`cabal build -v2`): with `client_library`, `-O2 -O1 -funfolding-use-threshold=30 -funfolding-creation-threshold=250` for both packages; without it, `-O2`.
