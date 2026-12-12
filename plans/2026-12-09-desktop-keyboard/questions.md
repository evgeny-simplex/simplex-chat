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
| Q7, Q8, Q9 | merged into Q11: the map replaces the list of shortcuts |

The table of today: [1-people.md](1-people.md#1-problem).

### Q11. The keys and the map, as drawn
- Today: no shortcuts beyond Enter, ↑, ⌘V, ⌘C, Esc.
- Decided around it: D7 to D11, the owner's keys.
- Drawn: [1-11-keyboard-map.svg](images/1-11-keyboard-map.svg), [1-12-selected-message.svg](images/1-12-selected-message.svg), the key table of 1-people.md.
- Also in it:
  - the map opens over the chat, with "Edit in file", and a red box for lines of the file not used
  - a selected message's letters show in the box
  - a chat that opens has the cursor in its box
  - Tab leaves the box
- Options:
  - A, recommended: confirm.
    - Consequence: the spec is written from it.
  - B: change, with a note.

### Q12. Enter on someone else's selected message
- Today: no selection; Enter sends.
- Decided around it: D9, Enter edits one's own.
- Options:
  - A, recommended: reply.
    - Consequence: as Telegram's ⌃↑, which starts a reply.
  - B: full screen.
    - Consequence: the same as V.
  - C: its menu.
    - Consequence: the same as Space.

### Q13. ⌘R and ⌘D with no message selected
- Today: they do nothing.
- Decided around it: D9, they act on the selected message.
- Options:
  - A, recommended: nothing; ⌘↑ selects first.
    - Consequence: one rule: these keys act only on a selection.
  - B: the newest message.
    - Consequence: one press less for a reply; ⌘V and ⌘F still paste and search.

### Q14. ⌘M on macOS
- Today: in macOS apps, ⌘M minimizes the window ([Apple](https://support.apple.com/en-us/102650)).
- Decided around it: D3, ⌘ for Ctrl; D10, the map on Ctrl+M.
- Options:
  - A, recommended: Control+M on macOS.
    - Consequence: ⌘M stays free for Minimize, as in other Mac apps; one more exception, as ⌃Tab.
  - B: ⌘M.
    - Consequence: as the other keys; in this app, ⌘M is not Minimize.

### Q10. The key names in the file
- Today: there is no file.
- Decided around it: D3; D4, as Claude Code's file, where `ctrl` is Ctrl and `cmd` is ⌘ ([docs](https://code.claude.com/docs/en/keybindings)).
- Drawn: [1-10-file-keys.svg](images/1-10-file-keys.svg).
- Options:
  - A, recommended: Claude Code's names, plus `mod` for ⌘ or Ctrl; no chords.
    - Consequence: one file on every system.
  - B: exactly Claude Code's, chords too.
    - Consequence: macOS and Windows lines both needed.
  - C: `ctrl` means ⌘ on macOS, as Telegram's file.
    - Consequence: one file; unlike Claude Code.
