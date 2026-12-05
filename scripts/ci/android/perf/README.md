# Android performance measurement

`.github/workflows/android-perf.yml` measures where the Android app spends its time, in an emulator configured as a low-end phone, for the release builds that `config.json` lists. It runs on pushes to `ep/perf-*` branches of a fork.

## Jobs

| Job | Does |
|---|---|
| `plan` | reads `config.json`, finds an earlier backend build |
| `backend` | `build-backend.sh`: the CLI of the branch, and the SMP and XFTP servers of the simplexmq commit that cabal.project pins; skipped when reused |
| `apk` | per build and ABI: the measured commit checked out, its core library from an earlier android-emu run, `build-apk.sh`: the unsigned release APK as a released one is built, with R8 for `"minify": "r8"`; skipped when reused |
| `measure` | per device: `seed.sh`, the emulator (`install-sdk.sh`, `emulator.sh`), `run.sh` |

## Data

`seed.sh` makes media (`media.sh`), starts the servers (`servers.sh`) and two CLI clients with the WebSocket API (`clients.sh`), and `seed.mjs` creates through them: the user Sam with 40 contacts, each with a few messages; three small groups; the group Hiking with 1,200 messages from six members, with texts of every length, markdown, link previews, replies, photos and voice messages, the files received through the XFTP server and encrypted on receipt. All chats are read except the last few messages. Sam's databases become the app's.

## Scenario

`run.sh` installs the first build, goes through onboarding, replaces the app's databases with the seeded ones (`device.sh`), starts the app once, and saves the app's data and the servers' and peers' state. Every pass starts from that state. Per build: a pass after the install, then the app compiled as Android does overnight (speed-profile), a timing pass and a profile pass. `scenario.sh` lists the steps and how each is captured.
