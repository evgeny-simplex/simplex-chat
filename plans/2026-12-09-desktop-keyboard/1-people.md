# Desktop keyboard control

Part 1 of the plan, for people.
- Decisions: [2-decisions.md](2-decisions.md)
- Open questions: [questions.md](questions.md)

Status: a proposal for the owner.
- Decided: D1 to D5, D7 to D16.
- Proposed under them: every key below that is not the owner's own; Q17 confirms them.
- Open: Q15 to Q17.
- ⌘ is Ctrl on Windows and Linux (D3); ⌥ is Alt; the map is Control+M on macOS (D15).

## 1. Problem

Today the keyboard sends messages and edits the last one.
Everything else is the mouse: switching chats, replying, info, members, links, moderation.

![Today](images/1-01-today.svg)

| What people do | Today | Code |
|---|---|---|
| Send; new line | Enter; Shift+Enter | [PlatformTextField.desktop.kt:153-165](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L153-L165) |
| Edit the last own message | ↑ in an empty box | [PlatformTextField.desktop.kt:166-168](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L166-L168) |
| Paste files, images | ⌘V | [PlatformTextField.desktop.kt:169-208](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L169-L208) |
| Close a screen or dialog | Esc | [DesktopApp.kt:126-131](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/DesktopApp.kt#L126-L131) |
| Everything else | click, right-click, or Tab through every element | [RootNodeOwner.skiko.kt:588-595](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/ui/ui/src/skikoMain/kotlin/androidx/compose/ui/node/RootNodeOwner.skiko.kt#L588-L595), [Modifier.desktop.kt:81](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Modifier.desktop.kt#L81) |

## 2. User stories

Three people, each doing all their work without the mouse (D16).

| | Who | Their day |
|---|---|---|
| U16 | A casual user, a few chats | Reads new messages, replies, reacts, sends a file or an image, starts and finds a chat, answers a call |
| U17 | A professional, many active chats | Triages unread first, jumps between chats and lists, searches, forwards, copies, adds to lists, mutes, marks unread |
| U18 | A moderator, many groups and channels | Handles reports and members' chats with admins beside the group, replies to members, deletes, blocks, changes roles, manages links and settings |

The stories of earlier drafts stay: U1 approve a Claude request; U2 to U15 as the steps below.

## 3. Product surface

### The three workflows

![Workflows](images/1-13-workflows.svg)

#### Casual user (U16)

| Step | Keys | What happens | Today |
|---|---|---|---|
| New messages | ⌥⇧↓ | the next chat with new messages opens; the cursor is in its box | click a chat ([ChatListNavLinkView.desktop.kt:37-40](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.desktop.kt#L37-L40)) |
| Read | PgUp, PgDn | scroll | mouse wheel |
| Reply | ⌘↑, R | the last message is selected, then the reply is set; type, Enter | right-click, Reply ([ChatItemView.kt:415-422](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L415-L422)) |
| React | ⌘↑, E; ← →, Enter | the reactions row; one is set | right-click, reactions ([ChatItemView.kt:411-413](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L411-L413)) |
| Send a file | ⌘O | the file picker; or ⌘V a copied file | attach button ([ComposeView.kt:1339-1370](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeView.kt#L1339-L1370)) |
| See an image | ⌘↑ to it, V; ← →; Esc | full screen; other images; back | click the image ([ImageFullScreenView.kt:35-45](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ImageFullScreenView.kt#L35-L45)) |
| Save a file | ⌘↑ to it, S | the save dialog | right-click, Save ([ChatItemView.desktop.kt:34-35](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.desktop.kt#L34-L35)) |
| Play a voice message | ⌘↑ to it, P | plays; P again pauses | its play button ([CIVoiceView.kt:38](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/CIVoiceView.kt#L38)) |
| Start a chat | ⌘N; L, P, G or C | a one-time link to send; paste a link; a new group or channel | pencil button ([ChatListView.kt:614-617](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L614-L617)), [NewChatSheet.kt:189-204](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/NewChatSheet.kt#L189-L204) |
| Find a chat | ⌘K, type, ↑ ↓, Enter | the chat opens | the search field ([ChatListView.kt:846-872](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L846-L872)) |
| A call | ⌘↵ accept; ⌘⌫ reject; Esc ignore | the call starts in the browser, as today | its buttons ([IncomingCallAlertView.kt:66-68](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/call/IncomingCallAlertView.kt#L66-L68), [CallView.desktop.kt:169-184](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/call/CallView.desktop.kt#L169-L184)) |
| Call someone | ⌘I, C or V | audio or video call | info buttons ([ChatInfoView.kt:566-567](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatInfoView.kt#L566-L567)) |
| Profile, address, settings | ⌘P; ⌘, | the profile menu; Settings | avatar button ([ChatListView.kt:653-655](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L653-L655)), [UserPicker.kt:223-296](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/UserPicker.kt#L223-L296) |

#### Professional (U17)

| Step | Keys | What happens | Today |
|---|---|---|---|
| Unread only | ⌘⇧U | the list shows unread chats; again: all | filter button ([ChatListView.kt:776-790](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L776-L790)) |
| Through them | ⌥↓, ⌥↑ | the next, previous chat of the shown list opens | click each |
| A list | ⌘1 to ⌘9 | Favorites, Groups, Contacts, own lists; again: all | the tags row ([ChatListView.kt:1330-1380](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1330-L1380), kinds at [63-69](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L63-L69)) |
| Jump by name | ⌘K | as above | |
| Search in the chat | ⌘F, type; Esc | matches; closed | menu, Search ([ChatView.kt:1315-1320](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1315-L1320)) |
| Forward | ⌘↑, F; type the chat, Enter | sent | right-click, Forward ([ChatItemView.kt:481-484](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L481-L484)), [ShareListView.kt:25](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ShareListView.kt#L25) |
| Several messages | ⌘↑, X, ⇧↑ ⇧↑; F or D | selected; forwarded or deleted | right-click, Select ([ChatItemView.kt:504-507](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L504-L507)) |
| Copy | ⌘↑, C | the text is copied | right-click, Copy ([ChatItemView.kt:452-455](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L452-L455)) |
| Lists, Favorites | ⌘T; ↑ ↓, Enter | the chat is added or removed | chat menu, lists ([ChatListNavLinkView.kt:397-412](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.kt#L397-L412), [TagListView.kt:104](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/TagListView.kt#L104)) |
| Mark unread | ⌘U | the open chat is unread; again: read | chat menu ([ChatListNavLinkView.kt:372-395](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.kt#L372-L395)) |
| Mute | ⌘I, N | muted; N again: on | menu ([ChatView.kt:1375-1392](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1375-L1392)) |
| Another profile | ⌘P; ↑ ↓, Enter | switched | avatar button, as above |

#### Moderator (U18)

| Step | Keys | What happens | Today |
|---|---|---|---|
| Groups with reports | ⌘1 to ⌘9: Reports | the list of groups with reports | the tags row, Reports ([ChatListView.kt:63](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L63)) |
| Reports | ⌘I, R | the reports open beside the group | the reports bar ([ChatView.kt:1696-1723](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1696-L1723)), info ([GroupChatInfoView.kt:793-800](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupChatInfoView.kt#L793-L800)), [GroupReportsView.kt:82](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupReportsView.kt#L82) |
| Act on a report | ⌘↑; D, A or B | the message deleted for all; the report archived; the author blocked | report menu ([ChatItemView.kt:399-407](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L399-L407)) |
| Back to the group | ⌃Tab | the cursor in the group's box | click the group |
| Chats with members | ⌘I, A; ↓, Enter | the list; a member's chat opens beside the group | the bar ([ChatView.kt:1725-1753](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1725-L1753)), info ([GroupChatInfoView.kt:789-792](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupChatInfoView.kt#L789-L792)), [MemberSupportView.kt:134-152](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/MemberSupportView.kt#L134-L152) |
| Reply to the member | type, Enter; or ⌘↑, R | sent in the chat with admins | its box ([MemberSupportChatView.kt:162](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/MemberSupportChatView.kt#L162)) |
| Accept a pending member | in the list: A; in their chat: Tab, Enter | accepted | row menu ([MemberSupportView.kt:273](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/MemberSupportView.kt#L273)), bar ([ComposeContextPendingMemberActionsView.kt:43-69](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeContextPendingMemberActionsView.kt#L43-L69)) |
| Delete for everyone | ⌘↑, D | the moderation dialog, as today | right-click, Moderate ([ChatItemView.kt:496-499](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L496-L499)) |
| Block, unblock | ⌘↑, B; B again | the author blocked for all; unblocked | member info ([GroupMemberInfoView.kt:450-452](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMemberInfoView.kt#L450-L452)), member menu ([GroupChatInfoView.kt:1298-1303](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupChatInfoView.kt#L1298-L1303)) |
| Member info, role, remove | ⌘↑, M; then R, K | the author's info; the role picker; remove | click the avatar ([ChatView.kt:522-529](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L522-L529)), [GroupMemberInfoView.kt:622](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMemberInfoView.kt#L622), [457](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMemberInfoView.kt#L457) |
| Members | ⌘I, M; type; ↑ ↓; Enter, or B, K on a row | found; their info; blocked, removed | info, members ([GroupChatInfoView.kt:851-909](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupChatInfoView.kt#L851-L909)) |
| Group link | ⌘L; C copy, S share in a chat | copied; sent | menu ([ChatView.kt:1333-1342](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1333-L1342)), [GroupLinkView.kt:251-282](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupLinkView.kt#L251-L282) |
| Invite | ⌘I, + | contacts to add | [AddGroupMembersView.kt:38](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/AddGroupMembersView.kt#L38) |
| Group settings | ⌘I; P, W, E | preferences, welcome, profile | [GroupChatInfoView.kt:811-821](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupChatInfoView.kt#L811-L821) |
| A member's own view | ⌘I, A | the chat with admins, beside the group | [GroupChatInfoView.kt:801-804](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupChatInfoView.kt#L801-L804), [ChatView.kt:508-519](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L508-L519) |

### Letters on panels

![Letters on panels](images/1-14-panel-letters.svg)

- A panel, menu or dialog shows each row's letter; the letter chooses it.
- ↑ ↓ and Enter work too; Esc goes back.
- Where a field has the cursor, letters type in it.

| Panel | Letters |
|---|---|
| Group info (⌘I) | F search, + add, N mute, L link, A chats with members or with admins, R reports, E profile, W welcome, P preferences, T delete after, M members, X leave |
| Contact info (⌘I) | F search, C call, V video, N mute, Y verify, P preferences, T delete after, L their address |
| Member info (M) | M message, C call, V video, A chat with member, Y verify, R role, B block or unblock, K remove, D delete their messages |
| A member's row | Enter info, B block or unblock, K remove |
| Chats with members | Enter open, A accept, D delete the chat |
| Group link (⌘L) | C copy, S share in a chat, D delete the link |
| New chat (⌘N) | L one-time link, P paste a link, G group, C channel; typing searches contacts |
| Profiles (⌘P) | ↑ ↓ profiles, A address, P preferences, S settings |

### The keyboard map

![Keyboard map](images/1-11-keyboard-map.svg)

### The keys

| Where | Keys |
|---|---|
| Chats | ⌥↓ ⌥↑ next, previous · ⌥⇧↓ ⌥⇧↑ unread · ⌘K find · ⌘1 to ⌘9 lists · ⌘⇧U unread only · ⌃Tab open chats |
| The open chat | ⌘I info · ⌘L link · ⌘T lists · ⌘U unread · ⌘F search · ⌘O attach · ⌘E emoji |
| Messages | ⌘↑ ⌘↓ select · then R reply, E react, C copy, V view, F forward, D delete, I info, S save, P play, X select, Space menu, Tab links; B block, M member (moderators) |
| Enter | send; on a selected message: edit one's own, reply to others' (D13) |
| Esc | back to typing; cancel a reply or edit; close what is open |
| App | ⌘N new chat · ⌘P profiles · ⌘, settings · ⌘= ⌘− ⌘0 zoom · map: Ctrl+M |
| Calls | ⌘↵ accept · ⌘⌫ reject · Esc ignore |

![Selected message](images/1-12-selected-message.svg)

### When a key acts on the message, the chat or the text

| Key | A message is selected | Otherwise |
|---|---|---|
| ⌘V | full screen | paste |
| ⌘F | forward | search in the chat |
| ⌘C | copy the message | copy the selected text |
| ⌘E | react | emoji |
| ⌘I | message info | chat info |
| ⌘S | save its file | nothing |
| ⌘R, ⌘D | reply, delete | nothing (D14) |
| Letters | act on it | type |

- ⌘ with other letters (K, L, T, U, P, N, 1 to 9) always acts on the chat.
- ⌘↑ in a box with text selects; it no longer moves the cursor to the start (macOS) or a paragraph up ([KeyMapping.skikoMain.kt:85](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L85), [KeyMapping.kt:141](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/KeyMapping.kt#L141)).
- ⌥↑ ⌥↓ switch chats; on macOS they no longer move by paragraph ([KeyMapping.skikoMain.kt:144-149](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L144-L149)).
- ⌃Tab is Control on macOS too: ⌘Tab is the app switcher ([Apple](https://support.apple.com/en-us/102650)).

### The shortcuts file (D4, D12)

As Claude Code's keybindings file ([docs](https://code.claude.com/docs/en/keybindings)); `ctrl` is ⌘ on macOS and `meta` is Control there, as in Telegram's file ([shortcuts.cpp:289-299](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.cpp#L289-L299)).

```json
{
  "bindings": [
    { "context": "Global", "bindings": { "ctrl+j": "app:findChat", "ctrl+k": null } },
    { "context": "Message", "bindings": { "q": "message:reply" } }
  ]
}
```

- `keybindings.json` beside `settings.properties` ([Resources.desktop.kt:44](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Resources.desktop.kt#L44)): `~/.config/simplex/` on macOS and Linux ([Platform.desktop.kt:7](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Platform.desktop.kt#L7)), `%AppData%\SimpleX\` on Windows ([Platform.desktop.kt:16](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Platform.desktop.kt#L16)).
- Contexts: `Global`, `MessageBox`, `Message`, `Panel` (info, members, menus, dialogs).
- "Edit in file" on the map creates and opens it; a line not used shows in red on the map.

![File problems](images/1-09-file-problems.svg)

### Conventions

| Action | Proposed | Telegram | Signal | Superhuman |
|---|---|---|---|---|
| Next, previous chat | ⌥↓ ⌥↑ | Alt+↓ ↑ | ⌥↓ ⌥↑ | J, K |
| Unread chat | ⌥⇧↓ ⌥⇧↑ | – | ⌥⇧↓ ⌥⇧↑ | – |
| Find a chat | ⌘K | Ctrl+F | ⌘F | / |
| Lists | ⌘1 to ⌘9 | Ctrl+1 to 8, folders or pinned chats | ⌘1 to ⌘9, chats | ⌘1 to ⌘9, tabs |
| Unread only | ⌘⇧U | – | – | Shift+U |
| Open chats | ⌃Tab | Ctrl+Tab, switcher | Ctrl+Tab, next chat | – |
| Select a message | ⌘↑ | Ctrl+↑, reply to it | ⌘J | X |
| Reply, forward | R, F | – | ⌘⇧R, ⌘⇧S | R, F |
| Links in a message | Tab | – | – | Tab |
| Its menu | Space | Ctrl+Space | ⇧F10 | ⌘K |
| Mark unread | ⌘U | – | – | U |
| All keys | Ctrl+M | a list in the app | ⌘/ | ?, ⌘K |
| Answer a call | ⌘↵ | – | ⌃⇧V, ⌃⇧A on macOS; Alt elsewhere | – |

Sources:
- Telegram Desktop: [shortcuts.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.cpp), [history_widget.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/history/history_widget.cpp), [keys_legend.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/boxes/keys_legend.cpp).
- Signal Desktop: [ShortcutGuide.dom.tsx](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/ShortcutGuide.dom.tsx), [menu.std.ts](https://github.com/signalapp/Signal-Desktop/blob/main/app/menu.std.ts).
- Superhuman: [help](https://help.superhuman.com/hc/en-us/articles/46005701270541-Keyboard-Shortcuts-in-Superhuman-Mail); its letters from a [third-party list](https://tutorialtactic.com/wp-content/uploads/2023/08/Superhuman-Shortcuts-PDF.pdf).

## 4. Flows

A moderator answers a member beside the group:

```mermaid
sequenceDiagram
  participant M as Moderator
  participant A as App
  M->>A: ⌘I, A: chats with members
  M->>A: ↓, Enter: alice's chat opens beside the group
  M->>A: types, Enter: sent to alice and the admins
  M->>A: ⌃Tab: back to the group
  M->>A: ⌘↑ ⌘↑, B: alice's spam message, its author blocked
```

## 5. Principles and rules

### R1 (U9). The ring
- What the keys act on has the ring after a key press, as option A of [1-03-focus-mark.svg](images/1-03-focus-mark.svg).
- Decision: D5.

### R3 (U2, U3, U13, U17). Chats
- ⌥↓ ⌥↑ open the next, previous chat of the shown list; with ⇧: unread.
- ⌘K find; ⌘1 to ⌘9 lists (Q16); ⌘⇧U unread only.
- ⌃Tab the next open chat: the group, its chat with admins or a member's chat, its reports (Q15).
- Decisions: D8, D11, D16.

### R4 (U5). The cursor follows the open chat
- A chat that opens has the cursor in its box.

### R5 (U5). The message box
- Enter, ⇧Enter, ↑ as today; ⌘E, ⌘O, ⌘F; Esc cancels a reply or edit; PgUp, PgDn scroll; Tab leaves the box.

### R6 (U6, U14, U15, U18). A selected message
- ⌘↑ selects; letters act, as section 3; Enter edits one's own, replies to others' (D13).
- Decisions: D8, D9, D13.

### R7 (U8). The app
- ⌘N, ⌘P, ⌘, , zoom; calls: ⌘↵, ⌘⌫, Esc.

### R8 (U11, U18). Panels, menus, dialogs
- Each row shows its letter; the letter chooses it; ↑ ↓, Enter, Esc.
- In a field, letters type.
- Decisions: D8, D16.

### R9 (U10). The keyboard map
- Ctrl+M, Control+M on macOS; Esc closes it.
- Decisions: D10, D15.

### R10. One list
- ⌘ on macOS, Ctrl elsewhere; except ⌃Tab and the map's Control+M.
- Decisions: D3, D15.

### R11 (U12). The file
- As section 3.
- Decisions: D4, D12.

### R13 (U6). Message, chat or text
- As the table of section 3.
- Decisions: D9, D14.

### R14 (U16, U17, U18). Every step of the three workflows has keys
- Decision: D16.

## 6. System design

```mermaid
flowchart TD
  K["key press"] --> W["window: ⌘ keys of chats and the app, ⌃Tab, Ctrl+M"]
  W -- "not one of them" --> P{"a panel, menu or dialog open?"}
  P -- "yes" --> L["its letters, ↑ ↓, Enter, Esc"]
  P -- "no" --> S{"a message selected?"}
  S -- "yes" --> M["message letters"]
  S -- "no" --> B["message box"]
  F["keybindings.json and defaults"] --> W
```

## 7. Core types

```kotlin
sealed class KeySelection {
  object Typing : KeySelection()
  data class Messages(val itemIds: List<Long>, val link: Int?) : KeySelection()
}

enum class KeyContext { Global, MessageBox, Message, Panel }

data class KeyStroke(val key: Key, val ctrl: Boolean, val cmd: Boolean, val alt: Boolean, val shift: Boolean)

// a row of a panel, menu or dialog that a letter chooses
data class PanelKey(val letter: Char, val action: () -> Unit)

class KeyMap(val actions: Map<KeyContext, Map<KeyStroke, KeyAction>>, val problems: List<KeyFileProblem>)
```
