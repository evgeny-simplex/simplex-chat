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
| Q16 | D17: lists at fixed keys; the other lists: D26 |
| Q18 | D18: mentions and replies to you |
| Q19 | D19: outside this plan |
| Q20 | D26: your lists on ⌘1 to ⌘9, the other lists by name with ⌘K |
| Q21 | D23: G to the message, Q to the quoted message |
| Q22 | D25: ⌘⇧ arrows for the previous, next list and profile |
| Q23 | D24: ⌘Q on a selected message acts as Q |

The workflows and their code today: [1-people.md](1-people.md#3-product-surface).
Every proposed key works in a mockup: https://app.simplex.chat/artifacts/p/ep/desktop-keyboard-play (D20).

### Q17. The workflows, the letters on panels and the map, played
- Played in the mockup: every key of [1-people.md](1-people.md#3-product-surface); beside it, each key's uses are counted, and the keys not used yet are marked.
- These details are filled in the mockup:
  - Tab in the box does nothing; today it types a tab ([TextFieldKeyInput.kt:184-188](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/TextFieldKeyInput.kt#L184-L188)); in a pending member's chat, Tab reaches Accept.
  - @ on a selected message goes up, to older messages.
  - The delete and confirm dialogs: ↑ ↓, Enter, Esc; their rows have no letters yet.
  - ⌘N: letters act; ↑ goes into the contact search.
  - Esc after message info or member info returns to the selected message.
  - Esc after G or Q returns where you were; after a found message, to the search with its text. Today going to a found message closes the search and clears it ([ChatView.kt:819-825](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L819-L825), [1852-1857](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1852-L1857)).
  - In the search field ⌘↑ selects the found messages, for G, Q and the other letters.
- Decided around it: D7 to D26.
- Options:
  - A, recommended: confirm, the details included.
    - Consequence: the spec is written from it.
  - B: change, with a note.
