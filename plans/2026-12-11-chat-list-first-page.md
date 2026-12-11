# First chats before the full chat list at start

## Problem

With 785 chats, the first rows show 6.3 s after the launch on a 32-bit Android emulator.
The chat list call takes 2.9 s of it: the core loads each chat and its last item, and encodes 2.3 MB of JSON;
the app decodes it.

Run https://github.com/evgeny-simplex/simplex-chat/actions/runs/48630542005, medians of cold starts 2-4:

| Phase | Seconds |
|---|---|
| core call, whole | 3.14 |
| list queries | 0.71, 0.29 on master with #8331 |
| per-chat loading, 785 times | 1.84 |
| JSON encoding | 0.60 |
| Kotlin decoding, IO thread | 0.27 |

## Change

At start the app shows the 40 newest chats, then loads the full list, then starts the chat.

```mermaid
sequenceDiagram
  participant App as App start
  participant Core
  participant List as Chat list
  App->>Core: /_get tags 1
  App->>Core: /_get chats 1 pcc=on count=40
  App->>List: first chats, start state set
  Note over List: rows drawn, row taps and menus wait
  App->>Core: /_get chats 1 pcc=on
  App->>List: full list replaces the first chats
  App->>Core: /_start main=on
  App->>List: start state cleared, also when the start fails
  Note over List: waiting taps and menus act
```

- The core pages the list already (`count=N`, Commands.hs); the core is unchanged.
- The full list replaces the first chats whole: no message event arrives before `/_start`.
- The tags load before the first chats, so the tags row shows with them.
- Profile switch loads the chat list as before.
- The rows stay hidden until the start state is set, so no empty list shows.

| State | Rows | Row taps and menus |
|---|---|---|
| no chat data | "Loading chats" | none |
| start state set | first chats, then all | wait for the start |
| chat running | all | act |

## Tests

- Core: `/silent, high priority and raised messages recorded for the apps/` records the start data commands
  in tests/fixtures/api/priority/chats-silent.json.
- Kotlin ChatListStartTest:
  - the first chats are listed with the start state set when the full list is requested, then the full list;
  - a row action waits for the start state, and runs at once without it.

## Measurement

android-perf, the start scenario on the #8314 database with valid previews and profile images, master against this branch.
