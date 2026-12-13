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
| Q21 | D23: G to the message, Q to the quoted message |

The workflows and their code today: [1-people.md](1-people.md#3-product-surface).
Every proposed key works in a mockup: https://app.simplex.chat/artifacts/p/ep/desktop-keyboard-play (D20).

### Q23. ⌘Q on a selected message
- Today:
  - ⌘Q, Quit in the menu and the Dock run Java's default quit, which exits at once ([DesktopApp.kt:240-241](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/DesktopApp.kt#L240-L241); [_AppEventHandler.java:117](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/com/apple/eawt/_AppEventHandler.java#L117), [170-175](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/com/apple/eawt/_AppEventHandler.java#L170-L175), [547-548](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/com/apple/eawt/_AppEventHandler.java#L547-L548)).
  - The menu's Quit comes from Java's default macOS menu, not from Compose ([NSApplicationAWT.m:111-123](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/native/libosxapp/NSApplicationAWT.m#L111-L123)).
  - On a selected message, letters act with ⌘ too (D9). A ⌘ still held after ⌘↑ turns Q (D23) into ⌘Q.
- What the app can do:
  - macOS gives the window the ⌘Q key press first; then the menu's Quit asks the app to quit ([AWTView.m:317-339](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/native/libawt_lwawt/awt/AWTView.m#L317-L339), [ApplicationDelegate.m:408-411](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/native/libawt_lwawt/awt/ApplicationDelegate.m#L408-L411)). Both reach the app's event thread in that order ([LWWindowPeer.java:1046-1051](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/sun/lwawt/LWWindowPeer.java#L1046-L1051), [_AppEventHandler.java:550-554](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/com/apple/eawt/_AppEventHandler.java#L550-L554)).
  - A quit handler, set with `java.awt.Desktop.setQuitHandler`, receives each quit request and cancels or performs it ([CDesktopPeer.java:122-123](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/sun/lwawt/macosx/CDesktopPeer.java#L122-L123), [_AppEventHandler.java:165-168](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/com/apple/eawt/_AppEventHandler.java#L165-L168), [425-431](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/com/apple/eawt/_AppEventHandler.java#L425-L431)). A cancel also cancels a log-out, restart or shutdown ([MacQuitResponse.java:62](https://github.com/openjdk/jdk17u/blob/fc0500fdcd9a31d4c7292a2fc98a5e68ade21e4a/src/java.desktop/macosx/classes/com/apple/eawt/MacQuitResponse.java#L62)).
  - So the app can cancel only the quit that follows its own ⌘Q key press on a selected message.
- Other apps:
  - Chrome on macOS asks to hold ⌘Q, only when the key quits it; on by default ([app_controller_mac.mm:1020-1024](https://github.com/chromium/chromium/blob/3d239c796f2c86421a2d3a44a4665058ee811230/chrome/browser/app_controller_mac.mm#L1020-L1024), [confirm_quit.cc:18](https://github.com/chromium/chromium/blob/3d239c796f2c86421a2d3a44a4665058ee811230/chrome/browser/ui/cocoa/confirm_quit.cc#L18)).
  - Firefox asks when its quit key quits it; on by default, except on Windows ([firefox.js:379-384](https://github.com/mozilla-firefox/firefox/blob/fe174cf273ba9ec243633da2d4f32cebae81fdbd/browser/app/profile/firefox.js#L379-L384)).
- Windows and Linux: Ctrl+Q acts as Q in every option. Ctrl+Q does nothing in the app today; Windows keeps only Win+Ctrl+Q ([Microsoft](https://support.microsoft.com/en-us/windows/keyboard-shortcuts-in-windows-dcc61a57-8ff0-cffe-9796-cb9706c75eec)); GNOME logs out on Ctrl+Alt+Delete ([media-keys gschema:202-205](https://gitlab.gnome.org/GNOME/gnome-settings-daemon/-/blob/main/data/org.gnome.settings-daemon.plugins.media-keys.gschema.xml.in#L202-205)).
- Decided around it: D3, one list of keys; D9, ⌘ letters on a selected message; D23.
- Drawn: [1-24-cmd-q.svg](images/1-24-cmd-q.svg).
- Options:
  - A, recommended, in the mockup: ⌘Q on a selected message acts as Q, and the app cancels that one quit. ⌘Q with no message selected, Quit in the menu and the Dock, log-out and shutdown quit, as today.
    - Consequence: a held ⌘ never quits; to quit from a selected message, Esc, then ⌘Q.
  - B: ⌘Q on a selected message asks “Quit SimpleX?”, as Firefox; Q acts only without ⌘.
    - Consequence: quitting there takes one press more; a held ⌘ meets a dialog.
  - C: ⌘Q quits, as today; Q acts only without ⌘.
    - Consequence: a held ⌘ after ⌘↑ quits the app.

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
  - Esc after G or Q returns where you were; after a found message, to the search with its text. Today going to a found message closes the search and clears it ([ChatView.kt:819-825](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L819-L825), [1852-1857](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1852-L1857)).
  - In the search field ⌘↑ selects the found messages, for G, Q and the other letters.
- Decided around it: D7 to D23.
- Options:
  - A, recommended: confirm, the details included.
    - Consequence: the spec is written from it.
  - B: change, with a note.
