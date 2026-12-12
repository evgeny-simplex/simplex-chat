# Desktop keyboard control

Part 1 of the plan, for people.
- Decisions: [2-decisions.md](2-decisions.md)
- Open questions: [questions.md](questions.md)

Status: a proposal for the owner.
- Decided: D1 to D5, D7 to D11.
- Proposed under them: the keys of section 3, beyond the owner's own; Q11 confirms them.
- Open: Q10 to Q14.
- ⌘ on macOS is Ctrl on Windows and Linux (D3); ⌥ is Alt.

## 1. Problem

Today the keyboard sends messages and edits the last one.
Switching chats, replying, reacting, copying, forwarding, deleting, approving: mouse only.
The app has no shortcuts beyond these.

![Today](images/1-01-today.svg)

| What people do | Today | Code |
|---|---|---|
| Send; new line | Enter; Shift+Enter | [PlatformTextField.desktop.kt:153-165](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L153-L165) |
| Edit the last own message | ↑ in an empty box | [PlatformTextField.desktop.kt:166-168](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L166-L168), [ComposeView.kt:1214-1220](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeView.kt#L1214-L1220) |
| Paste files, images | ⌘V | [PlatformTextField.desktop.kt:169-208](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L169-L208) |
| Copy a mouse selection | ⌘C | [TextSelection.kt:356-368](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/TextSelection.kt#L356-L368) |
| Close a screen or dialog | Esc | [DesktopApp.kt:126-131](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/DesktopApp.kt#L126-L131) |
| Reply, react, copy, forward, delete | right-click menu | [ChatItemView.kt:329-341](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L329-L341), [Modifier.desktop.kt:81](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Modifier.desktop.kt#L81) |
| Approve: `/approve 1` | click, or type it | [TextItemView.kt:499-546](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L499-L546) |
| Switch chats | click; Tab through every row | [RootNodeOwner.skiko.kt:588-595](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/skikoMain/kotlin/androidx/compose/ui/node/RootNodeOwner.skiko.kt#L588-L595) |
| A second open chat | a member's support chat or the reports, beside the group | [MemberSupportChatView.kt:162](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/MemberSupportChatView.kt#L162), [GroupReportsView.kt:82](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupReportsView.kt#L82) |
| Type after opening a chat | click the box first | [PlatformTextField.desktop.kt:68-74](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L68-L74) |

## 2. User stories

What people do, most frequent first.

| | Who, when | Outcome |
|---|---|---|
| U2 | Anyone, all day | Next, previous, next unread chat: one key |
| U3 | Anyone with many chats | Any chat by its name, or by its place 1 to 9 |
| U13 | A group admin with a member's chat open beside the group | Moves between the open chats |
| U5 | Anyone who opens a chat | Types at once |
| U6 | Anyone in a chat | Reply, react, copy, forward, delete: one key each |
| U14 | Anyone reading a long message or an image | Full screen: one key |
| U1 | A person running Claude Code sessions | Goes to the waiting session and approves, no mouse |
| U7 | Anyone reading a message | Opens its link, sends its command |
| U4 | Anyone in a chat | Scrolls by page |
| U8 | Anyone | Search in the chat, new chat, settings, zoom |
| U10 | New people | See every key on one map |
| U15 | Frequent users | Act without reading a menu |
| U9 | People using the keyboard | See which message the keys act on |
| U11 | Anyone in a menu, dialog or picker | Arrows, Enter, Esc |
| U12 | People who want other keys | Change them in a file |

## 3. Product surface

### The keyboard map (⌘M)

![Keyboard map](images/1-11-keyboard-map.svg)

- One look shows every key, coloured by what it acts on.
- "react · emoji": on a selected message · in the message box.
- Menus and buttons show their keys too, as Superhuman's do ([help](https://help.superhuman.com/hc/en-us/articles/46005701270541-Keyboard-Shortcuts-in-Superhuman-Mail)).

### The keys, most used first

| Action | Key | As |
|---|---|---|
| Next, previous chat | ⌥↓, ⌥↑ | Telegram, Signal |
| Next, previous unread chat | ⌥⇧↓, ⌥⇧↑ | Signal |
| Find a chat by name | ⌘K | Slack, Discord |
| Chat 1 to 9 of the list | ⌘1 to ⌘9 | Signal |
| Next, previous open chat | ⌃Tab, ⌃⇧Tab | browser tabs; Signal |
| Send; new line | Enter; ⇧Enter | today |
| Edit the last own message | ↑ in an empty box | today (D9) |
| Select a message | ⌘↑, again: older; ⌘↓: newer | D9; Telegram's ⌃↑ |
| Reply | R or ⌘R | D9 |
| React | E or ⌘E | Discord's ⌘E emoji |
| Copy | C or ⌘C | |
| Full screen | V or ⌘V | D9 |
| Forward | F or ⌘F | D9 |
| Delete | D or ⌘D, also Delete, Backspace | D9 |
| Edit a selected own message | Enter | D9 |
| Its link or command | Tab, then Enter | Superhuman's Tab |
| Info | I or ⌘I | |
| Save its file | S or ⌘S | |
| Select several | X; ⇧↑, ⇧↓ | Superhuman's X |
| Its menu | Space | Telegram's ⌃Space |
| Back to typing | Esc | |
| Emoji in the text | ⌘E | Discord |
| Attach a file | ⌘O | Slack |
| Search in this chat | ⌘F | |
| Mark the chat unread | ⌘U | Superhuman's U |
| New chat | ⌘N | Slack, Signal |
| Scroll | PgUp, PgDn | Telegram |
| Keyboard map | ⌘M | D10 |
| Settings | ⌘, | Slack, Signal |
| Zoom | ⌘=, ⌘−, ⌘0 | Signal |

Letters alone act only on a selected message; in the message box they type.

### A selected message

![Selected message](images/1-12-selected-message.svg)

- ⌘↑ selects the newest message, with the ring (D5).
- The box shows the letters and types nothing.
- One letter acts; holding ⌘ works too: ⌘↑ ⌘R.
- After R, the reply is set and the cursor is back in the box.
- Approve: ⌘↑, Tab, Enter.

### When a key acts on the message and when on the text

| Key | A message is selected | Otherwise |
|---|---|---|
| ⌘V | full screen | paste, as today |
| ⌘F | forward | search in this chat |
| ⌘C | copy the message | copy the selected text, as today |
| ⌘E | react | emoji picker |
| ⌘I | message info | chat info |
| ⌘S | save its file | nothing |
| ⌘R, ⌘D | reply, delete | Q13 |
| Letters | act | type |
| Enter | edit, if one's own; else Q12 | send |
| Esc | back to typing | cancel the reply or edit; then close what is open |
| ↑ | the older message | empty box: edit the last own message |

Other collisions, as facts:
- ⌘↑ in a box with text selects too; it no longer moves the cursor to the start (macOS) or a paragraph up (Windows, Linux) ([KeyMapping.skikoMain.kt:85](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L85), [KeyMapping.kt:141](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/KeyMapping.kt#L141)).
- ⌥↑ ⌥↓ switch chats; on macOS they no longer move by paragraph in the box ([KeyMapping.skikoMain.kt:144-149](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L144-L149)).
- ⌃Tab is Control on macOS too: ⌘Tab is the app switcher ([Apple](https://support.apple.com/en-us/102650)).
- ⌘M is Minimize on macOS ([Apple](https://support.apple.com/en-us/102650)): Q14.
- ⌘V on a message shows it full screen: images and videos as today; text in the full-screen view of the long-messages plan.

### The shortcuts file (D4)

As Claude Code's keybindings file ([docs](https://code.claude.com/docs/en/keybindings)).

- `keybindings.json` beside the app's `settings.properties` ([Resources.desktop.kt:44](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Resources.desktop.kt#L44)):
  - macOS, Linux: `~/.config/simplex/` ([Platform.desktop.kt:7](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Platform.desktop.kt#L7))
  - Windows: `%AppData%\SimpleX\` ([Platform.desktop.kt:16](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Platform.desktop.kt#L16))
- "Edit in file" on the map creates and opens it.
- Contexts: `Global`, `MessageBox`, `Message` (a selected message), `List` (menus, pickers).
- An entry replaces a key's default; `null` frees a key.
- A line with a problem is not used; its default stays; the map shows it in red.
- Read again on save.
- Key names: Q10.

![File key names](images/1-10-file-keys.svg)
![File problems](images/1-09-file-problems.svg)

Actions: one per row of the key table, as `app:nextChat`, `message:reply`, `messageBox:send`, `list:choose`; the map shows each action's name.

### Conventions

| Action | Proposed | Telegram | Signal | Superhuman |
|---|---|---|---|---|
| Next, previous chat | ⌥↓ ⌥↑ | Alt+↓ ↑ | ⌥↓ ⌥↑ | J, K |
| Unread chat | ⌥⇧↓ ⌥⇧↑ | – | ⌥⇧↓ ⌥⇧↑ | – |
| Find a chat | ⌘K | Ctrl+F | ⌘F | / |
| Chat N | ⌘1 to ⌘9 | Ctrl+1 to 8, pinned | ⌘1 to ⌘9 | ⌘1 to ⌘9, tabs |
| Open chats | ⌃Tab | Ctrl+Tab, switcher | Ctrl+Tab, next chat | – |
| Select a message | ⌘↑ | Ctrl+↑, reply to it | ⌘J, the newest | X, select |
| Reply, forward | R, F | – | ⌘⇧R, ⌘⇧S | R, F |
| Edit the last own | ↑ | ↑ | ↑ | – |
| Links in a message | Tab | – | – | Tab |
| Its menu | Space | Ctrl+Space | ⇧F10 | ⌘K |
| Mark unread | ⌘U | – | – | U |
| All keys | ⌘M | a list in the app | ⌘/ | ?, ⌘K |

Sources:
- Telegram Desktop: [shortcuts.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.cpp), [history_widget.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/history/history_widget.cpp), [keys_legend.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/boxes/keys_legend.cpp).
- Signal Desktop: [ShortcutGuide.dom.tsx](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/ShortcutGuide.dom.tsx), [menu.std.ts](https://github.com/signalapp/Signal-Desktop/blob/main/app/menu.std.ts).
- Superhuman: [help](https://help.superhuman.com/hc/en-us/articles/46005701270541-Keyboard-Shortcuts-in-Superhuman-Mail): ⌘K lists every action with its key; keys cannot be changed. Its letters: a [third-party list](https://tutorialtactic.com/wp-content/uploads/2023/08/Superhuman-Shortcuts-PDF.pdf), as its own PDF is not public.

## 4. Flows

Approve a waiting Claude session:

```mermaid
sequenceDiagram
  participant P as Person
  participant A as App
  P->>A: ⌥⇧↓: next unread chat
  A-->>P: the session opens; the cursor is in the box
  P->>A: ⌘↑: the request is selected
  P->>A: Tab: /approve 1
  P->>A: Enter: sent; back to typing
```

Reply to an older message:

```mermaid
sequenceDiagram
  participant P as Person
  participant A as App
  P->>A: ⌘↑ ⌘↑ ⌘↑: three messages up
  P->>A: R (or ⌘R)
  A-->>P: reply set; the cursor in the box
  P->>A: types, Enter
```

## 5. Principles and rules

### R1 (U9). The ring
- The selected message has the ring, after a key press, as option A of [1-03-focus-mark.svg](images/1-03-focus-mark.svg).
- Decision: D5.

### R3 (U2, U3, U13). Chats
- ⌥↓ ⌥↑: next, previous chat; ⌥⇧↓ ⌥⇧↑: unread.
- ⌘K: the chat list's search; ↑ ↓ choose; Enter opens.
- ⌘1 to ⌘9: chat 1 to 9 of the list.
- ⌃Tab, ⌃⇧Tab: the next, previous open chat; the cursor goes to its box.
- Decisions: D8, D11.

### R4 (U5). The cursor follows the open chat
- A chat that opens, by key or click, has the cursor in its box.
- Decision: D8.

### R5 (U5, U7). The message box
- Enter, ⇧Enter, ↑ to edit: as today (D9).
- ⌘E emoji, ⌘O attach, ⌘F search in the chat.
- Esc cancels a reply or an edit.
- PgUp, PgDn scroll the messages.
- Tab leaves the box; no tab character.
- Decisions: D8, D9.

### R6 (U1, U6, U14, U15). A selected message
- ⌘↑ selects the newest; again, older; ⌘↓ newer; past the newest: typing.
- While selected: ↑ ↓ move; letters act, alone or with ⌘; the box types nothing.
- R reply, E react, C copy, V full screen, F forward, D delete, I info, S save, X select, Space menu.
- Enter edits one's own message (D9); someone else's: Q12.
- Tab: its links and commands; Enter opens or sends.
- Esc: back to typing.
- Decisions: D8, D9.

### R7 (U8). The app
- ⌘N new chat, ⌘U mark unread, ⌘, settings, ⌘= ⌘− ⌘0 zoom.
- Esc closes what is open, as today.
- Decision: D8.

### R8 (U11). Menus, dialogs, pickers
- ↑ ↓ move, Enter chooses, Esc closes; also the `@`, `/` and emoji pickers.
- Decision: D8.

### R9 (U10). The keyboard map
- ⌘M shows the map; Esc closes it.
- It shows the keys in effect, the file's included.
- Decision: D10; the macOS key: Q14; the look: Q11.

### R10. One list
- ⌘ on macOS, Ctrl elsewhere, except ⌃Tab.
- Decision: D3.

### R11 (U12). The file
- As section 3; key names: Q10.
- Decision: D4.

### R13 (U6). A key acts on the selected message, else on the text
- The table of section 3.
- ⌘R, ⌘D with nothing selected: Q13.
- Decision: D9.

## 6. System design

```mermaid
flowchart TD
  K["key press"] --> W["window: chat keys, ⌘M, ⌘K, ⌃Tab"]
  W -- "not one of them" --> S{"a message selected?"}
  S -- "yes" --> M["Message keys: letters, ⌘+letters, arrows, Tab, Enter, Esc"]
  S -- "no" --> B["message box: text, ⌘V paste, ⌘F search, ⌘E emoji, Enter send"]
  F["keybindings.json + defaults"] --> W
  F --> M
  F --> B
```

Selection states:

```mermaid
stateDiagram-v2
  [*] --> Typing
  Typing --> Selected: ⌘↑
  Selected --> Selected: ⌘↑, ↑, ⌘↓, ↓
  Selected --> Typing: Esc, R, Enter on own, ⌘↓ past the newest
  Selected --> LinkChosen: Tab
  LinkChosen --> Typing: Enter
  LinkChosen --> Selected: Esc
```

## 7. Core types

```kotlin
// the message the keys act on, in the chat that has the cursor
sealed class KeySelection {
  object Typing : KeySelection()
  data class Messages(val itemIds: List<Long>, val link: Int?) : KeySelection()
}

enum class KeyContext { Global, MessageBox, Message, List }

data class KeyStroke(val key: Key, val ctrl: Boolean, val cmd: Boolean, val alt: Boolean, val shift: Boolean)

data class KeyFileProblem(val line: Int, val text: String)

class KeyMap(val actions: Map<KeyContext, Map<KeyStroke, KeyAction>>, val problems: List<KeyFileProblem>)
```
