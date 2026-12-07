# Video sandbox: specification

Part 3 of the plan, for the agents who implement the work and for code reviewers. Rules and stories: [1-people.md](1-people.md). Decisions: [2-decisions.md](2-decisions.md).

Haskell paths without a directory are in `src/Simplex/Chat/`; package paths are in `JuicyPixels-sandbox/` of hs-jpeg-turbo, branch `ep/video-sandbox`, stacked on `ep/image-sandbox-frames`; cabal.project pins it.

## 1. Types

Package, `Codec.Picture.Sandbox`:

```haskell
data Container = MP4 | Matroska

data Media = Media
  { container :: Container,
    durationMs :: Maybe Word64,
    video :: Maybe VideoTrack,
    audio :: Maybe AudioTrack
  }

data VideoTrack = VideoTrack {videoCodec :: ByteString, videoWidth :: Int, videoHeight :: Int, rotation :: Int}

newtype AudioTrack = AudioTrack {audioCodec :: ByteString}

readMedia :: Limits -> Word64 -> (Word64 -> Int -> IO ByteString) -> IO (Either String Media)
```

- `readMedia limits size readAt` reads a file of `size` bytes through `readAt offset length`, called at offsets that only increase.
- `videoCodec` and `audioCodec`: the MP4 sample entry type, `mp4a.<object type in hex>` for mp4a, or the Matroska CodecID: `avc1`, `hvc1`, `vp09`, `mp4a.40`, `V_VP9`, `A_OPUS`.
- `rotation`: 0, 90, 180 or 270, from the MP4 tkhd matrix; 0 for Matroska.

Core, Messages.hs:

```haskell
data FileMedia
  = FMVideo {videoWidth :: Int, videoHeight :: Int, duration :: Maybe Int}
  | FMUnreadable

data CIFile (d :: MsgDirection) = CIFile {..., fileMedia :: Maybe FileMedia}
```

- `FMVideo`: the first video track; `videoWidth` and `videoHeight` after rotation, so that 90 and 270 swap them; `duration` in whole seconds, the container's duration divided by 1000.
- `FMUnreadable`: `readMedia` returned an error or the file has no video track.
- `fileMedia`: `Nothing` until the core read the file; JSON `{"type": "video", "videoWidth", "videoHeight", "duration"}` and `{"type": "unreadable"}`, omitted when `Nothing`.

Kotlin, ChatModel.kt: `CIFile.fileMedia: FileMedia?`, `sealed class FileMedia` with `Video(videoWidth, videoHeight, duration: Int?)` and `Unreadable`. Swift, ChatTypes.swift: `CIFile.fileMedia: FileMedia?`, `enum FileMedia: Decodable, Equatable` with `video(videoWidth:videoHeight:duration:)` and `unreadable`.

## 2. State machines

The reader in the sandbox (guest/media.c), one per instance:

| State | Input | Next |
|---|---|---|
| detect | first 8 bytes | MP4 when bytes 4–8 are ftyp, moov, mdat, free, skip, wide or pnot; Matroska when bytes 0–4 are the EBML magic; error otherwise |
| MP4 top level | a box header at `position` | moov: request it whole, up to 32 MiB, read it, done; any other box: `position` += its size; end of file: error "no MP4 header" |
| Matroska header | the EBML header element | DocType matroska or webm, or none: segment search; another: error |
| segment search | an element | Segment: children, `end` = its end or the end of the file; another: skipped |
| children | an element | Info or Tracks: request whole, read; Cluster, or both read, or `end`: done when a track was found; others skipped |
| done or error | | the record of the result or of the message |

Each state that needs bytes beyond its buffer returns a request: from the end of the buffer, or from the needed offset when it lies beyond, of at least 64 KiB and at most the rest of the file. The host feeds the requested bytes; a feed shorter than the request ends the file there.

A received video in the apps:

| State | Shown | Next |
|---|---|---|
| not downloaded | sender's picture, shape and length | downloaded, at the end of the download |
| downloaded, `fileMedia` absent | sender's picture, shape and length | reading, when the item is shown |
| reading | as above | read, with the response of `/_read media` |
| read: `FMVideo` | sender's picture cropped to `width` x `height`; length `duration`, none when `Nothing` | |
| read: `FMUnreadable` | sender's picture, shape and length | |

## 3. Flows

```mermaid
sequenceDiagram
  participant A as App
  participant C as Core
  participant H as Sandbox host
  participant G as Guest reader
  A->>C: /_read media 7
  C->>C: received file 7, complete, of a video item
  C->>H: sandbox_media_open(size)
  H->>G: media(size)
  G-->>H: request 0, 64 KiB
  loop until done
    H-->>C: request offset, length
    C->>C: read the file at offset: seek, or decrypt and skip
    C->>H: sandbox_media_feed(bytes)
    H->>G: buffer, then feed(length)
    G-->>H: next request, or the result
  end
  H-->>C: Media
  C->>C: files.file_media = FMVideo or FMUnreadable
  C-->>A: mediaRead with the chat item
  A->>A: chat item updated in the model
```

## 4. Protocol and API

### Guest module

Exports of guest/media.c, one reader per instance:

| Export | Does |
|---|---|
| `media(size: u64) -> u32` | starts a reader of a file of `size` bytes; returns the step record |
| `buffer() -> u32` | the address where the bytes of the pending request are written, 0 when it cannot be allocated |
| `feed(written: u32) -> u32` | takes `written` bytes at that address, at most the request's length; returns the step record |

The step record, 116 bytes of little-endian u32 fields and two strings:

| Offset | Field |
|---|---|
| 0 | message: the address of the error, 0 without an error |
| 4 | length: of the request, 0 when the result follows |
| 8, 12 | offset of the request, low and high |
| 16 | container: 1 MP4, 2 Matroska |
| 20 | has_duration |
| 24, 28 | duration in milliseconds, low and high |
| 32 | has_video |
| 36, 40, 44 | width, height, rotation |
| 48 | has_audio |
| 52 | video codec, 32 bytes, NUL-terminated |
| 84 | audio codec, 32 bytes, NUL-terminated |

### Host

```c
int sandbox_media_open(uint64_t size, const sandbox_limits *limits, sandbox **session, sandbox_request *request, sandbox_media *media);
int sandbox_media_feed(sandbox *session, const uint8_t *data, uint32_t length, uint64_t deadline_ns, sandbox_request *request, sandbox_media *media);
```

- A request is accepted when it starts at or after the end of the previous one, ends within the file, and asks at most 32 MiB and 64 KiB; a result when its container is 1 or 2, its duration is at most 2^40 ms and present exactly with has_duration, it has a track, its video sizes are 1 to 65535 with a rotation of 0, 90, 180 or 270, and each codec is printable ASCII, NUL-terminated within 32 bytes, and present exactly with its track; any other record is "invalid sandbox output".
- Each feed has its deadline and the budget 1 Mi plus 16 per byte fed; the memory limit is the session's.
- A feed is refused without a pending request or with more bytes than requested.

### Core API

| Command | Response | Errors |
|---|---|---|
| `/_read media <fileId>` (`APIReadMedia FileTransferId`) | `mediaRead {user, chatItem}` (`CRMediaRead`) | `fileNotReceived` for a file that is not received and complete; `commandError` for an item that is not a video |

- The core reads the file at its path in the files folder, decrypted with its key and nonce when it has them, with the limits of a read: 64 MiB of memory, 10 s for each part.
- The result is stored in `files.file_media` and returned in the item; each call reads the file again. An error reading the file from disk is returned as the command's error, and nothing is stored.
- The terminal view prints `video <width>x<height>, <duration> s`, `video <width>x<height>` without a duration, and `video cannot be read`.

## 5. Database

Migration `M20261206_file_media`, SQLite and PostgreSQL:

```sql
ALTER TABLE files ADD COLUMN file_media TEXT;
-- down
ALTER TABLE files DROP COLUMN file_media;
```

The column holds the string encoding of `FileMedia`, the same in every build: `video <width> <height>`, followed by ` <seconds>` when the duration is known, or `unreadable`. The queries of chat items in Store/Messages.hs select `f.file_media` after `f.file_badge_status`.

## 6. Changes by module

Step 2:

| Where | Change |
|---|---|
| hs-jpeg-turbo guest/media.c | the reader of section 2, with the exports of section 4 |
| hs-jpeg-turbo cbits/host.c, sandbox.h | `sandbox_media_open`, `sandbox_media_feed`, the checks of the step record, `sandbox_read_media` for tests |
| hs-jpeg-turbo src/Codec/Picture/Sandbox.hsc | the types of section 1 and `readMedia` |
| hs-jpeg-turbo .github/scripts/wasm-generate.sh, cbits/image-wasm.c, image-wasm.h | media.c compiled into the module; the module regenerated |
| cabal.project, scripts/nix/sha256map.nix | the package commit |
| Image.hs | `readVideoFile :: CryptoFile -> IO FileMedia` |
| Messages.hs | `FileMedia`, its JSON and database field, `CIFile.fileMedia` |
| Store/Messages.hs, Store/Files.hs | `f.file_media` in the item queries; `setFileMedia` |
| Store/SQLite/Migrations, Store/Postgres/Migrations, simplex-chat.cabal | the migration |
| Controller.hs, Library/Commands.hs, View.hs | the command, its response, its view |
| Library/Internal.hs, Library/Subscriber.hs, Library/Commands.hs | `fileMedia = Nothing` where a file is made |
| bots/src/API/Docs | `FileMedia` among the types of the API; the command and its response in the lists of undocumented ones, as the apps use them |
| Kotlin: ChatModel.kt, SimpleXAPI.kt, CIVideoView.kt | the type; `readMedia`, one request of a file at a time, its item updated in the model; the box shape and length from `fileMedia`, the preview cropped to the box; the read when a downloaded received item without it is shown |
| iOS: ChatTypes.swift, AppAPITypes.swift, SimpleXAPI.swift, CIVideoView.swift, ChatItemView.swift | the same; no length shown when the file states none |
| docs/guide/send-messages.md | what a received video shows before and after download |

Steps 3 to 9, at the level of design:

| Step | Where | Design |
|---|---|---|
| 3 | Image.hs, Messages.hs, apps | `FileMedia` gains the formats of R4: the core maps the container and codecs of `Media` to playable or not; an item that is not playable, or `FMUnreadable`, renders as a file item (CIFileView) in all apps |
| 4 | Commands.hs, apps | `/_read media` also reads `MCVoice` items: `FMVoice {duration}` for MP4 with AAC (`mp4a.40`) and no video; the voice view plays only `FMVoice` and shows others as files |
| 5 | Android VideoPlayer, RecAndPlay; iOS CIVideoView, AudioRecPlay | play waits for `fileMedia`, reading first when it is absent, and starts only for a playable result; Android: androidx.media3 exoplayer with an ExtractorsFactory of Mp4Extractor, FragmentedMp4Extractor and MatroskaExtractor; voice through Media3 as video |
| 6 | new `apps/multiplatform/helper` (C), cpp/desktop, VideoPlayer.desktop.kt, RecAndPlay.desktop.kt | a helper process per played file, built with FFmpeg's mov and matroska demuxers, the h264, hevc, vp8, vp9, aac, opus, vorbis and mp3 decoders and dav1d; a pipe for requests of file parts, which the app answers from the core's decrypting reader, and for control; frames as RGBA and sound as PCM in shared memory; Linux: `PR_SET_NO_NEW_PRIVS`, a seccomp filter of the calls it needs, Landlock without file access where the kernel has it, rlimits of memory and CPU; macOS: an XPC service in the App Sandbox without entitlements, VideoToolbox when the sandbox allows it, measured in CI; Windows: an AppContainer without capabilities, in a job object with limits of memory, processes and UI; libVLC stays in the app only to record voice and to preview the user's own picked videos |
| 7 | iOS ImageUtils.swift; Android a Media3 Transformer; desktop the helper | H.264 at 2 Mbps, at most 1280x720 in the video's orientation, never enlarged; AAC 96 kbps; MP4 with moov first; iOS AVAssetReader and AVAssetWriter with a video composition in BT.709; Android Transformer with `Presentation` and the hardware H.264 encoder; desktop libx264 on Linux and Windows and VideoToolbox on macOS in the helper |
| 8 | the same converters; ComposeView of both apps | no metadata written: AVAssetWriter `metadata = []`, Media3 InAppMp4Muxer with an empty metadata provider, FFmpeg `-map_metadata -1` with bitexact flags; one video and one audio track; rotation kept as the track matrix; the picker of "Choose file" says that files keep their name, location and dates |
| 9 | AWS Device Farm, after approval | 1-minute 1080p and 4K videos, SDR and HDR, on a low-end and a high-end Android phone and iPhone: conversion time and battery |

## 7. Tests

CI patterns of the core tests: `/SimpleX chat client/file tests/media of received videos/`, `/Schema dump/`, `/Bot API docs/`, `/Save query plans/`; with PostgreSQL also `/Postgres schema dump/`.

| Rule | Test |
|---|---|
| R1 | package: `unit_mediaModuleOutputChecks` (the host's checks of the step record), `unit_mediaRefusals` (errors, the memory limit, a file shorter than its size); the reader runs only in the sandbox |
| R2 | package: `unit_mediaMp4`, `unit_mediaMp4HeaderAfterData` (moov after 8 MiB of mdat read with less than 256 KiB requested), `unit_mediaMp4Rotation`, `unit_mediaMp4Duration`, `unit_mediaMp4SampleEntries`, `unit_mediaMatroska`; core: `/files tests/` "read the media of received videos": the fixture videos tests/fixtures/vlc h264.mp4, rotated.mp4, h264.mov, vp9.webm and h264.mkv sent as videos over XFTP, received plain and encrypted, `/_read media` printing their size and length, the stored value read from the database, a PDF sent as a video printing `video cannot be read`, a sent file and an item that is not a video refused; the responses recorded in tests/fixtures/api/media |
| R2, R3 | Kotlin `VideoMediaTest`, on the recordings: the read applied to the listed item; the box of a received video laid out at the shape of `fileMedia` with its length, at the preview's shape with the sender's length before the read and when unreadable, and without a length when the file states none; a read for a downloaded item without `fileMedia`, none for items with it or not downloaded; one read of a file at a time. iOS `VideoMediaTests`: the same, except the shown length |

## 8. Order of work

```mermaid
flowchart LR
  S2["2: read after download"] --> S3["3: formats"] --> S4["4: voice"] --> S5["5: phones check first, Media3"] --> S6["6: desktop helper"] --> S7["7: 720p at 2 Mbps"] --> S8["8: picture, sound, rotation"] --> S9["9: measured on phones"]
```

Each step is a series of commits on `ep/video-sandbox` of simplex-chat and, where the sandbox changes, of hs-jpeg-turbo: the tests first, shown failing in CI, then the change; each step is reviewed before the next.
