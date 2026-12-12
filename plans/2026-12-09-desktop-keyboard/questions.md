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

The workflows and their code today: [1-people.md](1-people.md#3-product-surface).

### Q15. The key between open chats
- Today: a group and its chat with admins, a member's chat or its reports can be open side by side ([MemberSupportChatView.kt:162](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/MemberSupportChatView.kt#L162), [GroupReportsView.kt:82](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupReportsView.kt#L82)); moving between them is a click.
- Decided around it: D11, moving between open chats.
- Options:
  - A, recommended: ⌃Tab, ⌃⇧Tab, as browser tabs.
    - Consequence: free in the message box; Control on macOS too.
  - B: ⌥← ⌥→, left and right, as they sit.
    - Consequence: on macOS, ⌥← ⌥→ no longer move a word in the box ([KeyMapping.skikoMain.kt:146-147](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L146-L147)).

### Q16. ⌘1 to ⌘9
- Today: the lists above the chat list are clicked: Favorites, Contacts, Groups, Channels, Business, Notes, Reports, own lists ([ChatListView.kt:63-69](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L63-L69), [1330-1380](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1330-L1380)).
- Decided around it: D11, every chat from the keyboard.
- Options:
  - A, recommended: the lists, as Telegram's folders.
    - Consequence: the moderator's Reports, the professional's own lists: one key.
  - B: chat 1 to 9 of the list, as Signal.
    - Consequence: the places change as messages arrive.

### Q17. The workflows, the letters on panels and the map, as drawn
- Today: the mouse for all but sending.
- Decided around it: D7 to D16.
- Drawn: [1-13-workflows.svg](images/1-13-workflows.svg), [1-14-panel-letters.svg](images/1-14-panel-letters.svg), [1-11-keyboard-map.svg](images/1-11-keyboard-map.svg).
- Options:
  - A, recommended: confirm.
    - Consequence: the spec is written from it.
  - B: change, with a note.
