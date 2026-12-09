# Desktop keyboard control: open questions

Principles first (Q1 to Q3), then the looks and keys that depend on them (Q4 to Q6), then the questions of a later page (Q7).
Each question starts from what the app does today; [1-people.md](1-people.md#1-problem) has the full table with the code.

## Principles

### Q1. What works without the mouse, and in what order
- Today: the keyboard sends messages; the rest needs the mouse, or Tab through every element.
- Decided around it: D1, the app works fully from the keyboard.
- Options:
  - A, recommended: everything, chats first.
    - First release: moving between chats, reading, answering, acting on messages, approving.
    - Second release: settings, dialogs, profiles, the other screens.
    - Consequence: Claude Code sessions are run from the keyboard after the first release.
  - B: everything in one release.
    - Consequence: one longer wait.
  - C: chats only.
    - Consequence: settings and rare screens stay Tab only.

### Q2. One list of keys, or each system's own
- Today: ⌘V and ⌘C on macOS, Ctrl+V and Ctrl+C elsewhere ([PlatformTextField.desktop.kt:169-171](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L169-L171), [TextSelection.kt:359-363](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/TextSelection.kt#L359-L363)).
- Options:
  - A, recommended: one list; ⌘ for Ctrl and ⌥ for Alt on macOS.
    - Consequence: as Slack, Discord and Signal; one list to learn and to document.
  - B: each system's own keys.
    - Consequence: native on each; three lists.

### Q3. Can people change the shortcuts
- Today: there are no shortcuts to change.
- Options:
  - A, recommended: no; the list is fixed.
    - Consequence: least to build and to test; as Slack and Signal.
  - B: yes, in Settings, as Telegram and, for some keys, Discord.
    - Consequence: a new settings screen, with conflicts to resolve.
  - C: yes, in a file, as Claude Code's keybindings and Telegram's file.
    - Consequence: no screen; for experts only.

## Looks and keys

### Q4. The focus mark
- Today: a 12% grey tint, as on a mouse press; none on the open chat's row ([Ripple.kt:381-396](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/material/material/src/commonMain/kotlin/androidx/compose/material/Ripple.kt#L381-L396), [ChatListNavLinkView.desktop.kt:41-43](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.desktop.kt#L41-L43)).
- Mockup: [1-03-focus-mark.svg](images/1-03-focus-mark.svg).
- Options:
  - A, recommended: a ring in the accent colour, after a key press.
    - Consequence: easy to see; people using the mouse see no change; as Slack's outline and Signal's ring.
  - B: a blue tint, after a key press.
    - Consequence: softer; hard to see on sent messages, which are blue.
  - C: today's tint.
    - Consequence: nothing to build; hard to see.

### Q5. How keys move through the window
- Today: Tab and Shift+Tab step through every element; lists have no arrow keys ([RootNodeOwner.skiko.kt:588-595](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/skikoMain/kotlin/androidx/compose/ui/node/RootNodeOwner.skiko.kt#L588-L595)).
- Mockup: [1-02-areas.svg](images/1-02-areas.svg).
- Options:
  - A, recommended: four areas; F6 between them, arrow keys in lists, Tab between controls.
    - Consequences: a few keys to any place, as in Slack, Discord and Element; on Mac laptops F6 needs the Fn key, as in Discord.
  - B: Tab only, as today, with the focus mark.
    - Consequence: nothing new to learn; dozens of presses to reach a message.

### Q6. The shortcuts
- Today: Enter, Shift+Enter, ↑ in an empty box, ⌘V or Ctrl+V, ⌘C or Ctrl+C, Esc.
- Mockups: [1-04-shortcuts.svg](images/1-04-shortcuts.svg), [1-05-message-keys.svg](images/1-05-message-keys.svg), [1-06-find-chat.svg](images/1-06-find-chat.svg).
- Options:
  - A, recommended: as drawn.
    - Consequences:
      - Today's keys stay.
      - Opening a chat, also by a click, puts the cursor in its message box.
      - Tab no longer types a tab character in the message box.
      - On macOS, ⌥↑ and ⌥↓ in the message box move between chats, not between paragraphs ([KeyMapping.skikoMain.kt:144-149](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L144-L149)); Slack, Discord, Signal and Element bind ⌥↑ and ⌥↓ to chats too.
  - B: change, with a note.

## Later

### Q7. The list of shortcuts in the app
- Depends on Q3.
- What ⌘/ or Ctrl+/ shows, and where Settings links to it: mockups after Q3 is answered.
