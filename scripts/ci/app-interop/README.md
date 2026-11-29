# Desktop and Android apps talking to each other

`.github/workflows/app-interop.yml` takes three app builds of earlier runs, the desktop app for Linux x86-64 and the debug APKs for arm64-v8a and armeabi-v7a, and runs them together on one GitHub runner (Ubuntu 24.04): the desktop app on a virtual display, both APKs in one Android emulator. The apps connect and exchange messages through their UIs, each step is checked from the text on screen, and the run uploads a video of both screens side by side.

## Running it

It is started by hand only, on any branch: in the Actions tab, `app-interop` → Run workflow, or

```sh
gh workflow run app-interop.yml --repo <owner>/simplex-chat --ref <branch> -f desktop-run=<run id> -f arm64-run=<run id> -f armv7a-run=<run id>
```

| Input | Default | Value |
|---|---|---|
| `desktop-repository` | `simplex-chat/simplex-chat` | the repository of the run that uploaded `desktop-app` (desktop-linux) |
| `desktop-run` | required | that run's id |
| `arm64-repository` | `simplex-chat/simplex-chat` | the repository of the run that uploaded `android-app` (android-emu) |
| `arm64-run` | required | that run's id |
| `armv7a-repository` | `simplex-chat/simplex-chat` | the repository of the run that uploaded `android-app-armeabi-v7a` (android-emu with `armv7a`) |
| `armv7a-run` | required | that run's id |

The job's `GITHUB_TOKEN` downloads the artifacts, also from a public repository other than its own. A run of build.yml for a pull request uploads all three, as its android-emu and desktop-linux jobs do. The step "Read the APKs" fails when an APK has native code for another ABI, or when both APKs have one package, as the second would replace the first: android-emu builds the armeabi-v7a APK as `chat.simplex.app.debug`, the arm64-v8a one as `chat.simplex.app`.

## The scenario

`interop-test.sh` drives the apps with the `ui` helpers of [desktop-linux](../desktop-linux/README.md) and [android](../android/README.md), and onboards each app with their smoke tests (`onboarding`), with the profiles Desktop, Arm64 and Armv7a. Links go from one app to another through the harness: the desktop app copies its link to the clipboard of the virtual display, Armv7a shows its link in its accessibility tree; the harness opens a link in an Android app with a VIEW intent (`ui open`) and pastes one into the desktop app's search field (`ui paste`).

```mermaid
sequenceDiagram
  participant D as Desktop
  participant H as harness
  participant A as Arm64
  participant V as Armv7a
  Note over D,V: onboarding of each app
  D->>H: 1-time link, from the clipboard
  H->>A: VIEW intent with the link
  A->>D: Open new chat, Connect
  D->>A: hi Arm64 from Desktop
  A->>D: hi Desktop from Arm64
  V->>H: 1-time link, from the accessibility tree
  H->>D: the link pasted into the search field
  D->>V: Open new chat, Connect
  D->>V: hi Armv7a from Desktop
  V->>D: hi Desktop from Armv7a
  D->>A: invitation to the group Interop
  D->>V: invitation to the group Interop
  A->>D: Join
  V->>D: Join
  D->>A: group hi from Desktop, also to Armv7a
  A->>V: group hi from Arm64, also to Desktop
  V->>D: group hi from Armv7a, also to Arm64
```

Every check is fatal: the first that fails stops the test, after a screenshot of each screen. The checks are listed in `checks.txt` and the job summary. Before an app sends, the test waits for its compose field to show exactly "Message", the placeholder that a contact not yet ready or a group not yet joined replaces.

## The emulator

One emulator runs both APKs, with the Google APIs x86_64 system image of API 30 (`install-sdk.sh <sdk dir> 30`), whose ARM translation runs both arm64-v8a and armeabi-v7a code; the image of API 34 that android-emu uses runs arm64-v8a only. The emulator shows one app at a time: the harness brings an app to the front (`ui front`) before it acts in it, and `UI_PACKAGE` selects the app that `ui` drives. Heads-up notifications are off, so that one app's notification does not cover the other.

## The video

`record.sh start` records in the background, from before onboarding: the virtual display with ffmpeg (`x11grab`, 10 frames per second), once it answers, and the emulator's screen at 540x1200 with the emulator console's `screenrecord`, in segments of 175 s. `record.sh stop` places each recording on one timeline by its start time and writes the video of both side by side, and each half alone. Below both halves, `captions.py` draws three lines: the desktop app's latest step, the latest step in the emulator with its app's name, Arm64 or Armv7a, which tells the app in front, and the latest check; each from the time in its log.

## Results

The artifact `app-interop`, kept 14 days:

- `video/interop.mp4`: the desktop app and the emulator side by side, with the captions; `video/desktop.mp4`, `video/emulator.mp4`: each alone; the recorders' logs;
- `desktop/`, `arm64/`, `armv7a/`: each app's numbered screenshots with the text read from them (and, on Android, the accessibility tree), `steps.log`, `app.log` (the desktop app's output, or logcat), the smoke test's `checks.txt`;
- `checks.txt`: the interop checks with their UTC times; `emulator.log`.

A run takes 16 to 21 minutes: 2 to set up the tools, the builds and the emulator, 12 to 16 for the test, 2 to 3 for the videos.

## Known limits

- The emulator uses about 1.5 of the runner's 4 CPUs, and OCR slowed 5 to 10 times beside it with tesseract's default OpenMP threads; the job runs tesseract on one thread (`OMP_THREAD_LIMIT=1`), which makes desktop onboarding take 2 minutes instead of 5.
- OCR reads an icon before a text as one or two short words, such as "9 Message" or "0 g Message", and the right pane's contacts next to their avatars, such as "Cc Arm64": the test compares a text exactly after leading words of at most two letters or digits, and finds a contact below "Select contacts" in that pane's column, as the chat list has the same names.
- The desktop window, 1366x738 on the 1440x900 display, shows the members to invite only after its right pane is scrolled down.
