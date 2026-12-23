# Desktop keyboard control: decisions

The owner's decisions. An entry without a place was made in the SimpleX group of the Claude Code session.

## Scope

### D1. The desktop app works from the keyboard
- Decision:
  - The desktop app is planned so that people use it fully from the keyboard, with shortcuts.
  - It is a roadmap step of the Claude Code plugin: people at a desktop move between session groups, read, answer and approve without the mouse.
  - The work is planned as a three-part plan, starting from a proposal for the owner.
- Date: 2026-12-09

### D2 (Q1). Everything, chats first
- Decision:
  - Every screen of the desktop app works from the keyboard.
  - The first release covers chats: moving between chats, reading, answering, acting on messages and approving.
  - The second release covers settings, dialogs, profiles and the other screens.
- Date: 2026-12-12
- Place: the plan's page on pagehost, https://app.simplex.chat/artifacts/p/ep/desktop-keyboard, option A of Q1, saved at 13:07 UTC
- Shapes: the order of work in part 3

### D19 (Q19). Search in the messages of all chats is outside this plan
- Decision: finding messages across all chats is not a keyboard matter, and it needs the apps to use a core API; it is not part of this plan.
- Date: 2026-12-13
- Place: the plan's page on pagehost, a note on Q19, saved at 14:26 UTC

### D20. The keys are confirmed by playing them
- Decision: the proposed keys are reviewed in a web mockup of the desktop app where every proposed key works and the uses of each key are counted, so that the keys not used yet are visible.
- Date: 2026-12-13
- Place: the plan's page on pagehost, a note on Q17, saved at 14:24 UTC
- Shapes: Q17

## Keys

### D3 (Q2). One list of keys on all systems
- Decision:
  - The keys are the same on macOS, Windows and Linux.
  - On macOS, ⌘ takes the place of Ctrl and ⌥ is Alt.
- Date: 2026-12-12
- Place: the plan's page on pagehost, option A of Q2, saved at 13:07 UTC
- Shapes: R10

### D4 (Q3). Shortcuts are changed in a file, as in Claude Code
- Decision:
  - People can change the shortcuts in a file, as Claude Code's keybindings file.
  - The app has no settings screen for changing them.
- Date: 2026-12-12
- Place: the plan's page on pagehost, option C of Q3, saved at 13:07 UTC
- Shapes: R9, R11

### D12 (Q10). In the file, `ctrl` means ⌘ on macOS, as Telegram's file
- Decision:
  - The key names of the file are Claude Code's, except that `ctrl` means ⌘ on macOS and Ctrl elsewhere, as in Telegram Desktop's file.
  - So one file works on every system.
- Date: 2026-12-12
- Place: the plan's page on pagehost, option C of Q10, saved at 23:41 UTC
- Shapes: R11

### D13 (Q12). Enter on someone else's selected message replies
- Decision: Enter on a selected message edits it when it is one's own, and starts a reply to it otherwise.
- Date: 2026-12-12
- Place: the plan's page on pagehost, option A of Q12, saved at 23:39 UTC
- Shapes: R6

### D14 (Q13). ⌘R and ⌘D act only on a selected message
- Decision: with no message selected, ⌘R and ⌘D do nothing; ⌘↑ selects a message first.
- Date: 2026-12-12
- Place: the plan's page on pagehost, option A of Q13, saved at 23:40 UTC
- Shapes: R13

### D15 (Q14). The map on Control+M on macOS
- Decision: on macOS the keyboard map opens with Control+M, and ⌘M stays Minimize; elsewhere it is Ctrl+M.
- Date: 2026-12-12
- Place: the plan's page on pagehost, option A of Q14, saved at 23:40 UTC
- Shapes: R9, R10

### D16 (Q11). All of three people's work without the mouse
- Decision:
  - The keys are designed from the workflows of three kinds of people:
    - a casual user
    - a professional user with many active chats
    - a community moderator with many chats, who replies to members in the chats with admins
  - Each of them does all of their work without the mouse.
  - Moving from chat to chat in the chat list, and between the open chats, such as a group and its chat with admins, has its own keys.
  - Chat info, links, the chat with admins, and blocking and unblocking members have their keys.
- Date: 2026-12-12
- Place: the plan's page on pagehost, option B of Q11 with a note, saved at 23:39 UTC; and the session's SimpleX group
- Shapes: the workflows of part 1, R3, R14

### D17 (Q16). Lists at fixed keys
- Decision:
  - ⌘1 to ⌘9 / Ctrl+1 to Ctrl+9 choose lists, as Telegram's folders.
  - A list's key never changes: lists that appear or hide in the row do not move the others' keys.
  - Every list is reached from the keyboard, also beyond the ninth.
- Date: 2026-12-13
- Place: the plan's page on pagehost, option A of Q16 with a note, saved at 14:23 UTC
- Shapes: R3; the keys of the other lists: D26

### D18 (Q18). The next mention of you includes replies to your messages
- Decision:
  - ⌘↑, then @, selects the next message that mentions you or replies to one of your messages.
  - Mentions and replies count alike here, as they do for a chat's unread mentions.
- Date: 2026-12-13
- Place: the plan's page on pagehost, option A of Q18 with a note, saved at 14:26 UTC
- Shapes: R6

### D21 (Q15). ⌘← ⌘→ between open chats
- Decision:
  - ⌘← ⌘→ / Ctrl+← → move between the open chats, as they sit: the group, its chat with admins or a member's chat, its reports.
  - They act in an empty message box or on a selected message; with text in the box they move the cursor, as today.
- Date: 2026-12-13
- Place: the session's SimpleX group, after playing the mockup; option A of Q15
- Shapes: R3

### D22. One key to a found message's place and to a forward's source
- Decision:
  - On a selected message, one key goes to a found message's place in the chat and to a forwarded message's source, as the apps show both as the same go-to button.
  - Enter on a selected message keeps editing one's own and replying to others' (D13); it is not used for going to a message.
- Date: 2026-12-13
- Place: the session's SimpleX group
- Shapes: R6, R16; the keys: D23

### D23 (Q21). G to the message, Q to the quoted message
- Decision:
  - G on a selected message goes to the message itself: a found message's place in the chat, or a forwarded message's source.
  - Q on a selected message goes to the message it quotes: the quoted message, or a report's reported message.
  - The two keys are separate because a found message can also quote one.
- Date: 2026-12-13
- Place: the plan's page on pagehost, a note on Q21, saved at 23:30 UTC
- Shapes: R6, R16; ⌘Q on a selected message: D24

### D24 (Q23). ⌘Q on a selected message acts as Q
- Decision:
  - ⌘Q on a selected message goes to the quoted message, as Q (D23).
  - On macOS the app cancels the quit that this key press requests.
  - These quit the app, as today:
    - ⌘Q with no message selected
    - Quit in the menu and in the Dock
  - On Windows and Linux, Ctrl+Q on a selected message acts as Q.
- Date: 2026-12-23
- Place: the cc open-questions page, option A of Q23, saved at 23:07 UTC
- Shapes: R6

### D25 (Q22). ⌘⇧ arrows: the previous, next list and profile
- Decision:
  - ⌘⇧← ⌘⇧→ / Ctrl+Shift+← → choose the previous, next list.
  - ⌘⇧↑ ⌘⇧↓ / Ctrl+Shift+↑ ↓ choose the previous, next profile.
  - They act in an empty message box or on a selected message, as ⌘← ⌘→ (D21).
  - With text in the box they select text, as today.
- Date: 2026-12-23
- Place: the cc open-questions page, option A of Q22, saved at 23:10 UTC
- Shapes: R3

### D26 (Q20). The other lists by name with ⌘K
- Decision:
  - ⌘1 to ⌘9 / Ctrl+1 to Ctrl+9 choose your own lists 1 to 9 (D17).
  - The preset lists and your lists after the ninth are chosen by name with ⌘K, after the chats.
  - Reports, for example, is ⌘K, “rep”, Enter.
- Date: 2026-12-23
- Place: the cc open-questions page, option B of Q20, saved at 23:11 UTC
- Shapes: R3

### D6 (Q6). Replaced by D7 to D11
- The answer to Q6, the shortcuts of the area design, was replaced on the same day by D7 to D11; its text is in the history of this file.

### D7 (Q5). No active areas
- Decision:
  - The window has no keyboard areas and no key to move between them; F6 is not used.
  - Telegram and Signal have no such model.
  - ↑ in an empty message box keeps editing the last own message; it never moves into the messages, as Slack's changed ↑ did.
- Date: 2026-12-12
- Place: the session's SimpleX group
- It answers Q5 and replaces the areas of part 1, with their rule R2.

### D8. The obvious key for each common action
- Decision:
  - The keys follow what people do in the app most, not the layout of the window and not the mouse.
  - Each common action is one key press, with no menu to read; opening the menu may be one key, for the rare actions.
  - Letters are used heavily, not only Ctrl combinations, and they are mnemonic.
  - It works like a game: the whole app from the keyboard; new people find the keys obvious, and frequent users learn them and go fast.
  - Superhuman is the reference for the use of letters; Telegram and Signal for chats.
- Date: 2026-12-12
- Place: the session's SimpleX group
- Shapes: R3 to R8

### D9. The owner's keys for messages
- Decision:
  - ⌘D / Ctrl+D deletes the message.
  - ⌘R / Ctrl+R replies to it.
  - ⌘V / Ctrl+V shows it full screen, whatever the message is.
  - ⌘F / Ctrl+F forwards it.
  - ↑ edits the last own message, as today.
  - ⌘↑ / Ctrl+↑ moves the selection into the messages, so that ⌘D, ⌘R and ⌘V act on the selected message.
  - Enter on a selected message edits it, when it is one's own.
- Date: 2026-12-12
- Place: the session's SimpleX group
- Shapes: R5, R6, R13

### D10. The keyboard map on ⌘M / Ctrl+M
- Decision: ⌘M / Ctrl+M shows a map of the keyboard with what each key does.
- Date: 2026-12-12
- Place: the session's SimpleX group
- Shapes: R9; the macOS key: D15

### D11. Every chat, and every open chat, from the keyboard
- Decision:
  - People move fluidly between all chats, whatever the layout.
  - People move between the open chats: two can be open today, and more are coming.
- Date: 2026-12-12
- Place: the session's SimpleX group
- Shapes: R3

## Look

### D5 (Q4). The focus mark is a ring
- Decision:
  - The element that keys act on has a ring in the accent colour after a key press.
  - A mouse click hides it, so people using the mouse see no change.
- Date: 2026-12-12
- Place: the plan's page on pagehost, option A of Q4, saved at 13:08 UTC
- Shapes: R1
