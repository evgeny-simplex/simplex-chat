# Video sandbox

Part 1 of the plan, for people. Decisions: [2-decisions.md](2-decisions.md). Specification: [3-spec.md](3-spec.md). Open questions: [questions.md](questions.md). It follows [the image sandbox](../2026-11-29-image-sandbox-apps.md), in which the core decodes every picture from others in its WebAssembly sandbox.

## 1. Problem

A received video shows the picture and the length that its sender chose, so a group member cannot tell its length and shape before playing it. Videos and voice messages from others are to be decoded only where the operating system limits what the decoder reaches. Videos sent from Android and desktop keep their full size, so a minute of phone video is 60 to 400 MB, with the location, device and dates they were recorded with.

## 2. User stories

| | Who, when | Outcome |
|---|---|---|
| U1 | A member of a chat, after the file of a video is downloaded, forwarded or sent | Sees the length and shape that its file states; the sender's picture stays as its preview until it plays |
| U2 | A member who receives a video in a format that is not played in the chat | Sees it as a file, to save or to open in another app |
| U3 | A member who receives a voice message | It plays when it is one AAC track in M4A, as the apps record it; another file shows as a file |
| U4 | An Android or iOS user who plays a video or voice message | The phone's player plays it after the core has read it; the Android video player receives fixes |
| U5 | A desktop user who plays a video or voice message | It plays in the chat, decoded in a separate process that the operating system restricts |
| U6 | A user who sends a video, on any platform | It is sent as 720p at 2 Mbps, about 16 MB per minute |
| U7 | A user who sends a video | Recipients get only its picture, sound and rotation; a file sent as a file stays exact, and the file picker says so |
| U8 | The team, before a release | Knows the time and battery that converting and reading a video take on low-end and high-end phones |

## 3. Product surface

![A video before and after its file is downloaded](images/1-01-received-video.svg)

| Where | Before | After | Step |
|---|---|---|---|
| A received video, before download | the sender's picture, shape and length | unchanged | |
| A video whose file is on the device: received, forwarded or sent | the sender's picture, shape and length; on iOS, for a file stored without encryption or decrypted in this run, the player's first frame and length | the shape and length that the file states, as the core read them; the sender's picture fills that shape, cropped, until the video plays; no length when the file states none | 2 |
| A video whose file the core could not open, such as a deleted file, or whose read did not finish, such as when the device lacked memory or the app was suspended | the sender's picture, shape and length | unchanged until the app restarts, then read again | 2 |
| A video in another format, or one the core cannot read | played where the platform plays it | a file, with its name and size | 3 |
| A voice message that is not one AAC track in M4A | played where the platform plays it | a file | 4 |
| Playing a video on Android | ExoPlayer 2.19.1 | Media3, with the MP4 and Matroska readers only | 5 |
| Playing a voice message on Android | MediaPlayer | MediaPlayer, after the core's check | 5 |
| Playing a video or voice message on desktop | libVLC in the app | a helper process, the frames drawn and the sound played by the app | 6 |
| Sending a video | iOS at most 640x480; Android and desktop the original file | 720p at 2 Mbps from every app | 7 |
| Sending a video | Android and desktop: location, device and dates; iOS: the recording date | picture, sound and rotation only | 8 |
| The file picker | | says that files keep their name, location and dates | 8 |

## 4. Flows

U1, a video whose file is downloaded:

```mermaid
sequenceDiagram
  participant U as Member
  participant A as App
  participant C as Core
  participant S as Core's sandbox
  A->>U: sender's picture, shape and length
  U->>A: tap, or automatic download up to 1 MB
  C-->>A: file received
  A->>C: read the video, one file at a time
  C->>S: parts of the file, decrypted
  S-->>C: container, duration, tracks, codecs, sizes, rotation
  C-->>A: the item with its shape and length, kept with the file
  A->>U: the shape and length of the file, the sender's picture cropped to it
  U->>A: play
  A->>U: the player, made only now
```

## 5. Principles and rules

| | Rule |
|---|---|
| R1 (U1, U2, U3, U4, U5) | Every received or forwarded video and voice message whose file the app did not make is read first in the core's sandbox. It is decoded on Android in the MediaCodec services, on iOS by AVFoundation, as D4 accepts, and on desktop in a helper process that the operating system restricts. A video that the user picks is converted before it is sent (R8): on Android and iOS by the platform in the app process, as picked pictures in formats that the image sandbox does not decode are; on desktop in the helper. |
| R2 (U1) | After its file is on the device, a video shows the shape and length that the file states, as the core read them; before, the shape and length that its sender wrote. |
| R3 (U1) | The preview is the sender's picture, cropped to the shape that the core read, until the video plays; no player is made for a video before it plays. |
| R4 (U2) | Only MP4/MOV and WebM/MKV with one video track of H.264, HEVC, VP8, VP9 or AV1 and sound tracks of AAC, Opus, Vorbis or MP3 play in the chat; any other video, one with a text track, and one the core cannot read, shows as a file. |
| R5 (U3) | A voice message plays only as one AAC track in M4A, without other tracks; any other shows as a file. |
| R6 (U4) | On Android and iOS, a video or voice message reaches the platform player only after the core read it within R4 or R5; Android plays videos with Media3 given only the MP4 and Matroska readers, and voice messages with MediaPlayer. |
| R7 (U5) | On desktop, videos and voice messages are decoded in a helper process per played file that the operating system restricts to the pipe and the shared memory it inherits, without the GPU on Linux and Windows and with VideoToolbox on macOS when the restricted helper may use it; the core passes it the file in parts, without a decrypted copy on disk. |
| R8 (U6) | Every app converts a sent video to H.264 and AAC in MP4, at most 1280x720 in its orientation, never enlarged, at 2 Mbps. |
| R9 (U7) | A sent video keeps only its picture, sound and rotation; a file is sent byte for byte, and the file picker says that files keep their name, location and dates. |
| R10 (U8) | The time and battery of conversion, and the time of reading a large encrypted video, are measured on low-end and high-end phones before release. |
| R11 (U1, U4, U5) | Video playback is never decoded in WebAssembly; the sandbox reads containers. |
| R12 (U6, U7) | The preview of a sent video is the picture taken from it, made by the image preview encoder unchanged; for the same picture its bytes equal those of the current release. The conversion of R8 is assessed by eye against the original (D13). |

## 6. System design

```mermaid
flowchart LR
  X["XFTP download, forward, send"] --> F["file on the device,<br>encrypted or plain"]
  V["app: video or voice item"] -->|"/_read media, one at a time"| C["core"]
  C -->|"parts of the file, decrypted"| S["sandbox:<br>MP4 and Matroska reader"]
  S -->|"container, duration, tracks,<br>codecs, sizes, rotation"| C
  C -->|"files.file_media"| D["database"]
  C -->|"chat item with fileMedia"| V
  V -->|"play, Android"| M["Media3: MP4 and<br>Matroska readers,<br>MediaCodec services"]
  V -->|"play, iOS"| P["AVPlayer, AVAudioPlayer"]
  V -->|"play, desktop"| H["restricted helper:<br>FFmpeg, dav1d"]
  C -->|"file parts, random access"| H
  H -->|"frames and sound,<br>shared memory"| V
  O["app: sent video"] -->|"720p, 2 Mbps,<br>picture, sound, rotation"| E["Media3 Transformer, AVAssetWriter,<br>helper with libx264 or VideoToolbox"]
```

## 7. Core types

```haskell
-- what the core read from a file, kept with the file and sent to the apps in its chat item
data FileMedia
  = FMVideo {videoWidth :: Int, videoHeight :: Int, duration :: Maybe Int} -- plays: shape after rotation, seconds
  | FMVoice {duration :: Maybe Int} -- plays: seconds
  | FMFile -- shows as a file

data CIFile d = CIFile {..., fileMedia :: Maybe FileMedia} -- Nothing until read
```

```
/_read media <fileId>  ->  mediaRead {user, chatItem}
```
