# Desktop keyboard control

Part 1 of the plan, for people.
- Decisions: [2-decisions.md](2-decisions.md)
- Open questions: [questions.md](questions.md)

Status: a proposal for the owner.
- Decided: D1 to D5, D7 to D26.
- Proposed under them: every key below that is not the owner's own; Q17 confirms them.
- Open: Q17.
- Every proposed key works in a mockup that counts each key's uses (D20): https://app.simplex.chat/artifacts/p/ep/desktop-keyboard-play
- ⌘ is Ctrl on Windows and Linux (D3); ⌥ is Alt; the map is Control+M on macOS (D15).

![The mockup: a group and a member's chat beside it](images/1-20-play.jpg)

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
| U16 | A casual user, a few chats | Reads new messages, replies, reacts, sends a file or an image, starts and finds a chat, answers a call; opens links; connects via a link, accepts requests and invitations, shares their address |
| U17 | A professional, many active chats | Triages unread first, jumps between chats and lists, forwards, copies, adds to lists, mutes, marks unread; searches in a chat and across chats; follows quotes; uses bots' commands |
| U18 | A moderator, many groups and channels | Handles reports and members' chats with admins beside the group, replies to members, deletes, blocks, changes roles, manages links and settings; mentions members; finds where they are mentioned |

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
| Save a file | ⌘↑ to it, S | received first when needed; the save dialog | right-click, Save ([ChatItemView.desktop.kt:34-35](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.desktop.kt#L34-L35)); click the file ([CIFileView.kt:79-133](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/CIFileView.kt#L79-L133)) |
| Play a voice message | ⌘↑ to it, P | plays; P again pauses | its play button ([CIVoiceView.kt:38](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/CIVoiceView.kt#L38)) |
| Start a chat | ⌘N; L, P, G or C | a one-time link to send; paste a link; a new group or channel | pencil button ([ChatListView.kt:614-617](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L614-L617)), [NewChatSheet.kt:189-204](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/NewChatSheet.kt#L189-L204) |
| Find a chat | ⌘K, type, ↑ ↓, Enter | the chat opens | the search field ([ChatListView.kt:846-872](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L846-L872)) |
| A call | ⌘↵ accept; ⌘⌫ reject; Esc ignore | the call starts in the browser, as today | its buttons ([IncomingCallAlertView.kt:66-68](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/call/IncomingCallAlertView.kt#L66-L68), [CallView.desktop.kt:169-184](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/views/call/CallView.desktop.kt#L169-L184)) |
| Call someone | ⌘I, C or V | audio or video call | info buttons ([ChatInfoView.kt:566-567](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatInfoView.kt#L566-L567)) |
| Profile, address, settings | ⌘P; ⌘, | the profile menu; Settings | avatar button ([ChatListView.kt:653-655](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L653-L655)), [UserPicker.kt:223-296](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/UserPicker.kt#L223-L296) |

Links and connecting:

| Step | Keys | What happens | Today |
|---|---|---|---|
| Open a link | ⌘↑ to its message, Tab, Enter | Tab moves through its quote, links and commands; Enter acts as a click: a web link after “Open web link?”, a SimpleX link in the connect dialog | click the link ([TextItemView.kt:512-545](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L512-L545)); the alert ([TextItemView.kt:711-755](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L711-L755)) |
| A link preview | as its link: Tab, Enter | the card itself does nothing, as today | the card is not clickable ([LinkPreviews.kt:203-229](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/LinkPreviews.kt#L203-L229)) |
| Connect via a link | ⌘K, ⌘V; Enter | who it is; Enter opens the new chat; Esc cancels | paste in the search ([ChatListView.kt:892-903](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L892-L903)); the alert ([ConnectPlan.kt:874-978](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/ConnectPlan.kt#L874-L978)) focuses its confirm button after 200 ms ([AlertManager.kt:397-409](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/AlertManager.kt#L397-L409)) |
| Or from New chat | ⌘N, P | the copied link connects, as today | [NewChatSheet.kt:192-196](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/NewChatSheet.kt#L192-L196), [NewChatView.kt:671-699](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/NewChatView.kt#L671-L699) |
| Profile, then connect | ⌘P; ↑ ↓, Enter; Enter | a profile or Incognito for this chat; connected or joined | “Your profile” above the box ([ComposeContextProfilePickerView.kt:224-302](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeContextProfilePickerView.kt#L224-L302)); Connect, Join ([ComposeView.kt:1600-1636](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeView.kt#L1600-L1636), [1812-1865](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeView.kt#L1812-L1865)) |
| An older full link | P or I; Esc | your profile or a new incognito one; cancelled | the dialog ([ConnectPlan.kt:622-678](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/ConnectPlan.kt#L622-L678)) |
| A contact request | ⌥↓ to it; A, I or R | accepted, accepted incognito, rejected | the dialog ([ChatListNavLinkView.kt:125-142](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.kt#L125-L142), [713-740](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.kt#L713-L740)); the bar in its chat ([ComposeContextContactRequestActionsView.kt:61-113](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeContextContactRequestActionsView.kt#L61-L113), [136-165](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeContextContactRequestActionsView.kt#L136-L165)) |
| A group invitation | ⌘↑ to it, Tab, Enter; in the list: ⌥↓ to it, Enter | joined | click the invitation ([CIGroupInvitationView.kt:90-93](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/CIGroupInvitationView.kt#L90-L93)); the group in the list ([ChatListNavLinkView.kt:196-198](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.kt#L196-L198), [917-933](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.kt#L917-L933)) |
| Your address | ⌘P, A; C or S | the link copied; the chats to send it to | [UserPicker.kt:223-237](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/UserPicker.kt#L223-L237), [UserAddressView.kt:351-365](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/usersettings/UserAddressView.kt#L351-L365); sharing copies on desktop ([Share.desktop.kt:24-27](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/Share.desktop.kt#L24-L27)) |
| A one-time link | ⌘N, L; C; P | the link copied; a profile or Incognito for it | [NewChatSheet.kt:186-191](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/NewChatSheet.kt#L186-L191), [NewChatView.kt:500-575](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/NewChatView.kt#L500-L575), copy ([751-756](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/newchat/NewChatView.kt#L751-L756)) |

#### Professional (U17)

| Step | Keys | What happens | Today |
|---|---|---|---|
| Unread only | ⌘⇧U | the list shows unread chats; again: all | filter button ([ChatListView.kt:776-790](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L776-L790)) |
| Through them | ⌥↓, ⌥↑ | the next, previous chat of the shown list opens | click each |
| A list | ⌘1 to ⌘9; ⌘K, its name, Enter (D26) | your lists 1 to 9, at fixed keys (D17); any list by its name, Reports and Favorites too; again: all | the tags row ([ChatListView.kt:1330-1380](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1330-L1380), kinds at [63-69](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L63-L69)) |
| The previous, next list | ⌘⇧← ⌘⇧→ (D25) | the list before, after it in the row; in an empty box or on a selected message | click it in the row |
| The previous, next profile | ⌘⇧↑ ⌘⇧↓ (D25) | the profile before, after it, as in the profile menu | click it in the profile menu ([UserPicker.kt:163-177](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/UserPicker.kt#L163-L177)) |
| Forward | ⌘↑, F; type the chat, Enter | sent | right-click, Forward ([ChatItemView.kt:481-484](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L481-L484)), [ShareListView.kt:25](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ShareListView.kt#L25) |
| Several messages | ⌘↑, X, ⇧↑ ⇧↑; F or D | selected; forwarded or deleted | right-click, Select ([ChatItemView.kt:504-507](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L504-L507)) |
| Copy | ⌘↑, C | the text is copied | right-click, Copy ([ChatItemView.kt:452-455](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L452-L455)) |
| Lists, Favorites | ⌘T; ↑ ↓, Enter | the chat is added or removed | chat menu, lists ([ChatListNavLinkView.kt:397-412](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.kt#L397-L412), [TagListView.kt:104](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/TagListView.kt#L104)) |
| Mark unread | ⌘U | the open chat is unread; again: read | chat menu ([ChatListNavLinkView.kt:372-395](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListNavLinkView.kt#L372-L395)) |
| Mute | ⌘I, N | muted; N again: on | menu ([ChatView.kt:1375-1392](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1375-L1392)) |
| Another profile | ⌘P; ↑ ↓, Enter | switched | avatar button, as above |

Search:

| Step | Keys | What happens | Today |
|---|---|---|---|
| Search in the chat | ⌘F, type | the chat shows the found messages, as today | menu, Search ([ChatView.kt:1315-1320](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1315-L1320), [1345-1350](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1345-L1350)); [ChatView.kt:283-294](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L283-L294) |
| Through the results | ↑ ↓; Enter; or ⌘↑, then G or Q (D23) | the next found message; Enter or G shows it in the chat, selected; Q shows the message it quotes; Esc goes back to the search, its text kept (Q17) | the button beside a found message ([ChatItemView.kt:290-298](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L290-L298)) closes the search ([ChatView.kt:1852-1857](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1852-L1857)); the field has no keys ([SearchTextField.kt:87-144](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/SearchTextField.kt#L87-L144)) |
| One kind only | Tab to the media button, Enter; I, V, A, F or L | images, videos, voice messages, files or links | the media button ([ChatView.kt:1358-1373](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1358-L1373)), its kinds ([ChatView.kt:4246-4264](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L4246-L4264)) |
| Close | Esc | the search closes | the back arrow ([ChatView.kt:1234-1242](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1234-L1242)); Esc closes it only on Android ([ChatView.kt:1243-1245](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1243-L1245)) |
| Find a chat or a list | ⌘K, type; ↑ ↓, Enter; Esc | chats by name, then lists (D26); Enter opens the chat or shows the list | the list's search ([ChatListView.kt:846-872](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L846-L872)) matches names only ([1603-1631](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1603-L1631)); Esc clears it ([870-872](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L870-L872)) |
| Connect by a name | ⌘K, @name; ↓, Enter | “Connect to @name”, then as a link | its row ([ChatListView.kt:1254-1283](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L1254-L1283)) |

- Messages in all chats are outside this plan (D19).
- The core finds them already: with `/_get items <pagination> search=<text>` ([Commands.hs:6950](../../src/Simplex/Chat/Library/Commands.hs#L6950), [753-755](../../src/Simplex/Chat/Library/Commands.hs#L753-L755)), it matches the text of every chat of the active profile ([Store/Messages.hs:2472-2502](../../src/Simplex/Chat/Store/Messages.hs#L2472-L2502)).
- The apps do not send it; it is among the undocumented commands of the bots' API ([API/Docs/Commands.hs:400](../../bots/src/API/Docs/Commands.hs#L400)).

In messages:

| Step | Keys | What happens | Today |
|---|---|---|---|
| The quoted message | ⌘↑ to the reply, Q (D23); or Tab, Enter | the quoted message, selected; Esc back | click the quote ([FramedItemView.kt:342-358](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/FramedItemView.kt#L342-L358)) |
| The original of a forwarded message | ⌘↑ to it, G (D23); or Tab, Enter | the original, in its chat; Esc back | click “Forwarded from” ([FramedItemView.kt:379-394](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/FramedItemView.kt#L379-L394)) or its arrow ([ChatItemView.kt:299-306](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L299-L306)) |
| A bot's command | /; ↑ ↓; Enter or Tab | sent; or put in the box with its parameters | the commands list ([CommandsMenuView.kt:77-87](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/CommandsMenuView.kt#L77-L87), [145-213](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/CommandsMenuView.kt#L145-L213)) |
| A command in a message | ⌘↑ to it, Tab, Enter | sent | click it ([TextItemView.kt:538-540](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L538-L540)) |
| Remove the link preview | Esc | the preview goes; the link stays | ✕ on the preview ([LinkPreviews.kt:187-196](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/LinkPreviews.kt#L187-L196)) |

#### Moderator (U18)

| Step | Keys | What happens | Today |
|---|---|---|---|
| Groups with reports | ⌘K, “rep”, Enter (D26) | the list of groups with reports | the tags row, Reports ([ChatListView.kt:63](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatListView.kt#L63)) |
| Reports | ⌘I, R | the reports open beside the group | the reports bar ([ChatView.kt:1696-1723](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L1696-L1723)), info ([GroupChatInfoView.kt:793-800](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupChatInfoView.kt#L793-L800)), [GroupReportsView.kt:82](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupReportsView.kt#L82) |
| Act on a report | ⌘↑; Q, D, A or B | the reported message, selected in the group beside (D23); deleted for all; the report archived; the author blocked | report menu ([ChatItemView.kt:399-407](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/ChatItemView.kt#L399-L407)); a click on its quote scrolls the group beside ([FramedItemView.kt:349-350](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/FramedItemView.kt#L349-L350)) |
| The same in a member's chat | ⌘↑ to the report; Q, D, A or B | as in Reports: the core sends a report in the reporter's chat with admins | [Commands.hs:814-819](../../src/Simplex/Chat/Library/Commands.hs#L814-L819) |
| Back to the group | ⌘← (D21) | the cursor in the group's box | click the group |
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

Mentions:

| Step | Keys | What happens | Today |
|---|---|---|---|
| Mention a member | @, letters; ↑ ↓; Enter or Tab | the member is mentioned and notified | the members list over the box ([GroupMentions.kt:124-136](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMentions.kt#L124-L136)), by role ([78](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMentions.kt#L78)), by the letters ([80-84](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMentions.kt#L80-L84)); a click chooses ([232-249](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMentions.kt#L232-L249)); Enter sends “@al” as text, not a mention ([PlatformTextField.desktop.kt:154-165](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L154-L165), [ComposeView.kt:138-144](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeView.kt#L138-L144)) |
| Close the list | Esc | the typed text stays | a click outside the list ([GroupMentions.kt:204-210](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/GroupMentions.kt#L204-L210)) |
| The next mention of you | ⌘↑, @ (D18) | the next message that mentions you or replies to one of yours, selected | nothing jumps to it; the chat's buttons go to unread and to the end ([ChatView.kt:2645-2793](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt#L2645-L2793)); the mention of you is in the accent colour ([TextItemView.kt:373](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L373)) |
| Chats that mention you | ⌥⇧↓ | the next unread chat; @ marks those that mention you or reply to you | the @ mark ([ChatPreviewView.kt:470-499](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatPreviewView.kt#L470-L499)) |
| Find @name in search | outside this plan, a separate request | – | the core matches the search against the text as written ([Store/Messages.hs:1630](../../src/Simplex/Chat/Store/Messages.hs#L1630)); the app shows a mention with the member's current name or alias ([TextItemView.kt:362-375](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L362-L375)) |

- A reply to your message counts as a mention of you today: the core marks both ([Internal.hs:3140-3149](../../src/Simplex/Chat/Library/Internal.hs#L3140-L3149), [Messages.hs:294-296](../../src/Simplex/Chat/Messages.hs#L294-L296)), and the app counts both in the @ mark ([Store/Messages.hs:1765-1769](../../src/Simplex/Chat/Store/Messages.hs#L1765-L1769), [ChatPreviewView.kt:470-499](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chatlist/ChatPreviewView.kt#L470-L499)).

### In messages, search, connecting

![In messages](images/1-15-in-messages.svg)

![Search](images/1-16-search.svg)

![Connecting](images/1-17-connect.svg)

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
| Your address (⌘P, A) | C copy, S share in a chat, B business address, A address settings, N SimpleX name, L one-time link, ? learn more, D delete; with no address, Enter creates it |
| One-time link (⌘N, L) | C copy, P profile or Incognito |
| “Open new chat” | Enter open, Esc cancel |
| An older link's dialog | P your profile, I incognito, Esc cancel |
| Contact request | A accept, I accept incognito, R reject |
| “Join group?” | J join, D delete |
| “Open web link?” | F full link, C clean link, Esc cancel |
| Kinds (⌘F, Tab) | I images, V videos, A voice messages, F files, L links |
| The @ and / lists | ↑ ↓, Enter or Tab chooses, Esc closes; letters type in the box |

- Today two-button alerts and “Open new chat” focus their confirm button after 200 ms, so Enter confirms there ([AlertManager.kt:151-164](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/AlertManager.kt#L151-L164), [397-409](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/AlertManager.kt#L397-L409)).
- Dialogs with a column of choices focus nothing today ([AlertManager.kt:75-126](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/AlertManager.kt#L75-L126)); their letters are new.

### The keyboard map

![Keyboard map](images/1-11-keyboard-map.svg)

### The keys

| Where | Keys |
|---|---|
| Chats | ⌥↓ ⌥↑ next, previous · ⌥⇧↓ ⌥⇧↑ unread · ⌘K find chats, then lists · ⌘K, ⌘V a link: connect · ⌘1 to ⌘9 your lists, the others with ⌘K (D26) · ⌘⇧U unread only · ⌘← ⌘→ open chats (D21) · ⌘⇧← ⌘⇧→ lists, ⌘⇧↑ ⌘⇧↓ profiles (D25) |
| The open chat | ⌘I info · ⌘L link · ⌘T lists · ⌘U unread · ⌘F search: ↑ ↓, Enter, Esc · ⌘O attach · ⌘E emoji · ⌘P its profile, before connecting |
| The message box | @ members, / commands: ↑ ↓, Enter or Tab |
| Messages | ⌘↑ ⌘↓ select · then G to the message: a found message's place, a forward's source; Q to the quoted message, a report's message (D23); R reply, E react, C copy, V view, F forward, D delete, I info, S save, P play, X select, Space menu, Tab its quote, links, commands, @ next mention of you or reply to you (D18); B block, M member (moderators) |
| Enter | send; on a selected message: edit one's own, reply to others' (D13); on a part reached with Tab: as a click; in a list: open, choose |
| Esc | the @ or / list; a reply or edit; the link preview; the search; back to typing; close what is open |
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
| @ | the next mention of you or reply to you (D18) | types @; in a group, the members list |
| ⌘← ⌘→ | the other open chat (D21) | in an empty box: the other open chat; with text: the start, end of the line on macOS, a word elsewhere, as today |
| ⌘⇧ arrows | the previous, next list or profile (D25) | in an empty box: the same; with text: select text, as today |
| ⌘G | to the message (D23) | nothing |
| ⌘Q | to the quoted message (D24) | quit on macOS, as today; nothing elsewhere |

- ⌘ with other letters (K, L, T, U, P, N, 1 to 9) always acts on the chat.
- ⌘P in a chat not yet connected opens its “Your profile” list; that list also switches the app's profile today ([ComposeContextProfilePickerView.kt:99-104](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ComposeContextProfilePickerView.kt#L99-L104)). Elsewhere ⌘P opens the profiles.
- With the @ or / list open, ↑ ↓ move in it; ↑ edits the last message only in an empty box, as today ([PlatformTextField.desktop.kt:166-168](../../apps/multiplatform/common/src/desktopMain/kotlin/chat/simplex/common/platform/PlatformTextField.desktop.kt#L166-L168)).
- Enter in the search field shows the found message; ⌘↑ selects it for the letters, and Enter on it is then D13's.
- ⌘↑ in a box with text selects; it no longer moves the cursor to the start (macOS) or a paragraph up ([KeyMapping.skikoMain.kt:85](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L85), [KeyMapping.kt:141](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/commonMain/kotlin/androidx/compose/foundation/text/KeyMapping.kt#L141)).
- ⌥↑ ⌥↓ switch chats; on macOS they no longer move by paragraph ([KeyMapping.skikoMain.kt:144-149](https://github.com/JetBrains/compose-multiplatform-core/blob/v1.8.2/compose/foundation/foundation/src/skikoMain/kotlin/androidx/compose/foundation/text/KeyMapping.skikoMain.kt#L144-L149)).
- Open chats are on ⌘← ⌘→, as ⌃← ⌃→ switch Spaces on macOS ([Apple](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac)) (D21).
- In a field, Enter takes the ringed row: ⌘K opens the chat, ⌘F shows the found message in its place; on a selected message, G goes to the message, Q to the quoted message, and Enter edits or replies (D13, D23).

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
- Contexts: `Global`, `MessageBox`, `Message`, `Panel` (info, members, menus, dialogs, the @ and / lists, search results).
- "Edit in file" on the map creates and opens it; a line not used shows in red on the map.

![File problems](images/1-09-file-problems.svg)

### Conventions

| Action | Proposed | Telegram | Signal | Superhuman |
|---|---|---|---|---|
| Next, previous chat | ⌥↓ ⌥↑ | Alt+↓ ↑ | ⌥↓ ⌥↑ | J, K |
| Unread chat | ⌥⇧↓ ⌥⇧↑ | – | ⌥⇧↓ ⌥⇧↑ | – |
| Find chats | ⌘K | Ctrl+F | ⌘F, messages too | / |
| Search in the chat | ⌘F | Ctrl+F | ⌘⇧F | – |
| Mention a member | @; ↑ ↓; Enter or Tab | ↑ ↓; Enter or Tab | ↑ ↓; Enter or Tab; Esc | – |
| Remove the link preview | Esc | – | ⌘P | – |
| Lists | ⌘1 to ⌘9 your lists; ⌘K and the name the others (D26) | Ctrl+1 to 8, folders or pinned chats; Ctrl+Shift+↓ ↑ the next, previous folder | ⌘1 to ⌘9, chats | ⌘1 to ⌘9, tabs |
| Unread only | ⌘⇧U | – | – | Shift+U |
| Open chats | ⌘← ⌘→ (D21) | Ctrl+Tab, switcher | Ctrl+Tab, next chat | – |
| Select a message | ⌘↑ | Ctrl+↑, reply to it | ⌘J | X |
| Reply, forward | R, F | – | ⌘⇧R, ⌘⇧S | R, F |
| Links, commands, quote in a message | Tab, Enter | – | – | Tab |
| Its menu | Space | Ctrl+Space | ⇧F10 | ⌘K |
| Mark unread | ⌘U | – | – | U |
| All keys | Ctrl+M | a list in the app | ⌘/ | ?, ⌘K |
| Answer a call | ⌘↵ | – | ⌃⇧V, ⌃⇧A on macOS; Alt elsewhere | – |

Sources:
- Telegram Desktop: [shortcuts.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.cpp), [history_widget.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/history/history_widget.cpp), [keys_legend.cpp](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/boxes/keys_legend.cpp).
  - Ctrl+F in an open chat searches in it: [history_widget.cpp:2859-2860](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/history/history_widget.cpp#L2859-L2860).
  - Folders: [shortcuts.cpp:604-613](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.cpp#L604-L613), [shortcuts.h:101-110](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.h#L101-L110); on macOS with Control ([shortcuts.cpp:560](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/shortcuts.cpp#L560)).
  - Mentions and commands: ↑ ↓ and Enter at [field_autocomplete.cpp:1070-1076](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/chat_helpers/field_autocomplete.cpp#L1070-L1076), Tab at [2101-2104](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/chat_helpers/field_autocomplete.cpp#L2101-L2104).
- Signal Desktop: [ShortcutGuide.dom.tsx](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/ShortcutGuide.dom.tsx), [menu.std.ts](https://github.com/signalapp/Signal-Desktop/blob/main/app/menu.std.ts).
  - Search and search in the chat: [ShortcutGuide.dom.tsx:134-141](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/ShortcutGuide.dom.tsx#L134-L141); messages among the results: [LeftPaneSearchHelper.dom.tsx:35-37](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/leftPane/LeftPaneSearchHelper.dom.tsx#L35-L37).
  - Removing the link preview: [ShortcutGuide.dom.tsx:272-274](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/ShortcutGuide.dom.tsx#L272-L274).
  - Mentions: ↑ ↓ at [completion.dom.tsx:114-116](https://github.com/signalapp/Signal-Desktop/blob/main/ts/quill/mentions/completion.dom.tsx#L114-L116); Enter, Tab, Esc at [CompositionInput.dom.tsx:503-580](https://github.com/signalapp/Signal-Desktop/blob/main/ts/components/CompositionInput.dom.tsx#L503-L580).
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
  M->>A: ⌘←: back to the group
  M->>A: ⌘↑ ⌘↑, B: alice's spam message, its author blocked
```

A casual user connects via a link incognito:

```mermaid
sequenceDiagram
  participant U as Casual user
  participant A as App
  U->>A: ⌘K, ⌘V: a SimpleX link
  A->>U: who it is; “Open new chat” focused, as today
  U->>A: Enter: the new chat opens
  U->>A: ⌘P, ↓, Enter: Incognito
  U->>A: Enter: Connect
```

A professional finds a message and forwards it:

```mermaid
sequenceDiagram
  participant P as Professional
  participant A as App
  P->>A: ⌘F, “invoice”
  A->>P: the found messages, the newest marked
  P->>A: ↑: an older one
  P->>A: Enter: the chat around it, the message selected; the search closes
  P->>A: F, “alice”, Enter: forwarded
```

## 5. Principles and rules

### R1 (U9). The ring
- What the keys act on has the ring after a key press, as option A of [1-03-focus-mark.svg](images/1-03-focus-mark.svg).
- Decision: D5.

### R3 (U2, U3, U13, U17). Chats
- ⌥↓ ⌥↑ open the next, previous chat of the shown list; with ⇧: unread.
- ⌘K finds chats, then lists; ⌘1 to ⌘9 your lists at fixed keys (D17); ⌘⇧U unread only.
- The other lists: ⌘K and the name (D26).
- ⌘← ⌘→: the other open chat: the group, its chat with admins or a member's chat, its reports; in an empty box or on a selected message (D21).
- ⌘⇧← ⌘⇧→ the previous, next list; ⌘⇧↑ ⌘⇧↓ the previous, next profile.
- They act in an empty box or on a selected message (D25).
- Decisions: D8, D11, D16, D17, D21, D25, D26.

### R4 (U5). The cursor follows the open chat
- A chat that opens has the cursor in its box.

### R5 (U5). The message box
- Enter, ⇧Enter, ↑ as today; ⌘E, ⌘O, ⌘F; PgUp, PgDn scroll; Tab leaves the box.
- Esc closes the @ or / list; else cancels a reply or edit; else removes the link preview.

### R6 (U6, U14, U15, U18). A selected message
- ⌘↑ selects; letters act, as section 3; Enter edits one's own, replies to others' (D13).
- Tab moves through its parts: the quote or “Forwarded from”, then each link, command, name, secret or invitation; Enter acts as a click.
- @ selects the next message that mentions you or replies to one of yours (D18).
- G goes to the message: a found message's place, a forward's source (D23).
- Q goes to the quoted message, a report's message in the group beside (D23); ⌘Q acts as Q (D24).
- Esc goes back.
- Decisions: D8, D9, D13, D18, D22, D23, D24.

![G and Q on a found reply](images/1-22-go-to.jpg)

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
- ⌘ on macOS, Ctrl elsewhere; except the map's Control+M.
- Decisions: D3, D15.

### R11 (U12). The file
- As section 3.
- Decisions: D4, D12.

### R13 (U6). Message, chat or text
- As the table of section 3.
- Decisions: D9, D14.

### R14 (U16, U17, U18). Every step of the three workflows has keys
- Decision: D16.

### R15 (U17, U18). The @ and / lists
- ↑ ↓ move; Enter or Tab chooses; Esc closes; letters type in the box.
- Decisions: D8, D16.

### R16 (U17). Search
- ⌘F in a chat: type; ↑ ↓ the found messages; Enter shows one in the chat, selected; Esc closes.
- ⌘↑ in the field selects the found messages; G shows one in its place, Q the message it quotes (D23); Esc after either goes back to the search (Q17).
- Tab, Enter on the media button; a letter: one kind.
- ⌘K: chats by name, then lists; ↑ ↓, Enter; Esc clears.
- Messages in all chats: outside this plan (D19).
- Decisions: D8, D16, D19.

### R17 (U16). Connecting
- ⌘K, ⌘V, or ⌘N, P: the link's dialog, as today; Enter opens; letters on its rows.
- ⌘P in a chat not yet connected: its profile; Enter: Connect or Join.
- Requests, invitations, your address, one-time links: their letters, as section 3.
- Decisions: D8, D16.

## 6. System design

```mermaid
flowchart TD
  K["key press"] --> W["window: ⌘ keys of chats and the app, Ctrl+M"]
  W -- "not one of them" --> P{"a panel, menu or dialog open?"}
  P -- "yes" --> L["its letters, ↑ ↓, Enter, Esc"]
  P -- "no" --> Q{"the @ or / list, or a search field?"}
  Q -- "yes" --> R["↑ ↓ move, Enter chooses, Esc closes; letters type"]
  Q -- "no" --> S{"a message selected?"}
  S -- "yes" --> M["message letters; Tab its parts"]
  S -- "no" --> B["message box"]
  F["keybindings.json and defaults"] --> W
```

## 7. Core types

```kotlin
sealed class KeySelection {
  object Typing : KeySelection()
  data class Messages(val itemIds: List<Long>, val part: Int?) : KeySelection()
}

enum class KeyContext { Global, MessageBox, Message, Panel }

data class KeyStroke(val key: Key, val ctrl: Boolean, val cmd: Boolean, val alt: Boolean, val shift: Boolean)

// a row of a panel, menu or dialog that a letter chooses
data class PanelKey(val letter: Char, val action: () -> Unit)

class KeyMap(val actions: Map<KeyContext, Map<KeyStroke, KeyAction>>, val problems: List<KeyFileProblem>)
```
