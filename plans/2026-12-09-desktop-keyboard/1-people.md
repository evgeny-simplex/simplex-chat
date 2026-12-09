# Desktop keyboard control

Part 1 of the plan, for people.
- Decisions: [2-decisions.md](2-decisions.md)
- Open questions: [questions.md](questions.md)

Status: a proposal for the owner. Only D1 is decided; every rule below is proposed and is decided by the questions.

## 1. Problem

In the desktop app, the keyboard works once the cursor is in the message box: Enter sends, and little else.
Moving between chats, reading, acting on a message, approving a Claude request and most screens need the mouse, or Tab through every button with a focus mark that is hard to see.

![Today](images/1-01-today.svg)

| What people do | Today | Code |
|---|---|---|
| Send, add a line | Enter sends; Shift+Enter, or `\` then Enter, adds a line | [PlatformTextField.desktop.kt:153-165](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L153-L165), [240-247](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L240-L247) |
| Edit the last message | ↑ in an empty box, with no reply or attachment | [PlatformTextField.desktop.kt:166-168](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L166-L168), [ComposeView.kt:1214-1220](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeView.kt#L1214-L1220) |
| Paste files and images | ⌘V or Ctrl+V | [PlatformTextField.desktop.kt:169-208](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L169-L208) |
| Copy text selected with the mouse | ⌘C or Ctrl+C | [TextSelection.kt:356-368](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/TextSelection.kt#L356-L368) |
| Close a screen, panel, picker or dialog | Esc, on key release, closes the last opened one; it does not close the chat or the search in the chat | [DesktopApp.kt:126-131](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/DesktopApp.kt#L126-L131), [Back.desktop.kt:7-13](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Back.desktop.kt#L7-L13), [ChatView.kt:1243-1245](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1243-L1245), [DefaultDialog.desktop.kt:36-40](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/helpers/DefaultDialog.desktop.kt#L36-L40) |
| Clear the chat list search | Esc, when it has text | [ChatListView.kt:870-872](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L870-L872) |
| Confirm an alert | Enter, in an alert with OK or one confirm button: the button gets focus 0.2 s after the alert opens | [AlertManager.kt:151-164](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/AlertManager.kt#L151-L164), [227-252](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/AlertManager.kt#L227-L252) |
| Enter a passcode | digits, Backspace, Enter | [PasscodeView.kt:41-57](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/localauth/PasscodeView.kt#L41-L57) |
| Move to a chat, a button, a message | Tab and Shift+Tab step through every element in turn; Enter or Space activates it; there are no arrow keys in lists | Compose 1.8.2: [RootNodeOwner.skiko.kt:588-595](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/skikoMain/kotlin/androidx/compose/ui/node/RootNodeOwner.skiko.kt#L588-L595), [Clickable.kt:507-525](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/Clickable.kt#L507-L525) |
| See where focus is | a 12% grey tint; none on the open chat's row | [Ripple.kt:381-396](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/material/material/src/commonMain/kotlin/androidx/compose/material/Ripple.kt#L381-L396), [ChatListNavLinkView.desktop.kt:41-43](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.desktop.kt#L41-L43) |
| Type after opening a chat | the cursor stays outside the message box until it is clicked | [PlatformTextField.desktop.kt:68-74](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L68-L74) requests focus only for a reply |
| Leave the message box | Tab types a tab character; Shift+Tab leaves | [TextFieldKeyInput.kt:184-189](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/TextFieldKeyInput.kt#L184-L189) |
| Reply, edit, copy, forward, delete, react | the message's menu, by right-click; Enter held on a message reached by Tab | [ChatItemView.kt:329-341](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L329-L341), [Modifier.desktop.kt:81](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Modifier.desktop.kt#L81), [Clickable.kt:853-865](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/Clickable.kt#L853-L865) |
| Approve a Claude request | click `/approve 1` in the message, or type it and press Enter | [TextItemView.kt:499-546](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L499-L546) |
| Choose in a menu | ↑ ↓, Enter, Esc | [Menu.skiko.kt:143-163](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/material/material/src/skikoMain/kotlin/androidx/compose/material/Menu.skiko.kt#L143-L163) |
| Choose a member after `@` or a command after `/` | click; no arrow keys | [GroupMentions.kt:204-229](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMentions.kt#L204-L229), [CommandsMenuView.kt:145-213](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/CommandsMenuView.kt#L145-L213) |
| Pick an emoji | click: the cells take no focus | [ComposeEmojiPicker.desktop.kt:221-234](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/chat/ComposeEmojiPicker.desktop.kt#L221-L234) |
| Scroll the messages | mouse or touchpad; PageUp and PageDown only while a message has focus | [Scrollable.kt:433-439](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/gestures/Scrollable.kt#L433-L439) |
| Zoom | Settings, Appearance, Zoom: 1.0 to 2.0 | [Appearance.desktop.kt:112-151](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/usersettings/Appearance.desktop.kt#L112-L151) |
| Quit | ⌘Q on macOS | [DesktopApp.kt:240-241](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/DesktopApp.kt#L240-L241) |

The app has no other shortcuts, no menu bar and no list of keys.

## 2. User stories

| | Who, when | Outcome |
|---|---|---|
| U1 | A person running Claude Code sessions, when a session waits for approval | Goes to that session group, reads the request, approves it and returns, without the mouse |
| U2 | Anyone, at any time | Moves to the next or previous chat, and to the next chat with unread messages |
| U3 | Anyone with many chats | Finds and opens a chat by typing part of its name |
| U4 | Anyone in a chat | Scrolls the messages by page, and goes to the newest message |
| U5 | Anyone who opened a chat | Types the answer at once and sends it |
| U6 | Anyone in a chat | Replies to, edits, copies, forwards, deletes or reacts to a message |
| U7 | Anyone reading a message | Opens a link in it, or sends a command in it, such as `/approve 1` |
| U8 | Anyone | Opens chat info, the search in the chat, settings and a new chat, and closes each with Esc |
| U9 | A person using the keyboard | Always sees which element the keys act on; a person using the mouse sees no change |
| U10 | A person new to the shortcuts | Finds them in the app |
| U11 | Anyone in a menu, alert, dialog, or the `@`, `/` or emoji picker | Chooses with arrow keys and Enter, closes with Esc |

## 3. Product surface

### The window's four areas

![Areas](images/1-02-areas.svg)

- F6 moves to the next area and Shift+F6 to the previous: chat list, messages, message box, side panel when open.
- In an area, arrow keys move in its list, Tab moves to its next control, Enter acts and Esc goes back.
- Each area keeps its chosen item, so F6 returns to it.

### The focus mark

![Focus mark](images/1-03-focus-mark.svg)

Option A is proposed (Q4): a ring after a key press; a mouse click hides it.

### The shortcuts

![Shortcuts](images/1-04-shortcuts.svg)

One list on all systems, with ⌘ on macOS where Windows and Linux have Ctrl, and ⌥ for Alt (Q2).
The list is fixed (Q3).
Its keys follow the apps people already use; see section 3, Conventions.

### Acting on a message

![Message keys](images/1-05-message-keys.svg)

- Shift+Tab in the message box chooses the newest message; ↑ ↓ choose another.
- Enter opens today's menu of that message; the menu shows the letters.
- Tab moves through the message's links and commands; Enter opens a link or sends a command.

### Finding a chat

![Find a chat](images/1-06-find-chat.svg)

⌘K or Ctrl+K puts the cursor in today's search of the chat list; no new window is added.

### Conventions

The proposed keys and those of the apps people use, macOS key first; "–" means none found.

| Action | Proposed | Slack [S] | Discord [D] | Signal [G] | Telegram [T] | Element [E] | Claude Code [C] |
|---|---|---|---|---|---|---|---|
| Next, previous chat | ⌥↓ ⌥↑ / Alt+↓ ↑ | ⌥↓ ⌥↑ / Alt+↓ ↑ | ⌥↓ ⌥↑ / Alt+↓ ↑ | ⌥↓ ⌥↑ / Alt+↓ ↑, Ctrl+Tab | Alt+↓ ↑, Ctrl+PgDn PgUp | ⌥↓ ⌥↑ / Alt+↓ ↑ | – |
| Next, previous unread chat | ⌥⇧↓ ⌥⇧↑ | ⌥⇧↓ ⌥⇧↑ / Alt+Shift+↓ ↑ | ⌥⇧↓ ⌥⇧↑ / Alt+Shift+↓ ↑ | ⌥⇧↓ ⌥⇧↑ / Alt+Shift+↓ ↑ | – | ⌥⇧↓ ⌥⇧↑ / Alt+Shift+↓ ↑ | – |
| Find a chat | ⌘K / Ctrl+K | ⌘K: search / Ctrl+K | ⌘K / Ctrl+K | ⌘F / Ctrl+F | Ctrl+F | ⌘K / Ctrl+K | – |
| Next area | F6 | F6 | F6 | ⌘F6 / Ctrl+F6, ⌘T / Ctrl+T | – | F6 | – |
| Search in the chat | ⌘F / Ctrl+F | ⌘F / Ctrl+F | – | ⌘⇧F / Ctrl+Shift+F | Ctrl+F | – | – |
| Settings | ⌘, / Ctrl+, | ⌘, / Ctrl+, | – | ⌘, / Ctrl+, | – | – | – |
| List of shortcuts | ⌘/ / Ctrl+/ | ⌘/ / Ctrl+/ | ⌘/ / Ctrl+/ | ⌘/ / Ctrl+/ | a list in the app | ⌘/ / Ctrl+/ | `/keybindings` opens the file |
| New chat | ⌘N / Ctrl+N | ⌘N / Ctrl+N | – | ⌘N / Ctrl+N | – | – | – |
| Zoom | ⌘= ⌘− ⌘0 | – | – | ⌘= ⌘− ⌘0 | – | – | – |
| Edit the last message | ↑ in an empty box | ↑ | ↑ | ↑ | ↑ | ↑ | ↑ is the previous prompt |
| Cancel a reply or edit | Esc | – | – | – | Esc | Esc | – |
| Scroll the messages | PgUp, PgDn | PgUp, PgDn, Home, End | Shift+PgUp: first unread | ⌘↑ ⌘↓: top, bottom | PgUp, PgDn | PgUp, PgDn, Shift+PgUp: first unread | – |
| Reach a message | Shift+Tab from the box | ↑ in the empty box, F6 | Tab, then ↑ ↓; Esc returns to the box | ⌘J / Ctrl+J: the newest | ⌘↑ / Ctrl+↑: reply to it | – | – |
| Act on a chosen message | Enter menu, R reply, E edit, F forward, Del or ⌫ delete; Tab its links | E edit, Delete, F forward, R react; Tab its links | E edit, R reply, F forward, ⌫ delete, + react | Enter, ⌘⇧R reply, ⌘⇧D delete, ⌘⇧S forward | Ctrl+Space menu | – | – |
| Confirm, decline a request | Enter on its command | – | – | – | – | – | Enter, Esc; ↑ ↓ choose |
| Focus mark | ring after a key press | blue outline | – | ring after a key press | – | – | – |
| Change the keys | no | no | some, in Settings | – | in Settings and a file | – | a file |

Sources, read on 2026-12-09:
- [S] Slack help: [Slack keyboard shortcuts](https://slack.com/help/articles/201374536-Slack-keyboard-shortcuts), which also states that custom shortcuts are not possible; [Navigate Slack with your keyboard](https://slack.com/help/articles/115003340723-Navigate-Slack-with-your-keyboard).
- [D] Discord blog: [How to use keyboard shortcuts on Discord](https://discord.com/blog/how-to-use-keyboard-shortcuts-on-discord-create-custom-keybinds); [How to navigate Discord using only your keyboard](https://discord.com/blog/how-to-navigate-discord-using-only-your-keyboard), which also states that F6 needs the Globe key on a Mac.
- [G] Signal Desktop source: [ShortcutGuide.dom.tsx](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/ShortcutGuide.dom.tsx), [menu.std.ts](https://github.com/signalapp/Signal-Desktop/blob/main/app/menu.std.ts), [_mixins.scss:386-390](https://github.com/signalapp/Signal-Desktop/blob/main/stylesheets/_mixins.scss#L386-L390).
- [T] Telegram Desktop source: [shortcuts.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.cpp), [history_widget.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/history/history_widget.cpp), [settings_shortcuts.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/settings/sections/settings_shortcuts.cpp); on macOS, Qt's Ctrl is ⌘.
- [E] Element source: [KeyboardShortcuts.ts](https://github.com/element-hq/element-web/blob/develop/apps/web/src/accessibility/KeyboardShortcuts.ts); F6 in the desktop app, ⌘F6 / Ctrl+F6 in a browser.
- [C] Claude Code docs: [Customize keyboard shortcuts](https://code.claude.com/docs/en/keybindings).

Not proposed:
- Esc marking a chat read (Slack, Discord).
- ⌘1 to ⌘9 for chats by position (Signal, Telegram).
- A setting to send with ⌘Enter / Ctrl+Enter (Slack, Telegram, Element).

## 4. Flows

Approving a Claude request from another chat:

```mermaid
sequenceDiagram
  participant P as Person
  participant L as Chat list
  participant M as Messages
  participant B as Message box
  P->>L: ⌥⇧↓ / Alt+Shift+↓: next chat with unread messages
  L->>B: the session group opens; the cursor is in its message box
  P->>M: Shift+Tab: the newest message, the request, is chosen
  P->>M: Tab: its first command, /approve 1
  P->>B: Enter: /approve 1 is sent; the cursor returns to the message box
```

Finding a chat by name:

```mermaid
sequenceDiagram
  participant P as Person
  participant S as Chat list search
  participant B as Message box
  P->>S: ⌘K / Ctrl+K, then types "api"
  S-->>P: matching chats; the first is chosen
  P->>S: ↓ to choose another, Enter to open
  S->>B: the chat opens; the search is cleared; the cursor is in its message box
```

## 5. Principles and rules

All proposed; each names the question that decides it.

### R1 (U9). The focus mark
- After a key press, the element the keys act on has a 2 dp ring in the accent colour.
- A mouse click hides it; the next key press shows it again.
- The open chat's row has the mark too.
- Question: Q4.

### R2 (U2, U3, U5, U6, U8). Four areas
- The window has four areas: chat list, messages, message box, and the side panel when it is open.
- F6 and Shift+F6 move between them; each area keeps its chosen item.
- In an area, ↑ ↓ move in its list, Tab and Shift+Tab move between its controls, Enter acts, Esc goes back.
- A screen over the chat list, such as settings, is part of the chat list's area while it is open.
- Question: Q5.

### R3 (U2, U3). Moving between chats
- ⌥↓ / Alt+↓ and ⌥↑ / Alt+↑ open the next and previous chat of the list, from any area.
- ⌥⇧↓ / Alt+Shift+↓ and ⌥⇧↑ / Alt+Shift+↑ open the next and previous chat with unread messages.
- ⌘K / Ctrl+K puts the cursor in the chat list's search; ↑ ↓ choose among the matches, Enter opens the chosen chat and clears the search, Esc clears it and returns.
- Question: Q6.

### R4 (U1, U5). The cursor follows the open chat
- When a chat opens, by any key or click, the cursor is in its message box.
- Question: Q6.

### R5 (U5). The message box
- Today's keys stay: Enter sends, Shift+Enter adds a line, ↑ in an empty box edits your last message.
- Esc cancels a reply or an edit in progress, before it closes anything else.
- Tab moves to the chat's bar and Shift+Tab to the messages; the box gets no tab character.
- PageUp and PageDown scroll the messages.
- Question: Q6.

### R6 (U1, U6, U7). A chosen message
- Shift+Tab from the message box chooses the newest message; ↑ ↓ choose another; Home and End choose the oldest loaded and the newest.
- Enter opens today's menu of the message, which shows the keys of its actions.
- R reply, E edit your message, F forward, ⌘C / Ctrl+C copy, Delete or Backspace delete with today's confirmation.
- Tab moves through the message's links and commands; Enter opens the link or sends the command, and the cursor returns to the message box.
- Esc returns to the message box.
- Question: Q6.

### R7 (U8). Anywhere
- ⌘F / Ctrl+F opens the search in the chat; Esc closes it.
- ⌘N / Ctrl+N new chat, ⌘, / Ctrl+, settings, ⌘/ / Ctrl+/ the list of shortcuts.
- ⌘= / Ctrl+=, ⌘− / Ctrl+− and ⌘0 / Ctrl+0 change today's Zoom setting, from 1.0 to 2.0 in steps of 0.1.
- Esc closes the top layer, as today.
- Question: Q6.

### R8 (U11). Lists, menus, pickers
- In the chat list, a side panel's list, the `@` and `/` pickers and menus: ↑ ↓ move, Enter chooses, Esc closes.
- In the emoji picker: arrow keys move in the grid from the search field, Enter inserts the emoji.
- Question: Q6.

### R9 (U9). The mouse is unchanged
- Every click, right-click and drag works as today; a click on a chat also puts the cursor in its message box (R4).
- Question: Q4.

### R10. One list, ⌘ on macOS
- The keys are the same on all systems; ⌘ replaces Ctrl on macOS and ⌥ is Alt.
- Question: Q2.

### R11. Fixed shortcuts
- People cannot change the shortcuts; there is no setting.
- Question: Q3.

## 6. System design

The path of a key press:

```mermaid
flowchart TD
  K["key press"] --> W["window: app-wide shortcuts (R3, R7)"]
  W -- "not one of them" --> F["the focused element: message box, list, chosen message, menu, picker"]
  F -- "not handled" --> T["Compose: Tab and Shift+Tab"]
  T -- "not handled" --> E["window: Esc closes the top layer, as today"]
  W -- "F6, Shift+F6" --> A["areas: focus moves to the next area's chosen item (R2)"]
```

The areas:

```mermaid
stateDiagram-v2
  [*] --> ChatList
  ChatList --> Messages: F6
  Messages --> MessageBox: F6
  MessageBox --> SidePanel: F6, when open
  MessageBox --> ChatList: F6, no side panel
  SidePanel --> ChatList: F6
  MessageBox --> Messages: Shift+Tab
  Messages --> MessageBox: Esc
  ChatList --> MessageBox: a chat opens
```

Shift+F6 follows the arrows back.
A menu, dialog, picker or screen opened over an area takes the keys until Esc closes it; the area keeps its chosen item.

## 7. Core types

The core is unchanged; these are the app's types.

```kotlin
enum class KeyArea { ChatList, Messages, MessageBox, SidePanel }

// the area with focus and the chosen item of each area
class KeyFocus(
  val area: MutableState<KeyArea>,
  val chosenChat: MutableState<ChatId?>,
  val chosenMessage: MutableState<Long?>, // chat item id
)

// whether the focus mark is shown: after a key press, until a click
val keyboardInput: State<Boolean>
```
