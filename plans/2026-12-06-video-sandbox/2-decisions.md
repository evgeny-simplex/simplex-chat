# Video sandbox: decisions

The user's decisions, each with the words it follows. They were made from 4 to 7 December 2026, in the SimpleX group of the session and on the page of questions of this item; a choice on that page is quoted as the option chosen.

## Scope

### D1. Playback outside WebAssembly
- Decision: video playback is not decoded in WebAssembly.
- Date: 2026-12-06
- Words: on full playback decoded in WebAssembly: "I think it's a bad idea".
- Shapes: R11

### D2. Sent videos
- Decision: resizing sent videos and removing their metadata are part of this item.
- Date: 2026-12-06
- Words: "another problem related to videos is recising sent videos and metadata removal - I'd add it to scope, as users are very annoyed they can't"
- Shapes: R8, R9

## Players

### D3. Desktop: a separate process restricted by the operating system
- Decision: the desktop app decodes videos from others in a separate process, which the operating system restricts; the app draws its frames and plays its sound.
- Date: 2026-12-06
- Words: "on desktop we can start another process, and then we are all good - right?"; after the answer that the process must also be restricted by the operating system: "ok, that's the plan then".
- Shapes: R1, R7

### D4 (Q1). Phones: the platform players
- Decision: Android and iOS play with the platform players, and the reading of the file inside the app by the platform players is accepted; Android moves to Media3; the core's sandbox reads each file first and refuses formats outside D6.
- Date: 2026-12-06
- Words: option (a): "Accept. Android moves to Media3; the core's sandbox reads each file first and refuses formats outside Q3's list."
- Shapes: R1, R4, R6

### D5 (Q2). Desktop helper without the GPU
- Decision: no GPU in the desktop helper on Linux and Windows; VideoToolbox on macOS, if the helper may use it; libx264 for sending on Windows and Linux.
- Date: 2026-12-06
- Words: option (a): "No GPU in the helper on Linux and Windows; VideoToolbox on macOS, if the helper may use it."
- Shapes: R7, R8

## Received videos and voice messages

### D6 (Q3). Formats played in the chat
- Decision: MP4/MOV and WebM/MKV with H.264, HEVC, VP8, VP9 or AV1 video and AAC, Opus, Vorbis or MP3 sound play in the chat; any other video shows as a file to save.
- Date: 2026-12-06
- Words: option (a): "Play only MP4/MOV and WebM/MKV with H.264, HEVC, VP8, VP9 or AV1 video and AAC, Opus, Vorbis or MP3 sound; show any other video as a file to save."
- Shapes: R4

### D7 (Q4). The preview of a received video
- Decision: the sender's picture stays; after download the core's sandbox shows the true duration, size and orientation; the desktop helper gives the first frame on play.
- Date: 2026-12-06
- Words: option (a): "The sender's picture stays; after download the core's sandbox shows the true duration, size and orientation; the desktop helper gives the first frame on play."
- Shapes: R2, R3

### D8. Voice messages
- Decision: voice messages from others are processed as videos: read by the core's sandbox, AAC in M4A only, played by the platform players on phones and by the restricted helper on desktop; no new content type for sound.
- Date: 2026-12-06
- Words: "voice files should be treated as insecure as videos, and processed in the same way. There is no guarantee they were recorded in the app. No need to add \"sound\" content type, but processing should be secure."
- Shapes: R5, R6, R7

## Sent videos

### D9 (Q5). What a sent video keeps
- Decision: sent videos keep only picture, sound and rotation, always, on every platform; files stay byte-exact, and the file picker says that files keep their name, location and dates.
- Date: 2026-12-06
- Words: option (a): "Videos keep only picture, sound and rotation, always, on every platform. Files stay byte-exact, and the file picker says that files keep their name, location and dates."
- Shapes: R9

### D10 (Q6). The size of sent videos
- Decision: every sent video is 720p at 2 Mbps, without a choice.
- Date: 2026-12-06
- Words: option (b): "Fixed 720p, without a choice."; "720p 2mb is fine, but how will you achieve that?"
- Shapes: R8

## Order and measurement

### D11. After the image sandbox
- Decision: this work lands after the image sandbox.
- Date: 2026-12-06
- Words: "it's related to image sandbox, so should land first"
- Shapes: the order of work in 3-spec.md

### D12. Measured before limited; Device Farm treated as paid
- Decision: a limit, such as the memory and time of the desktop helper, is measured before it is set; AWS Device Farm is treated as paid.
- Date: 2026-12-04 to 2026-12-06
- Words: "Measure before limiting."; on AWS Device Farm: "Treat free as paid, it's expensive".
- Shapes: R7, R10

### D13. Video previews and the assessment of sent videos
- Decision: a video's preview is made by the image preview encoder unchanged; the conversion of sent videos is assessed by eye, as no encoder baseline exists.
- Date: 2026-12-07
- Words: "Video previews are just previews. If correct image is chosen, and preview encoder is correct - which was the most challenging part as previews are small - video previews will automatically be correct too. Video encoding today is not too optimized - it's platform encoder on iOS and no encoder on android, so we have no baseline to compare with, with just need to visually assess the degradation."
- Shapes: R8, R12
