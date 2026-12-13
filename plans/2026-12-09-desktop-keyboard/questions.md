# Desktop keyboard control: open questions

Answered:

| Question | Answer |
|---|---|
| Q1 | D2 |
| Q2 | D3 |
| Q3 | D4 |
| Q4 | D5 |
| Q5 | D7: no areas |
| Q6 | D6, replaced by D7 to D11 |
| Q7, Q8, Q9 | merged into Q11 |
| Q10 | D12 |
| Q11 | D16: the workflows of three people |
| Q12 | D13 |
| Q13 | D14 |
| Q14 | D15 |
| Q15 | D21: ⌘← ⌘→ between open chats |
| Q16 | D17: lists at fixed keys; the other lists: Q20 |
| Q18 | D18: mentions and replies to you |
| Q19 | D19: outside this plan |

The workflows and their code today: [1-people.md](1-people.md#3-product-surface).
Every proposed key works in a mockup: https://app.simplex.chat/artifacts/p/ep/desktop-keyboard-play (D20).

### Q21. One letter to the quoted message
- Today:
  - A click on a quote shows the quoted message in the same chat; the app loads it first when needed ([FramedItemView.kt:342-356](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/FramedItemView.kt#L342-L356), [ChatView.kt:3277-3305](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L3277-L3305)).
  - The core sends a report in the reporter's chat with admins ([Commands.hs:814-819](../../src/Simplex/Chat/Library/Commands.hs#L814-L819)), so it shows there and in Reports. A click on a report's quote, in either, scrolls the group beside them to the reported message ([FramedItemView.kt:349-350](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/FramedItemView.kt#L349-L350), [ChatView.kt:1918-1927](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1918-L1927)).
  - A click on “Forwarded from” opens the source chat at the message ([FramedItemView.kt:380-385](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/FramedItemView.kt#L380-L385)).
  - Proposed so far: ⌘↑ to the message, Tab to its quote, Enter.
- Decided around it: D8, one press for a common action, mnemonic letters; D9, the message letters also with ⌘.
- Drawn: [1-22-original.jpg](images/1-22-original.jpg).
- Options:
  - A, recommended, in the mockup: O, the original: on a reply, the quoted message; on a report, the reported one in the group beside; on a forwarded message, its source. ⌘O too on a selected message; without one, ⌘O attaches, as proposed.
    - Consequence: one letter for the three; it leads the hint under a selected message, the message menu and the map's O key.
  - B: Q, the quote.
    - Consequence: Q alone only: ⌘Q quits the app on macOS ([DesktopApp.kt:240-241](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/DesktopApp.kt#L240-L241)), so ⌘↑ and then Q with ⌘ still held would quit.

### Q22. Previous, next list and profile
- Today: lists are chosen in the row above the chats; profiles with a click in the profile menu ([UserPicker.kt:163-177](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/UserPicker.kt#L163-L177)).
- What the app receives:
  - Compose passes every key press and release to the app's handlers, with each modifier's state ([ComposeSceneMediator.desktop.kt:283-285](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/desktopMain/kotlin/androidx/compose/ui/scene/ComposeSceneMediator.desktop.kt#L283-L285), [476-493](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/desktopMain/kotlin/androidx/compose/ui/scene/ComposeSceneMediator.desktop.kt#L476-L493), [KeyEvent.desktop.kt:32-62](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/desktopMain/kotlin/androidx/compose/ui/input/key/KeyEvent.desktop.kt#L32-L62)). So two or three modifiers with an arrow reach the app, unless the system keeps them.
  - The modifier keys have their own key events ([Key.desktop.kt:211-264](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/desktopMain/kotlin/androidx/compose/ui/input/key/Key.desktop.kt#L211-L264)); Java sends them for modifiers alone ([Java](https://docs.oracle.com/en/java/javase/17/docs/api/java.desktop/java/awt/event/KeyEvent.html)). So a modifier pressed twice is detectable, as Shift twice in IntelliJ IDEA ([JetBrains](https://www.jetbrains.com/help/idea/searching-everywhere.html)); it has no direction, so it cannot mean previous or next.
  - The systems keep these:

    | | macOS | Windows | Linux, GNOME | Linux, KDE |
    |---|---|---|---|---|
    | ⌘⇧ arrows | free ([Apple](https://support.apple.com/en-us/102650)); in the box they select text | free ([Microsoft](https://support.microsoft.com/en-us/accessibility/windows/keyboard-shortcuts-in-windows)); in the box they select text | free ([GNOME](https://gitlab.gnome.org/GNOME/gsettings-desktop-schemas/-/blob/main/schemas/org.gnome.desktop.wm.keybindings.gschema.xml.in)); in the box they select text | free: KWin's arrow keys all hold Meta ([useractions.cpp:891-973](https://invent.kde.org/plasma/kwin/-/blob/master/src/useractions.cpp#L891-973), [virtualdesktops.cpp:775-778](https://invent.kde.org/plasma/kwin/-/blob/master/src/virtualdesktops.cpp#L775-778)) |
    | ⌘⌥ arrows | free | free | switch workspaces ([gschema:54-69](https://gitlab.gnome.org/GNOME/gsettings-desktop-schemas/-/blob/main/schemas/org.gnome.desktop.wm.keybindings.gschema.xml.in#L54-69)) | free |
    | ⌘⌥⇧ arrows | free | free | move the window to a workspace ([gschema:242-257](https://gitlab.gnome.org/GNOME/gsettings-desktop-schemas/-/blob/main/schemas/org.gnome.desktop.wm.keybindings.gschema.xml.in#L242-257)) | free |

  - Text selection in the box: [KeyMapping.skikoMain.kt:72-77](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L72-L77) on macOS, [KeyMapping.kt:129-134](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/KeyMapping.kt#L129-L134) elsewhere.
- Decided around it: D3, one list of keys on all systems; D17; D21.
- Drawn: [1-23-list-profile-keys.svg](images/1-23-list-profile-keys.svg).
- Options, both in the mockup:
  - A, recommended: ⌘⇧← ⌘⇧→ the previous, next list; ⌘⇧↑ ⌘⇧↓ the previous, next profile; as D21, in an empty box or on a selected message.
    - Consequence: the same keys on every system; with text in the box they select text, as today.
  - B: ⌘⌥← ⌘⌥→ lists; ⌘⌥⇧← ⌘⌥⇧→ profiles; also with text in the box.
    - Consequence: on Linux with GNOME the system keeps both; there they are changed in the shortcuts file (D4).

### Q20. The keys of the other lists
- Today:
  - The app shows a preset list in the row only while it has chats, Reports only while a group has reports; with more than three lists, it folds the presets into ☰ ([ChatListView.kt:1330-1354](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1330-L1354)).
  - After them: your own lists, in the order you set ([ChatListView.kt:1356](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1356), [TagListView.kt:361-373](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/TagListView.kt#L361-L373)).
  - Telegram: ⌃1 all chats, ⌃2 to ⌃7 folders 1 to 6, ⌃8 the last; ⌃⇧↓ ⌃⇧↑ the next, previous folder ([shortcuts.cpp:604-613](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.cpp#L604-L613), [shortcuts.h:101-110](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.h#L101-L110)).
- Decided around it: D17, lists at fixed keys, every list from the keyboard.
- Drawn: [1-21-list-keys.svg](images/1-21-list-keys.svg).
- Options:
  - A, recommended, in the mockup: ⌘1 to ⌘9 your lists 1 to 9; ⌘⇧ and a letter for the others: R Reports, F Favorites, C Contacts, G Groups, H Channels, B Business; ⌘K finds any list by its name, after the chats.
    - Consequence: a key never moves; Reports and Favorites are one press.
  - B: ⌘1 to ⌘9 your lists 1 to 9; the others only by name with ⌘K.
    - Consequence: fewer keys; Reports is ⌘K, “rep”, Enter.

### Q17. The workflows, the letters on panels and the map, played
- Played in the mockup: every key of [1-people.md](1-people.md#3-product-surface); beside it, each key's uses are counted, and the keys not used yet are marked.
- These details are filled in the mockup:
  - Tab in the box does nothing; today it types a tab ([TextFieldKeyInput.kt:184-188](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/TextFieldKeyInput.kt#L184-L188)); in a pending member's chat, Tab reaches Accept.
  - @ on a selected message goes up, to older messages.
  - The delete and confirm dialogs: ↑ ↓, Enter, Esc; their rows have no letters yet.
  - ⌘N: letters act; ↑ goes into the contact search.
  - Esc after message info or member info returns to the selected message.
- Decided around it: D7 to D21.
- Options:
  - A, recommended: confirm, the details included.
    - Consequence: the spec is written from it.
  - B: change, with a note.
