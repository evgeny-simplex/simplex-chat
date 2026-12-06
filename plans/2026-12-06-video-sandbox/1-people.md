# Video sandbox

Part 1 of the plan, for people. Decisions: [2-decisions.md](2-decisions.md). Specification: [3-spec.md](3-spec.md). Open questions: [questions.md](questions.md). It follows [the image sandbox](../2026-11-29-image-sandbox-apps.md), in which the core decodes every picture from others in its WebAssembly sandbox.

## 1. Problem

A received video shows the picture and the length that its sender chose, so a group member cannot tell its real length and shape before playing it. Videos and voice messages from others are played with the same code and rights as the rest of the app. Videos sent from Android and desktop keep their full size, so a minute of phone video is 60 to 400 MB, with the location, device and dates they were recorded with.

## 2. User stories

| | Who, when | Outcome |
|---|---|---|
| U1 | A member of a chat, after a video from others is downloaded | Sees its real length and shape; the sender's picture stays as its preview |
| U2 | A member who receives a video in a format that is not played in the chat | Sees it as a file, to save or to open in another app |
| U3 | A member who receives a voice message | It plays when it is AAC in M4A, as the apps record it; another file shows as a file |
| U4 | An Android or iOS user who plays a received video or voice message | The phone's player plays it after the core has read it; the Android player receives fixes |
| U5 | A desktop user who plays a received video or voice message | It plays in the chat, decoded in a separate process that the operating system restricts |
| U6 | A user who sends a video, on any platform | It is sent as 720p at 2 Mbps, about 16 MB per minute |
| U7 | A user who sends a video | Recipients get only its picture, sound and rotation; a file sent as a file stays exact, and the file picker says so |
| U8 | The team, before a release | Knows the time and battery that converting a video takes on low-end and high-end phones |

## 3. Product surface

![A received video before and after download](images/1-01-received-video.svg)

| Where | Before | After | Step |
|---|---|---|---|
| A received video, before download | the sender's picture, shape and length | unchanged | |
| A received video, after download | the sender's picture, shape and length; on iOS and desktop the player's length once it opens the file | the video's shape and length as the core read them; the sender's picture fills that shape, cropped; no length when the file states none | 2 |
| A received video in another format, or one the core cannot read | played where the platform plays it | a file, with its name and size | 3 |
| A received voice message that is not AAC in M4A | played where the platform plays it | a file | 4 |
| Playing a received video on Android | ExoPlayer 2.19.1 | Media3, with the MP4 and Matroska readers only | 5 |
| Playing a received video or voice message on desktop | libVLC in the app | a helper process, the frames drawn and the sound played by the app | 6 |
| Sending a video | iOS 640x360; Android and desktop the original file | 720p at 2 Mbps from every app | 7 |
| Sending a video | Android and desktop: location, device and dates; iOS: the recording date | picture, sound and rotation only | 8 |
| The file picker | | says that files keep their name, location and dates | 8 |

## 4. Flows

U1, a received video:

```mermaid
sequenceDiagram
  participant U as Member
  participant A as App
  participant C as Core
  participant S as Core's sandbox
  A->>U: sender's picture, shape and length
  U->>A: tap, or automatic download up to 1 MB
  C-->>A: file received
  A->>C: read the video
  C->>S: parts of the file, decrypted
  S-->>C: duration, tracks, sizes, rotation
  C-->>A: the item with its shape and length, kept with the file
  A->>U: the video's shape and length, the sender's picture cropped to it
```

## 5. Principles and rules

| | Rule |
|---|---|
| R1 (U1, U2, U3, U4, U5) | Videos and voice messages from others reach no decoder in the app's own process: their containers are read only in the core's sandbox, and they are decoded by the phone's media services or, on desktop, by a separate process that the operating system restricts. |
| R2 (U1) | After download, a video shows the shape and length that the core read; before, the shape and length that its sender wrote. |
| R3 (U1) | The preview is the sender's picture, cropped to the shape that the core read. |
| R4 (U2) | Only MP4/MOV and WebM/MKV with H.264, HEVC, VP8, VP9 or AV1 video and AAC, Opus, Vorbis or MP3 sound play in the chat; any other video, and one the core cannot read, shows as a file. |
| R5 (U3) | A voice message from others plays only as AAC in M4A without video; any other shows as a file. |
| R6 (U4) | On Android and iOS, a received video or voice message reaches the platform player only after the core read it within R4 or R5; Android plays with Media3 given only the MP4 and Matroska readers. |
| R7 (U5) | On desktop, videos and voice messages from others are decoded in a helper process that the operating system restricts to its pipe and shared memory, without the GPU on Linux and Windows and with VideoToolbox on macOS when the restricted helper may use it; the core passes it the file as a stream, without a decrypted copy on disk. |
| R8 (U6) | Every app converts a sent video to H.264 and AAC in MP4, at most 1280x720 in its orientation, never enlarged, at 2 Mbps. |
| R9 (U7) | A sent video keeps only its picture, sound and rotation; a file is sent byte for byte, and the file picker says that files keep their name, location and dates. |
| R10 (U8) | The time and battery of conversion are measured on low-end and high-end phones before release. |
| R11 (U1, U4, U5) | Video playback is never decoded in WebAssembly; the sandbox reads containers. |

## 6. System design

```mermaid
flowchart LR
  X["XFTP download"] --> F["received file,<br>encrypted on disk"]
  V["app: received video"] -->|"/_read media"| C["core"]
  C -->|"parts of the file, decrypted"| S["sandbox:<br>MP4 and Matroska reader"]
  S -->|"duration, tracks,<br>sizes, rotation"| C
  C -->|"files.file_media"| D["database"]
  C -->|"chat item with fileMedia"| V
  V -->|"play, Android"| M["Media3: MP4 and<br>Matroska readers,<br>MediaCodec services"]
  V -->|"play, iOS"| P["AVPlayer"]
  V -->|"play, desktop"| H["restricted helper:<br>FFmpeg, dav1d"]
  C -->|"file as a stream"| H
  H -->|"frames and sound,<br>shared memory"| V
  O["app: sent video"] -->|"720p, 2 Mbps,<br>picture, sound, rotation"| E["Media3 Transformer, AVAssetWriter,<br>helper with libx264 or VideoToolbox"]
```

## 7. Core types

```haskell
-- what the core read from a received file, kept with the file and sent to the apps in its chat item
data FileMedia
  = FMVideo {videoWidth :: Int, videoHeight :: Int, duration :: Maybe Int} -- shape after rotation, seconds
  | FMUnreadable

data CIFile d = CIFile {..., fileMedia :: Maybe FileMedia} -- Nothing until read
```

```
/_read media <fileId>  ->  mediaRead {user, chatItem}
```
