# Smaller code of the app cores

The app cores grow toward the iOS size limit, which stops new features.

## Decisions

| Build | ghc-options of the library |
|---|---|
| with `client_library`: the app cores of Android, iOS, Windows, Linux and macOS (flake.nix, scripts/desktop/build-lib-*.sh, scripts/ci/ios-sim/build-core.sh), the CLI of the Docker image (Dockerfile), the light support bot (apps/simplex-support-bot-light/Dockerfile) | `-O1 -funfolding-use-threshold=30 -funfolding-creation-threshold=250`, after the stanza's `-O2` |
| without `client_library`: the CLI and bots of build.yml's releases, the directory and store services | `-O2`, unchanged |

- simplexmq: the same flags in its client library (simplexmq pull request, pinned here until it is merged).
- flake.nix: the `-O1` appended for the armv7a core removed, as the cabal flags apply to it;
  it was there because processAgentMessageConn at `-O2` is too large for ARM's PC-relative constant-pool range.
- src/Simplex/Chat/Image.hs: `{-# OPTIONS_GHC -O2 -funfolding-use-threshold=90 -funfolding-creation-threshold=750 #-}`, GHC's defaults, as with the flags the JPEG preview allocated 29.0 MB in place of 6.5 MB.

## Acceptance

| Measured against master | Where |
|---|---|
| libsimplex.so of arm64 and armv7a | the Nix Android cores of build.yml (Linux apps, Android armv7a) |
| the iOS core | the Nix iOS core of a build.yml dispatch (ios-core) |
| CPU and allocation per received and sent message, start, image resizing | the CLI with the same flags, A/B in one session on one box |

Measured before, x86-64, code reachable from the C API: 39.8 → 32.2 MB (−19%).

## Measured

The Nix Android cores of fork CI against master's:

| libsimplex.so | master | flags, 8095d174cb | flags and Image.hs at `-O2`, 32b9a77d8a |
|---|---|---|---|
| arm64 | 78,626,304 bytes | 70,506,976 bytes (−10.3%) | 70,699,072 bytes (−10.1%) |
| armv7a | 84,068,048 bytes | 77,888,816 bytes (−7.4%) | 78,152,736 bytes (−7.0%) |

With the flags and Image.hs at `-O2`, against master:

| | `.text` | zlib -9 |
|---|---|---|
| arm64 | 65,102,656 → 57,516,872 bytes | 20,790,798 → 18,755,630 bytes |
| armv7a | 77,262,980 → 71,463,044 bytes | 25,719,164 → 23,784,729 bytes |

The Nix iOS core of fork CI at 32b9a77d8a against master's of internal-release at 55fd5cdf9d,
as archives before the app's linker removes unused code:

| Archive | master | flags and Image.hs at `-O2` | `__text` |
|---|---|---|---|
| all packages and C libraries, libHSsimplex-chat-…-ghc9.14.2.a | 361,045,408 bytes | 338,575,592 bytes (−6.2%) | 121,941,828 → 111,614,916 bytes (−8.5%) |
| simplex-chat, libHSsimplex-chat-….a | 99,629,728 bytes | 84,008,904 bytes (−15.7%) | 37,244,960 → 30,018,456 bytes (−19.4%) |

A/B of master's code with and without the flags, x86-64, one box, interleaved, 3 rounds:

| Per message, 300 messages | master | flags |
|---|---|---|
| CPU, received | 15.0 ms | 15.0 ms |
| CPU, sent | 19.1 ms | 19.1 ms |
| allocation, received | 2.76 MB | 2.82 MB (+2.2%) |
| allocation, sent | 3.75 MB | 3.87 MB (+3.1%) |

Start with the chat list of 300 contacts and 60 groups: 85–89 ms on master, 84–88 ms with the flags.

| Image resizing (C API) | master | flags | flags, Image.hs at `-O2` |
|---|---|---|---|
| preview of 12,500 bytes from a 140 KB JPEG | 110.5 ms<br>6.54 MB allocated<br>4.11 MB peak live heap | 119.9 ms (+8.5%)<br>28.98 MB allocated<br>4.13 MB peak live heap | 110.6 ms<br>6.54 MB allocated<br>4.11 MB peak live heap |
| preview of 12,500 bytes from a PNG with alpha | 131.7 ms<br>123.1 MB allocated<br>6.65 MB peak live heap | 137.2 ms (+4.2%)<br>147.3 MB allocated<br>6.93 MB peak live heap | 131.4 ms<br>123.1 MB allocated<br>6.65 MB peak live heap |
| image of 255 KB, both files | 597 ms, 92 ms | 598 ms, 92 ms | 598 ms, 92 ms |

Peak live heap: the largest live heap at a collection, with `+RTS -G1 -A1m`.
Image.hs at `-O2` is the module of master, up to its local labels: 1,261 sections of the same sizes, 392,504 bytes of code in place of 76,490 with the flags.

| Per item | master | flags |
|---|---|---|
| markdown of a 15,022-character message, parsed and encoded as JSON | 2.02 ms<br>7.55 MB allocated | 2.25 ms (+11%)<br>8.39 MB allocated (+11%) |
| markdown of a 300-character message, parsed and encoded as JSON | 0.066 ms<br>254 KB allocated | 0.071 ms (+8%)<br>276 KB allocated (+9%) |
| JSON of the parsed 15,022-character message | 0.244 ms<br>1.370 MB allocated | 0.252 ms<br>1.373 MB allocated |
| file description, decoded and encoded | 0.285 ms<br>801 KB allocated | 0.287 ms<br>811 KB allocated (+1.2%) |
| encryption of an 8 MB file | 20.3 ms<br>17.15 MB allocated | 20.2 ms<br>17.16 MB allocated |

Markdown.hs: 1,567,081 bytes of code on master, 828,134 with the flags.

The Haskell left in Image.hs after the fit in C (simplex-chat ep/image-fit-c), at `-O2` and with the flags:

| 4000x3000 input | `-O2` | flags |
|---|---|---|
| JPEG with EXIF orientation 6, `decodeResizable` (`orientImage`) | 246 ms<br>72 MB allocated | 1,330 ms (5.4×)<br>5,832 MB allocated |
| opaque RGBA PNG, `imageFormat` (the alpha scan) | 7.9 ms | 23.7 ms (3×) |
| opaque RGBA PNG, preview of 12,500 bytes (`convertRGB8` before the fit) | 1,876 ms<br>7,140 MB allocated | 1,876 ms<br>7,140 MB allocated |

So the pragma stays after the fit in C, unless `orientImage` and the alpha scan move to C.

GHC command lines (`cabal build -v2`): with `client_library`, `-O2 -O1 -funfolding-use-threshold=30 -funfolding-creation-threshold=250` for both packages; without it, `-O2`.
