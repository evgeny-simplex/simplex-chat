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
| Q16 | D17: lists at fixed keys; the other lists: Q20 |
| Q18 | D18: mentions and replies to you |
| Q19 | D19: outside this plan |

The workflows and their code today: [1-people.md](1-people.md#3-product-surface).
Every proposed key works in a mockup: https://app.simplex.chat/artifacts/p/ep/desktop-keyboard-play (D20).

### Q15. ⌃← ⌃→ between open chats
- Today:

  | | ⌃← ⌃→ (Control) | Ctrl+← → as ⌘ (D3) |
  |---|---|---|
  | macOS | macOS switches Spaces on them ([Apple](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac)); the app receives them only after people turn this off ([Apple](https://support.apple.com/guide/mac-help/keyboard-shortcuts-mchlp2262/mac)); in the box: nothing ([KeyMapping.skikoMain.kt:120-134](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L120-L134), [KeyMapping.kt:84](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/KeyMapping.kt#L84)) | ⌘← ⌘→: the start, end of the line in the box ([KeyMapping.skikoMain.kt:81-84](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L81-L84), [Apple](https://support.apple.com/en-us/102650)) |
  | Windows | the previous, next word in the box ([KeyMapping.kt:137-140](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/KeyMapping.kt#L137-L140), [Microsoft](https://support.microsoft.com/en-us/accessibility/windows/keyboard-shortcuts-in-windows)); Windows switches desktops with the Windows key added | as ⌃ |
  | Linux | the previous, next word in the box, the same mapping ([KeyMapping.desktop.kt:33-37](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/desktopMain/kotlin/androidx/compose/foundation/text/KeyMapping.desktop.kt#L33-L37)); GNOME switches workspaces with Super+Page Up, Page Down ([GNOME](https://help.gnome.org/gnome-help/shell-keyboard-shortcuts.html)) | as ⌃ |

  - Outside the box the app does nothing on them: at the window level it handles only Esc ([DesktopApp.kt:126-131](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/DesktopApp.kt#L126-L131)).
  - ⌃Tab reaches the app on every system, as Compose receives Tab itself ([ComposeSceneMediator.desktop.kt:386](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/desktopMain/kotlin/androidx/compose/ui/scene/ComposeSceneMediator.desktop.kt#L386)); today Compose moves the focus on it, as on Tab ([RootNodeOwner.skiko.kt:588-590](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/skikoMain/kotlin/androidx/compose/ui/node/RootNodeOwner.skiko.kt#L588-L590)).
- Decided around it: D3, one list with ⌘ for Ctrl; D11, moving between open chats.
- Options, both in the mockup:
  - A, recommended: ⌘← ⌘→ (Ctrl+← → on Windows, Linux), in an empty box or on a selected message.
    - Consequence: with text in the box, the cursor moves on them, as today; the same rule as for ↑, which edits only in an empty box.
    - Consequence: with a draft, ⌘↑ first.
  - B: ⌃Tab, ⌃⇧Tab, always.
    - Consequence: with a draft too; no left and right.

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
- Decided around it: D7 to D20.
- Options:
  - A, recommended: confirm, the details included.
    - Consequence: the spec is written from it.
  - B: change, with a note.
