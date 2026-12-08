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
    tracks :: [Track]
  }

data Track
  = VideoTrack Codec VideoShape
  | AudioTrack Codec
  | TextTrack Codec

newtype Codec = Codec ByteString

data VideoShape = VideoShape {videoWidth :: Int, videoHeight :: Int, rotation :: Rotation}

data Rotation = Rotation0 | Rotation90 | Rotation180 | Rotation270

data MediaError
  = MediaRefused String
  | MediaUnfinished String

readMedia :: Limits -> Word64 -> (Word64 -> Int -> IO ByteString) -> IO (Either MediaError Media)
```

- `readMedia limits size readAt` reads a file of `size` bytes through `readAt offset length`, called at offsets that only increase.
- `MediaRefused`: the file is refused: by the reader, by the memory limit, by the budget, by a trap, or by a check of a record on the host. `MediaUnfinished`: the read did not finish for a reason other than the file: a deadline passed, an allocation below the memory limit failed, or the limits are invalid.
- `tracks`: the video, sound and text tracks of the file in its order, at most 32; tracks of other kinds are left out. An MP4 trak gives a track for each codec of its sample entries, with the first entry of that codec.
- `Codec`: the MP4 sample entry type; for `mp4a`, `mp4a.<object type in hex>`, followed by `.<audio object type>` for object type 40; the Matroska CodecID, followed for `A_AAC` by `.<audio object type>` of the decoder configuration in its CodecPrivate. Examples: `avc1`, `hvc1`, `vp09`, `mp4a.40.2`, `mp4a.6B`, `Opus`, `tx3g`, `V_VP9`, `A_OPUS`, `A_AAC.2`, `S_TEXT/UTF8`.
- `Rotation`: the clockwise turn that shows the video upright, read as Media3 reads it. From the MP4 tkhd matrix: 90 for a00 = 0, a01 = 1, a10 = 1 or -1 and a11 = 0; 270 for the same with a01 = -1; 180 for a00 = 1 or -1, a01 = 0, a10 = 0 and a11 = -1; 0 for any other. From the Matroska ProjectionPoseRoll of a rectangular projection without yaw and pitch: 90 for 90, 270 for -90, 180 for 180 or -180.
- A text track: an MP4 trak whose handler is text, sbtl, subt, clcp or subp, a Matroska track of type 17.
- `durationMs`, `VideoShape`: the values that the file states.

Core, Messages.hs:

```haskell
data FileMedia
  = FMVideo {videoWidth :: Int, videoHeight :: Int, duration :: Maybe Int}
  | FMVoice {duration :: Maybe Int}
  | FMFile

data CIFile (d :: MsgDirection) = CIFile {..., fileMedia :: Maybe FileMedia}

videoFileMedia :: Media -> FileMedia
voiceFileMedia :: Media -> FileMedia
storedFileMedia :: Text -> Maybe FileMedia
```

`videoFileMedia` gives `FMVideo` for a file of R4:

| Container | Video codecs | Sound codecs |
|---|---|---|
| MP4 | avc1<br>avc3<br>hvc1<br>hev1<br>vp08<br>vp09<br>av01 | mp4a.40.2<br>mp4a.40.5<br>mp4a.40.29<br>mp4a.67<br>mp4a.69<br>mp4a.6B<br>.mp3<br>Opus |
| Matroska | V_MPEG4/ISO/AVC<br>V_MPEGH/ISO/HEVC<br>V_VP8<br>V_VP9<br>V_AV1 | A_AAC.2<br>A_AAC.5<br>A_AAC.29<br>A_OPUS<br>A_VORBIS<br>A_MPEG/L3 |

- `mp4a.69` and `mp4a.6B` are MPEG-2 and MPEG-1 audio of any layer: MP4 states no layer, so MP2 sound in MP4 passes as MP3, as Media3 also takes it (its MimeTypes maps both object types to audio/mpeg).
- `FMVideo`: one video track of a listed codec, every sound track of a listed codec, no text track; `videoWidth` and `videoHeight` after the rotation: 90 and 270 swap them; `duration` in whole seconds.
- `FMVoice`: MP4 with one track, of sound, `mp4a.40.2`, `mp4a.40.5` or `mp4a.40.29`; `duration` in whole seconds.
- `FMFile`: any other file, and a file that `readMedia` refused with `MediaRefused`.
- `fileMedia`: `Nothing` until the core read the file; omitted from JSON when `Nothing`.

| JSON | Tagged form | Swift form |
|---|---|---|
| `FMVideo` | `{"type": "video", "videoWidth": 320, "videoHeight": 240, "duration": 2}` | `{"video": {"videoWidth": 320, "videoHeight": 240, "duration": 2}}` |
| `FMVoice` | `{"type": "voice", "duration": 2}` | `{"voice": {"duration": 2}}` |
| `FMFile` | `{"type": "file"}` | `{"file": {}}` |

Kotlin, ChatModel.kt: `CIFile.fileMedia: FileMedia?`, `sealed class FileMedia` with `Video(videoWidth, videoHeight, duration: Int?)`, `Voice(duration: Int?)` and `File`. Swift, ChatTypes.swift: `CIFile.fileMedia: FileMedia?`, `enum FileMedia: Decodable, Hashable` with `video(videoWidth:videoHeight:duration:)`, `voice(duration:)` and `file`; `CIFile.mediaSize: CGSize?` of `video`.

## 2. State machines

The reader in the sandbox (guest/media.c), one per instance:

| State | Input | Next |
|---|---|---|
| detect | first 8 bytes | MP4 when bytes 4–8 are ftyp, moov, mdat, free, skip, wide or pnot; Matroska when bytes 0–4 are the EBML magic; error otherwise |
| MP4 top level | a box header at `position` | moov: request it whole, up to 32 MiB, read it, done; any other box: `position` += its size; end of file: error "no MP4 header" |
| Matroska header | the EBML header element | DocType matroska or webm, or none: segment search; another: error |
| segment search | an element | Segment: children, `end` = its end or the end of the file; another: skipped |
| children | an element | Info or Tracks: request whole, read; Cluster, both read, or `end`: done; others skipped |
| done or error | | the record of the result or of the message |

In moov, each trak whose handler is vide, soun, or text, sbtl, subt, clcp or subp gives a track for each codec of its sample entries; in Tracks, each TrackEntry of type 1, 2 or 17 gives a track; a 33rd track is an error. Each state that needs bytes beyond its buffer returns a request: from the end of the buffer, or from the needed offset when it lies beyond, of at least 64 KiB and at most the rest of the file. The host feeds the requested bytes; a feed shorter than the request ends the file there.

A video item in the apps, any direction:

| State | Shown | Next |
|---|---|---|
| no file on the device | sender's picture, shape and length | file loaded, when the download completes |
| file loaded, `fileMedia` absent | sender's picture, shape and length | queued, when the item is shown and the file was not requested in this run of the app |
| queued | as above | reading, when the reads queued before it end |
| reading | as above | read, with the response of `/_read media`; failed, with an error |
| failed | as above | |
| read: `FMVideo` | sender's picture cropped to `videoWidth` x `videoHeight`; length `duration`, none when `Nothing` | playing, on play |
| read: `FMVoice` or `FMFile` | sender's picture, shape and length; a file from step 3 | |
| playing | the player, made on play | |

The requested files of each app are a set in memory, per remote host on desktop: a file is requested once in a run of the app, and a failed read is repeated after a restart. Each app reads one file at a time, off the main thread: Kotlin under a mutex on the IO dispatcher, iOS on a serial queue.

## 3. Flows

```mermaid
sequenceDiagram
  participant A as App
  participant Q as App's read queue
  participant C as Core
  participant H as Sandbox host
  participant G as Guest reader
  A->>Q: file 7, when shown, once in a run
  Q->>C: /_read media 7
  C->>C: item of file 7: a video or voice message, file loaded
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
  H-->>C: Media, or MediaRefused, or MediaUnfinished
  alt Media or MediaRefused
    C->>C: files.file_media = videoFileMedia or voiceFileMedia of Media, FMFile on MediaRefused
    C-->>Q: mediaRead with the chat item
    Q->>A: chat item updated in the model
  else MediaUnfinished
    C-->>Q: error, nothing stored
    Q->>A: the item stays failed until a restart
  end
```

## 4. Protocol and API

### Guest module

Exports of guest/media.c, one reader per instance:

| Export | Does |
|---|---|
| `media(size: u64) -> u32` | starts a reader of a file of `size` bytes; returns the step record |
| `buffer() -> u32` | the address where the bytes of the pending request are written, 0 when it cannot be allocated |
| `feed(written: u32) -> u32` | takes `written` bytes at that address, at most the request's length; returns the step record |

The step record, 1572 bytes of little-endian u32 fields and strings:

| Offset | Field |
|---|---|
| 0 | message: the address of the error, 0 without an error |
| 4 | length: of the request, 0 when the result follows |
| 8, 12 | offset of the request, low and high |
| 16 | container: 1 MP4, 2 Matroska |
| 20 | has_duration |
| 24, 28 | duration in milliseconds, low and high |
| 32 | track count, at most 32 |
| 36 + 48 × i | track i: kind (1 video, 2 audio, 3 text), width, height, rotation, codec of 32 bytes, NUL-terminated |

### Host

```c
int sandbox_media_open(uint64_t size, const sandbox_limits *limits, sandbox **session, sandbox_request *request, sandbox_media *media);
int sandbox_media_feed(sandbox *session, const uint8_t *data, uint32_t length, uint64_t deadline_ns, sandbox_request *request, sandbox_media *media);
```

- A request is accepted when it starts at or after the end of the previous one, ends within the file, and asks at most 32 MiB and 64 KiB; a result when its container is 1 or 2, its duration is at most 2^40 ms and present exactly with has_duration, it has at most 32 tracks, each of kind 1, 2 or 3, a video track has sizes 1 to 65535 and a rotation of 0, 90, 180 or 270, another track has zeros, and each codec is printable ASCII of 1 to 31 bytes; any other record is "invalid sandbox output".
- Each feed has its deadline and the budget 1 Mi plus 16 per byte fed; the memory limit is the session's.
- A feed is refused, "invalid argument", without a pending request or with more bytes than requested.

### Core API

| Command | Response | Errors |
|---|---|---|
| `/_read media <fileId>` (`APIReadMedia FileTransferId`) | `mediaRead {user, chatItem}` (`CRMediaRead`) | `commandError` for an item that is neither a video nor a voice message; `fileNotReceived` for a file that is not on the device; `fileInternal` "media not read: <message>" for `MediaUnfinished`; `exception` for an error reading the file from disk |

- The item is any chat item of the file, in any direction, whose file is loaded (`ciFileLoaded`) and has a path.
- The core reads the file at its path in the files folder, decrypted with its key and nonce when it has them, with `mediaReadLimits` of `ChatConfig`: 64 MiB of memory, 10 s for each part. A file whose moov follows its media data is decrypted from its start to the moov.
- The result is stored in `files.file_media` and returned in the item; each call reads the file again. `MediaRefused` is logged with its message and stored as `FMFile`; `MediaUnfinished` and an error reading the file from disk are the command's error, and nothing is stored, so the app reads the file again after a restart.
- The terminal view prints `video <width>x<height>, <duration> s`, `voice, <duration> s`, each without the duration when the file states none, and `file`.

## 5. Database

Migration `M20261206_file_media`, SQLite and PostgreSQL:

```sql
ALTER TABLE files ADD COLUMN file_media TEXT;
-- down
ALTER TABLE files DROP COLUMN file_media;
```

The column holds the string encoding of `FileMedia`, the same in every build: `video <width> <height>`, `voice`, each followed by ` <seconds>` when the duration is known, or `file`. The queries of chat items in Store/Messages.hs select `f.file_media` after `f.file_badge_status`, as text; a value that does not parse is read as `Nothing`, and the file is read again.

## 6. Changes by module

Step 2:

| Where | Change |
|---|---|
| hs-jpeg-turbo guest/media.c | the reader of section 2, with the exports of section 4 |
| hs-jpeg-turbo cbits/host.c, sandbox.h | `sandbox_media_open`, `sandbox_media_feed`, the checks of the step record; `sandbox_read_media` for tests, with records read in turn in one session |
| hs-jpeg-turbo src/Codec/Picture/Sandbox.hsc | the types of section 1 and `readMedia`; `readSandboxMedia` and `feedSandboxMedia` for tests |
| hs-jpeg-turbo .github/scripts/wasm-generate.sh, cbits/image-wasm.c, image-wasm.h | media.c compiled into the module; the module regenerated |
| cabal.project, scripts/nix/sha256map.nix | the package commit |
| Image.hs | `readMediaFile :: Limits -> CryptoFile -> IO (Either MediaError Media)`; an error of the key and nonce as `MediaUnfinished` |
| Messages.hs | `FileMedia`, its JSON and string encoding, `CIFile.fileMedia`, `videoFileMedia`, `voiceFileMedia`, `storedFileMedia` |
| Store/Messages.hs, Store/Files.hs | `f.file_media` in the item queries; `setFileMedia` |
| Store/SQLite/Migrations, Store/Postgres/Migrations, simplex-chat.cabal | the migration |
| Controller.hs, Library/Commands.hs, View.hs, Chat.hs | the command, its response, its view; `mediaReadLimits` of `ChatConfig` |
| Library/Internal.hs, Library/Subscriber.hs, Library/Commands.hs | `fileMedia = Nothing` where a file is made |
| bots/src/API/Docs | `FileMedia` among the types of the API; the command and its response in the lists of undocumented ones, as the apps use them |
| Kotlin: ChatModel.kt, SimpleXAPI.kt, CIVideoView.kt | the type; `readMedia`, once per file and remote host in a run, one at a time; the read `fileMedia` set on the item where the model has it, in the loaded items and as the chat's preview when the item is its last, and no item added; the box shape and length from `FMVideo`, the preview cropped to the box; the read when a video item with a loaded file and without `fileMedia` is shown |
| iOS: ChatTypes.swift, AppAPITypes.swift, SimpleXAPI.swift, CIVideoView.swift, ChatItemView.swift | the same; no length shown when the file states none; the player made on play, the sender's picture before it |
| docs/guide/send-messages.md | what a video shows before and after its file is downloaded |

Steps 3 to 9, at the level of design:

| Step | Where | Design |
|---|---|---|
| 3 | Kotlin: FramedItemView.kt, ChatItemView.kt, ChatPreviewView.kt, ChatView.kt; iOS: ChatItemView.swift, FramedItemView.swift, ChatItemClipShape.swift, ChatPreviewView.swift; docs/guide/send-messages.md | a video item of `FMFile` is rendered as a file item with the same file, to save or to open in another app: in the chat with the file item's frame, bubble tail and meta, in the chat list as a file; Kotlin: left out of the full-screen gallery; the iOS gallery has no videos |
| 4 | apps: CIVoiceView, voice players | the voice view reads voice items as the video view does, plays only `FMVoice`, shows its length, and shows others as files |
| 5 | Android VideoPlayer, RecAndPlay; iOS CIVideoView, AudioRecPlay, FullScreenMediaView | play waits for `fileMedia`, reading first when it is absent, and starts only for `FMVideo` or `FMVoice`; each player is made from a value only these give; Android: androidx.media3 exoplayer with an ExtractorsFactory of Mp4Extractor, FragmentedMp4Extractor and MatroskaExtractor and a RenderersFactory of video and audio renderers; voice through MediaPlayer, whose container reader runs in the media services; iOS: AVPlayer and AVAudioPlayer without automatic media selection; a CI check of the AVPlayer, AVAudioPlayer, AVAsset and AVPlayerItem call sites of the iOS app, as check-picture-decoders.py checks picture decoders |
| 6 | new `apps/multiplatform/helper` (C), cpp/desktop, VideoPlayer.desktop.kt, RecAndPlay.desktop.kt, Remote | the helper of the sequence below, one process per played file |
| 7 | iOS ImageUtils.swift; Android a Media3 Transformer; desktop the helper | H.264 at 2 Mbps, at most 1280x720 in the video's orientation, never enlarged; AAC 96 kbps; MP4 with moov first; iOS AVAssetReader and AVAssetWriter with a video composition in BT.709; Android Transformer with `Presentation` and the hardware H.264 encoder; desktop libx264 on Linux and Windows and VideoToolbox on macOS in the helper; a desktop pick that the helper cannot read is sent as a file; the first frame of a desktop pick from the helper; libVLC then only records voice |
| 8 | the same converters; ComposeView of both apps | no metadata written: AVAssetWriter `metadata = []`, Media3 InAppMp4Muxer with an empty metadata provider, FFmpeg `-map_metadata -1 -map_metadata:s -1 -map_chapters -1` with bitexact flags; one video and one audio track; rotation kept as the track matrix; the picker of "Choose file" says that files keep their name, location and dates |
| 9 | the Android emulator and the iOS simulator in GitHub Actions, then AWS Device Farm after approval | 1-minute 1080p and 4K videos, SDR and HDR, on a low-end and a high-end Android phone and iPhone: conversion time and battery; the read of a 1 GB encrypted video whose moov follows its media data |

The desktop helper of step 6:

| Part | Design |
|---|---|
| Decoding | FFmpeg's mov and matroska demuxers; the h264, hevc, vp8, vp9, aac, opus, vorbis and mp3 decoders and dav1d; swscale to RGBA; swresample to 48 kHz stereo 16-bit PCM; the mov muxer and libx264 for step 7 |
| File | the core's reader of a file of a chat item with random access: `open(path, key, nonce)`, `read(handle, offset, length)`; file byte o is keystream byte 32 + o, as the first 32 bytes of the XSalsa20 stream are the Poly1305 key (`sbInit_` in simplexmq Crypto/Lazy.hs); a new simplexmq function starts the keystream at block (32 + o) / 64, as crypton's XSalsa offers no block counter; the Poly1305 tag checked only on whole reads; on a desktop linked to a phone, the copy in remoteHostsFolder with the phone's key and nonce |
| Pipe | requests of file parts from the helper; play, pause, seek and stop from the app; first the helper's report of each restriction in place |
| Shared memory | a ring of RGBA frames with their times and a ring of PCM; the app plays the PCM with javax.sound and draws the frame whose time the sound has reached |
| Linux | required: `PR_SET_NO_NEW_PRIVS`, a seccomp filter of the calls it needs, rlimits of memory and CPU; optional, reported apart: user, mount, network and IPC namespaces where the kernel allows them, Landlock without file access where the kernel has it; started by the app's native code with posix_spawn, the pipe and the memfd moved to descriptors 3 and 4 by file actions, every descriptor above 4 closed by the helper with close_range before its restrictions |
| macOS | a helper executable per played file, started with posix_spawn and `POSIX_SPAWN_CLOEXEC_DEFAULT`, the pipe and the shared memory moved to descriptors 3 and 4 by file actions; required: `sandbox_init` with a deny-default profile that allows only the services VideoToolbox needs, measured in CI and tested on each macOS runner of CI and on the oldest macOS that the desktop app supports |
| Windows | required: an AppContainer without capabilities; win32k system calls disabled; dynamic code and image loads restricted; `PROC_THREAD_ATTRIBUTE_HANDLE_LIST` with only the pipe and the section; access entries of the AppContainer on the helper's files; a job object with limits of memory, processes and UI |
| Restriction failed | a missing report of a required restriction shows the video as a file (Q1); an optional one missing is logged |
| Play | an item of `FMVideo` or `FMVoice`, and an item whose read failed, such as on a desktop linked to a phone whose core has no `/_read media` |
| libVLC | the decoding in VideoPlayer.desktop.kt at the making of a player (`setPreviewAndDuration`, `getBitmapFromVideo`) moves to the helper, and with it the length that libVLC sets after a play, shown in place of the core's until this step; libVLC stays to record voice and, until step 7, to preview the user's own picked videos |
| Limits | the memory and time of the helper measured on each package before they are set (D12) |

```mermaid
sequenceDiagram
  participant U as User
  participant A as Desktop app
  participant C as Core
  participant H as Helper
  U->>A: play
  A->>C: open the file of the item
  A->>H: start, with a pipe and shared memory
  H-->>A: report of each restriction in place
  alt a restriction missing
    A->>U: the video as a file
  else all in place
    loop while playing
      H->>A: request offset, length
      A->>C: read(handle, offset, length)
      C-->>A: decrypted bytes
      A->>H: bytes
      H->>A: frames and PCM in shared memory
      A->>U: PCM played, frames drawn at the time of the sound
    end
    U->>A: stop
    A->>H: stop, then the process ends
  end
```

## 7. Tests

CI patterns of the core tests: `/SimpleX chat client/file tests/media of videos and voice messages/`, `/File media/`, `/Schema dump/`, `/Bot API docs/`, `/Save query plans/`; with PostgreSQL also `/Postgres schema dump/`.

| Rule | Step | Test |
|---|---|---|
| R1 | 2 | package: `unit_mediaModuleOutputChecks` (each check of the step record, with an accepted record beside each refused one, two records in one session, a request of 32 MiB and 64 KiB and one byte more in a 1 GiB file), `unit_mediaFeedRefusals` (a feed without a pending request, a feed beyond the request), `unit_mediaRefusals` (errors, the memory limit, a file shorter than its size, each as `MediaRefused`), `unit_mediaUnfinished` (a passed deadline as `MediaUnfinished`, the same file read within the deadline), `unit_mediaInvalidLimits`; core: the read of received and sent files and of notes, and "read the media again after a read that did not finish" (an error, nothing stored, the file read after a restart); Kotlin and iOS: the read of a sent video when shown |
| R2 | 2 | package: `unit_mediaMp4`, `unit_mediaMp4HeaderAfterData` (moov after 8 MiB of mdat read with less than 256 KiB requested), `unit_mediaMp4Rotation` (the matrices of Media3's rotations, mirrored ones, and others read as 0), `unit_mediaMp4Duration`, `unit_mediaMp4SampleEntries`, `unit_mediaTracks`, `unit_mediaMp4RepeatedEntries` (one track for the entries of one codec in a trak), `unit_mediaMatroska` (display units, projection), `unit_mediaMatroskaAac` (the audio object types of CodecPrivate); core: `/File media/`, and "read the shape and length of received videos" with tests/fixtures/vlc h264.mp4, rotated.mp4, h264.mov and vp9.webm received plain and encrypted, `/_read media` printing their size and length, the stored values, a stored value that does not parse read again, a deleted file giving an error; the responses recorded in tests/fixtures/api/files, received-video.json and read-media.json |
| R2, R3 | 2 | Kotlin `VideoMediaTest`, on the recordings: the read applied to the listed item; the box laid out at the shape of `FMVideo` with its length, at the preview's shape with the sender's length before the read, without a length when the file states none; a read for a shown video with a loaded file and without `fileMedia`, received or sent, none for items with it or not downloaded; a file read once in a run, also after an error; one file read at a time; the read of an item absent from the loaded items of the open chat adding nothing; the read changing only the media of a loaded item. iOS `VideoMediaTests`: the same, except the shown length, and with no notification; no player made for a shown downloaded video before play. Snapshot previews: `CIVideoView.PreviewCIVideoView` on desktop and `CIVideoView` on iOS, a video before download and a portrait video read with a landscape preview |
| R4 | 2, 3 | core: `/File media/` with each listed codec in each container, two video tracks, a second sound track of another codec, a text track, MP4 codec names in Matroska, Matroska AAC without or with an unlisted object type, legacy AAC CodecIDs and MP2; "read the media of videos and voice messages in notes" with hevc.mp4, av1.mp4, vp8.webm played and h263.3gp, mpeg1.mpg, other.flv, mpeg4.avi and h264.mkv (AC-3) as files; step 3: Kotlin `VideoMediaTest` and iOS `VideoMediaTests`, on the recordings: the item of mpeg4.avi read as `FMFile` rendered pixel for pixel as a file message with the same file, in the chat in both layouts with its bubble tail and in the chat list, the item of h264.mp4 read as `FMVideo` rendered otherwise; Kotlin: the item of `FMFile` left out of the full-screen gallery |
| R5 | 2, 4 | core: `/File media/` (AAC profiles, Opus, MP3, two tracks, video beside the sound, Matroska) and the notes test (voice.m4a as a voice message, h264.mp4 as a voice message, voice.m4a as a video); step 4: the voice view plays only `FMVoice` |
| R6 | 5 | Kotlin and iOS replay tests that no player is made for an item without `FMVideo` or `FMVoice`; the CI check of the iOS player call sites; Android: an instrumented test in android-emu that Media3 refuses a file of another container |
| R7 | 6 | per OS in CI, the helper started by the app's code: opening a file, a socket, /dev/dri on Linux and a D3D device on Windows, and a win32k call, each failing; a descriptor of the app other than the pipe and the shared memory, used from the helper, failing; the helper's restriction report, a missing required restriction shown as a file; on macOS, these on each runner of CI; playback of the fixture videos with frames and PCM compared; core: reads of an encrypted file at random offsets and lengths equal to the plain bytes, and a changed byte refused on a whole read |
| R8, R9 | 7, 8 | each converter on tests/fixtures/vlc and on files with location, ©xyz, udta, meta, chapters and creation times: the output's size at most 1280x720, its bitrate, and the absence of each metadata item, read back by the core's sandbox and by ffprobe in CI |
| R8, R12 | 7 | for ep, per platform: frames of a few videos side by side, the original, the converted output and, on iOS, today's 640x480 export, with the file sizes and an SSIMULACRA2 score per frame as a guide |
| R12 | 6, 7 | the encoder's bytes against master's: the image sandbox's `testPreparedPictures` (tests/fixtures/prepared-pictures.json, `cChatResizeImageFileUri` with limit 14000); here: the preview of the first frame of each video of tests/fixtures/vlc, made by the same call as a picture's preview and equal byte for byte to the preview that the base branch ep/image-sandbox-all makes from that frame, in each app |
| R10 | 9 | the measurements of step 9, desktop included: conversion time per minute on each desktop package |
| R11 | 2 | package: `unit_moduleExports`, the exports of the module equal to those of the picture decoders and the media reader; the host accepts decoded pixels only of the picture formats, and `Media` holds none |

## 8. Order of work

```mermaid
flowchart LR
  S2["2: read after download"] --> S3["3: formats"] --> S4["4: voice"] --> S5["5: phones check first, Media3"] --> S6["6: desktop helper"] --> S7["7: 720p at 2 Mbps"] --> S8["8: picture, sound, rotation"] --> S9["9: measured on phones"]
```

This work lands after the image sandbox (D11). Each step is a series of commits on `ep/video-sandbox` of simplex-chat and, where the sandbox changes, of hs-jpeg-turbo: the tests first, shown failing in CI, then the change; each step is reviewed before the next. The core's mapping of R4 and R5 to `FileMedia` is in step 2; steps 3 and 4 change the apps only.
