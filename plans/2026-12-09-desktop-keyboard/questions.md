# Desktop keyboard control: open questions

Answered:

| Question | Answer |
|---|---|
| Q1 | D2 |
| Q2 | D3 |
| Q3 | D4 |
| Q4 | D5 |
| Q6 | D6, without the key between areas, which is Q5 |

Each question starts from what the app does today; [1-people.md](1-people.md#1-problem) has the full table with the code.

## Keys

### Q5. The key that moves between areas
- Today: Tab and Shift+Tab move through every element; Ctrl+Tab acts as Tab ([RootNodeOwner.skiko.kt:588-595](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/skikoMain/kotlin/androidx/compose/ui/node/RootNodeOwner.skiko.kt#L588-L595)).
- The owner asked why F6, and not Ctrl+Tab or ⌘Tab or another key.
- Decided around it: D3, one list with ⌘ for Ctrl on macOS; D4, any key can be set in the file.
- Facts for each key: [1-people.md, The window's four areas](1-people.md#the-windows-four-areas), [1-07-area-keys.svg](images/1-07-area-keys.svg).
- Options:
  - A, recommended: F6 and Shift+F6.
    - Consequence: as Slack, Discord, Element and Windows; free in the app; Fn+F6 on Mac laptops.
  - B: Ctrl+Tab and Ctrl+Shift+Tab, Control+Tab also on macOS.
    - Consequence: ⌘Tab is the macOS app switcher, so macOS differs from D3; Signal and Telegram use Ctrl+Tab for chats, browsers for tabs.
  - C: ⌘1 to ⌘4 / Ctrl+1 to Ctrl+4, one key for each area.
    - Consequence: direct; in Signal and Telegram these keys open chat N.
  - D: ⌘[ and ⌘] / Ctrl+[ and Ctrl+].
    - Consequence: free in the app; back and forward in Slack and Finder.
  - E: Alt+← and Alt+→.
    - Consequence: on macOS they move a word in the message box; back in Windows.
  - F: no area key; Tab, Shift+Tab and the shortcuts.
    - Consequence: nothing new; dozens of presses to reach a message.

### Q10. The key names in the file
- Today: there is no file.
- Decided around it: D3, one list with ⌘ for Ctrl on macOS; D4, the file as Claude Code's.
- Claude Code's names: `ctrl` is Ctrl, `cmd` is ⌘, and chords such as `ctrl+k ctrl+s` are allowed ([docs](https://code.claude.com/docs/en/keybindings)).
- Mockup: [1-10-file-keys.svg](images/1-10-file-keys.svg).
- Options:
  - A, recommended: Claude Code's names, plus `mod` for ⌘ on macOS and Ctrl elsewhere; one key for each line, no chords.
    - Consequence: one file works on every system, as D3's one list.
  - B: exactly Claude Code's names and chords.
    - Consequence: a file for macOS and Windows needs both lines.
  - C: `ctrl` means ⌘ on macOS, as Telegram Desktop's file.
    - Consequence: one file for every system; unlike Claude Code's `ctrl`.

## The list of shortcuts and the file

### Q7. Where the list of shortcuts opens
- Today: the app has no list of shortcuts.
- Decided around it: D6, ⌘/ / Ctrl+/ opens it; D4, the shortcuts are changed in a file and the list shows the keys in effect.
- Mockup: [1-08-shortcut-list.svg](images/1-08-shortcut-list.svg).
- Options:
  - A, recommended: over the chat, as a Markdown file opens today; Esc closes it.
    - Consequence: room for the keys, their names and the actions' names in one row.
  - B: a Settings page over the chat list, 388 dp wide.
    - Consequence: narrow, two lines for each key; found in Settings too.

### Q8. Opening the file
- Today: there is no file; Claude Code opens or creates its file with `/keybindings` ([docs](https://code.claude.com/docs/en/keybindings)).
- Decided around it: D4, no screen to change the keys.
- Mockup: [1-08-shortcut-list.svg](images/1-08-shortcut-list.svg), the "Edit in file" button.
- Options:
  - A, recommended: an "Edit in file" button in the list creates the file, if it is missing, with an empty `bindings` list, and opens it in the system's editor for JSON; the list shows its path.
    - Consequence: as Claude Code's `/keybindings`.
  - B: the list shows only the file's path.
    - Consequence: nothing to build; people find and create the file themselves.

### Q9. Where problems in the file show
- Today: there is no file; Claude Code writes problems to its debug log, seen with `--debug` ([docs](https://code.claude.com/docs/en/keybindings)).
- Decided around it: D4; a line with a problem is not used, and the default of its key stays (1-people.md, The shortcuts file).
- Mockup: [1-09-file-problems.svg](images/1-09-file-problems.svg).
- Options:
  - A, recommended: a red box at the top of the list of shortcuts, a line for each problem.
    - Consequence: seen when people check their keys; nothing interrupts.
  - B: only in the app's log, as Claude Code.
    - Consequence: nothing to build; most people never see a problem.
  - C: an alert each time the file is read with a problem.
    - Consequence: noticed at once; it shows at every start until the file is fixed.
