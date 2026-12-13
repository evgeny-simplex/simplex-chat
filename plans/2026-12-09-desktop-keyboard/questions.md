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
- Drawn: [1-13-workflows.svg](images/1-13-workflows.svg), [1-14-panel-letters.svg](images/1-14-panel-letters.svg), [1-11-keyboard-map.svg](images/1-11-keyboard-map.svg), [1-15-in-messages.svg](images/1-15-in-messages.svg), [1-16-search.svg](images/1-16-search.svg), [1-17-connect.svg](images/1-17-connect.svg).
- Options:
  - A, recommended: confirm.
    - Consequence: the spec is written from it.
  - B: change, with a note.

### Q18. Reaching the mentions of you
- Today:
  - A chat with unread mentions of you has the @ mark in the list ([ChatPreviewView.kt:470-499](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatPreviewView.kt#L470-L499)).
  - In the chat the mention is in the accent colour ([TextItemView.kt:373](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L373)); nothing jumps to it ([ChatView.kt:2645-2793](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L2645-L2793)).
- Decided around it: D8, D16.
- Drawn: [1-18-mentions.svg](images/1-18-mentions.svg).
- Options:
  - A, recommended: ⌘↑, then @ selects the next message that mentions you; across chats, the @ mark and ⌥⇧↓, as today.
    - Consequence: one key; no new screen.
  - B: A, and a Mentions list in the tags row, on ⌘1 to ⌘9 with Q16 A: the chats with unread mentions of you, shown only while there are some, as Reports.
    - Consequence: one more list in the tags row ([ChatListView.kt:1641-1668](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1641-L1668)).

### Q19. What ⌘K finds across chats
- Today:
  - The list's search matches chat names only ([ChatListView.kt:1603-1631](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1603-L1631)).
  - The core already searches the text of all chats ([Commands.hs:753-755](../../src/Simplex/Chat/Library/Commands.hs#L753-L755), [Messages.hs:2491-2502](../../src/Simplex/Chat/Store/Messages.hs#L2491-L2502)); the app does not call it.
- Decided around it: D16.
- Drawn: [1-19-search-all.svg](images/1-19-search-all.svg).
- Options:
  - A, recommended: chats, then messages, as Signal ([LeftPaneSearchHelper.dom.tsx:35-37](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/leftPane/LeftPaneSearchHelper.dom.tsx#L35-L37)).
    - Consequence: Enter on a message opens its chat at it.
    - Consequence: the core reads every message's text per search (`LIKE '%…%'`); it is timed on a large database before it is built.
  - B: chats by name, as today.
    - Consequence: messages are searched one chat at a time, with ⌘F.
