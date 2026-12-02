# Claude uses two apps together

In `.github/workflows/app-explore.yml`, Claude uses two apps of earlier runs together, as their users would, for a set number of minutes; its report and a video of both screens are uploaded. The workflow has two jobs:

| Job | Runner | Apps | Profiles |
|---|---|---|---|
| `android-desktop` | ubuntu-24.04 | `desktop-app` of desktop-linux on a virtual display<br>`android-app` of android-emu in an emulator of API 34 | Desktop<br>Android |
| `ios` | macos-26 | `ios-sim-app` of ios-sim in two iPhone 17 simulators | Alice<br>Bob |

In `ios`, the simulators are onboarded one after the other, with alice's shut down while bob's boots, as in the iOS job of [app-interop](../app-interop/README.md#two-ios-apps); `add-files-ios.sh` adds the photos and `test.pdf` to each.

## Running it

It is started by hand only:

```sh
gh workflow run app-explore.yml --repo <owner>/simplex-chat --ref <branch> -f desktop-run=<run id> -f android-run=<run id> -f ios-run=<run id>
```

| Input | Default | Value |
|---|---|---|
| `repository` | empty | the repository of the runs with the apps, such as `simplex-chat/simplex-chat` for the runs of a pull request; this repository when empty |
| `desktop-run`, `android-run` | empty | the runs with the apps of `android-desktop`; the job runs when both are given |
| `ios-run` | empty | the run with the app of `ios`; the job runs when it is given |
| `minutes` | 45 | the length of each session, 1 to 90 |
| `focus` | empty | the checks of each session in place of its scenarios, such as an issue found in an earlier session |

The jobs use the environment `app-sim-claude`, as the Claude jobs of the app workflows do. The apps are onboarded with the private routing of their defaults, always (`SMP_PROXY_MODE`), as the sessions use the preset servers only.

## A session

```mermaid
sequenceDiagram
  participant J as job
  participant C as Claude
  participant U as ui
  participant A as apps
  J->>A: onboarding of each app (smoke-test.sh)
  J->>J: files to send, recording started
  J->>C: prompt: android-desktop.md or ios.md, the minutes, the focus, the commands
  loop until the minutes end
    C->>U: ui <app> <command>
    U->>A: the app's ui helper
    C->>U: ui note, ui time
  end
  C->>J: report.md
  J->>J: the video with captions
```

- `ui <app> <command>`: the command of the app's ui helper (desktop-linux, android or ios-sim), with that app's output directory, logged to `<app>/commands.log`; after the session's minutes, app commands are refused. `ui time`: the time on the video and the minutes left. `ui note <text>`: the text added to the video's captions.
- `session.sh`: the prompt is written, then desktop-linux's `claude-test.sh` is run with the turns and budget of `claude-scope`. Bash is limited to single `ui` commands, the file tools to the session's directory, and the session's files are checked for the token before they are printed or uploaded.
- The prompts contain scenarios S1 to S11 (connection, text, edits, deletions, reactions, images, files, profile changes, security codes, a group, a contact address, background and restart, disappearing messages), then free exploration; the report contains a table of the scenarios and the findings with their video times.

## Results

The artifact `app-explore-android-desktop` or `app-explore-ios`, kept 14 days:

- `explore/report.md`, `explore/prompt.md`;
- `explore/video`: both screens side by side with captions (`interop.mp4`, or `ios.mp4`), and each screen alone; the captions contain each app's latest command and Claude's latest note;
- `explore/<app>`: the screenshots, `commands.log`, `app.log`, and on desktop and Android the ui helper's `steps.log`;
- the transcript, Claude Code's stderr, the guard's log and `claude-usage.json`.

When the video is not made, the recordings are uploaded as `app-explore-android-desktop-recordings` or `app-explore-ios-recordings`.
