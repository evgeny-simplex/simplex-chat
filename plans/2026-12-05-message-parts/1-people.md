# Long messages

Part 1 of the plan, for people. Decisions: [2-decisions.md](2-decisions.md). Specification: [3-spec.md](3-spec.md). Open questions: [questions.md](questions.md).

Long messages and Read more are one feature (D36). This plan includes the plan of Read more, `plans/2026-12-07-read-more/` on the branch `ep/read-more`: its stories U1 to U6 are U12 and U14 to U18 here, its principles P1 and P2 are P7 and P8, its rules R1 to R6 are R15 and R24 to R28, and its mockups 1-01 and 1-03 to 1-07 are 1-14 to 1-19. Part 2 maps its decisions.

Paths: core `src/Simplex/Chat/`, Kotlin `apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/`, iOS `apps/ios/`, plugin `packages/simplex-chat-mcp/src/`. Lines are of master 8bfa78ff9, merged into this branch.

## 1. Problem

The apps do not support long messages, so a long text is sent as a file instead (D10). The owner meets this whenever a failure leaves a long log for Claude: the message is refused as too large, so the log is saved to a file, and the file is attached and sent.

A chat message is limited to 15,602 bytes of encoded JSON, about 15 KB of text (`Protocol.hs:999-1000`), and the core refuses a longer text (`Store/Messages.hs:248-249`): Android and desktop show "Message is too large!" (`model/SimpleXAPI.kt:1284-1294`), iOS shows "Error sending message" with an internal error name (`Shared/Model/SimpleXAPI.swift:587-601, 648-654`). A reply contains the whole quoted text, so a reply to a message near the limit is refused as well (`Library/Internal.hs:374-400`). Claude's long answers are posted as several messages (`hub.ts:1189, 1898-1915`).

The apps draw every message whole. On a phone, a message of 15,000 characters is about 470 lines, 15 screens to scroll past; texts of up to 120 KB could be used to flood a chat (D15). An app that loads long messages whole would load up to 120 KB for each of them on the screen (D37).

## 2. User stories

| | Who, when | Outcome |
|---|---|---|
| U1 | The owner, when a failure leaves a long log | Pastes it into the session chat and sends it; Claude gets the whole text as one prompt, once all its parts are received |
| U2 | Anyone sending a text of up to about 120 KB to a contact or a group, while sending in parts is on | Recipients see one message, folded with "Read more", and get one notification |
| U4 | The author of a long message | Edits it; only the changes are sent; recipients see the new text |
| U5 | Anyone replying to or forwarding a long message | The reply or the forward is sent |
| U6 | A channel owner with a long post, signed or not | Subscribers see one post, verified when it is signed |
| U7 | A recipient whose app is older | In a group or a channel, sees part 1, about 15 KB, and "... (long message, upgrade the app)" in small font; as a contact, gets the text as several ordinary messages (D48) |
| U8 | The owner, reading Claude's long answer | Sees several messages, as now; one message in a later plugin release |
| U9 | A tester, in the release before sending in parts is on for everyone | Turns it on with developer tools and a further toggle in the apps, or with a command in the terminal app |
| U10 | A recipient of a long message that is not complete yet | Sees the received text, dots while parts are on their way, and a warning icon beside the time when a part was lost (D29, D39, D52) |
| U11 | A bot author | Gets a long message once none of its parts is on its way |
| U12 | Anyone in a chat with long messages, such as logs or answers | Skims them: at most about one screen of each is shown |
| U13 | A recipient who missed an edit of a long message | Sees the last text received, marked as out of date, until an edit with the whole text is received (D31) |
| U14 | Anyone who wants all of a folded message | Taps "Read more" and reads it whole in the chat; copies it with Copy in the message menu |
| U15 | The owner, in a Claude Code session, shown in the terminal layout | Sees a long answer folded as in the classic layout, and reads it whole with "Read more" or full screen |
| U16 | Anyone in a chat with a live message | The message is folded while it is updated |
| U17 | Anyone who meets a long message in the chat list, a reply, the compose box or a notification | Sees its beginning, as now |
| U18 | Anyone with a large message, or one in Markdown | Taps the expand icon in the message's top right corner and reads it on a screen of its own; copies it with Copy there |
| U19 | Anyone sending a long text to a contact whose app is older | Is asked "Send as 3 messages?", with the contact named; Send sends the text as several ordinary messages, Cancel keeps it (D48, D50) |
| U20 | Anyone who opens the info of an edited long message | Sees each version folded, with "Read more" (D37) |
| U21 | The owner, in a Claude Code session with agents | Sees each agent's message folded to a few lines, and reads it whole with "Read more" or full screen (D51) |

U3, a text sent as a file with one tap, is not built (D7, D17).

## 3. Product surface

| Where | Today | After |
|---|---|---|
| Developer tools | — | A further toggle, "Send long messages in parts" (D5, D19, D38) |
| Terminal app | — | A command that turns on sending in parts (D19) |
| Compose, sending in parts on | A text over about 15 KB is refused | Up to about 120 KB is sent as one message; a longer text is refused as today (D7). A long text in a channel with an older relay is refused with an alert that names the relay (D9, D38); to a contact whose app is older, it is sent as several ordinary messages after the alert "Send as 3 messages?" (D48, D50) |
| Compose, sending in parts off | As above | As today (D5) |
| Chat, classic layout | Every message drawn whole (Kotlin `views/chat/item/FramedItemView.kt:488-532`, iOS `Shared/Views/Chat/ChatItem/FramedItemView.swift:422-458`) | Over 24 lines: the first 16 lines, "…" when the cut falls inside a line, "Read more" on a line of its own with the time, and the expand icon in the top right corner; the app gets only this part from the core (D15, D21, D37, D40, D42, D44, D52) |
| Chat, terminal layout | As above; Claude Code session groups are created with this layout (`hub.ts:1778`) | As in the classic layout (D46) |
| Live message | Drawn whole while it is updated | Folded while it is updated (D21) |
| Silent message, such as an agent's message in a Claude Code session | Drawn whole | Over 8 lines: the first 4, with "Read more" and the expand icon (D51) |
| "Read more" | Messages are never folded. "Read more" is drawn only after a profile description; a tap on it shows the whole description on a screen of its own, without Copy (Kotlin `views/chat/ChatInfoView.kt:780-815`, `views/chat/item/TextItemView.kt:75-96`; iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:428-482, 513-549`) | The whole message in place in the chat, with the expand icon in the top right corner, until the chat is opened again (D41, D44, D52) |
| The expand icon | None. A Markdown file is shown on a screen of its own, with a copy button in its bar; on desktop over the chat (Kotlin `views/chat/item/MarkdownFileView.kt:85-111, 163-194`; iOS `Shared/Views/Chat/ChatItem/MarkdownFileView.swift:199-249`) | In the message's top right corner, on a line of its own; it opens the whole message on a screen of its own, with Copy; on desktop over the chat (D43, D44, D45, D52) |
| Message menu | Copy, Share, Edit and Forward are applied to the whole message (Kotlin `views/chat/item/ChatItemView.kt:432-484`; iOS `Shared/Views/Chat/ChatView.swift:2666-2678`) | As today; the app gets the whole text from the core for Copy, Share and Edit (D37) |
| Chat list, quotes, compose context, notifications | The whole text, drawn in 1 to 3 lines; a notification contains the whole text (Kotlin `views/chatlist/ChatPreviewView.kt:280-308`, `views/chat/item/FramedItemView.kt:68-113`, `views/chat/ContextItemView.kt:58-73`, `platform/NtfManager.kt:134-155`; iOS `Shared/Views/ChatList/ChatPreviewView.swift:205-225, 305-321`, `Shared/Views/Chat/ChatItem/FramedItemView.swift:359-384`, `Shared/Views/Chat/ComposeMessage/ContextItemView.swift:67-77`, `SimpleXChat/Notifications.swift:200-223`) | The beginning, drawn in the same lines: in quotes and notifications at most 1,000 characters, in the chat list and the compose context the message as the chat has it, folded (D21, D37) |
| Item info | Every version whole, with Copy and Share in its menu (Kotlin `views/chat/ChatItemInfoView.kt:79-128`, iOS `Shared/Views/Chat/ChatItemInfoView.swift:277-306`) | Each version folded as in the chat, with "Read more"; Copy and Share get the whole version (D37) |
| A long message being received | — | Dots after the received text while parts are on their way; in a folded message, after "Read more" (D20, D29, D33) |
| A lost part | — | A warning icon beside the time; a tap on the icon shows the alert "Message part lost" (D24, D39, D47, D52) |
| A lost edit | — | A red pencil in the time line; a tap on the message shows the alert "Edit skipped" (D28, D31) |
| Forward | Messages with files not yet received: an alert to forward them without files | A message whose parts are on their way: an alert to wait or to forward the received text now (D23); a message with a lost part: an alert to forward the received text (D30) |
| Copy of a message with a lost part | — | The received text; Claude gets it with "(a part of this message was lost)" after it (D47) |
| Older apps | — | In groups and channels, part 1 and "... (long message, upgrade the app)" in small font, after a line that closes a code block left open by part 1; edits sent as splices are not shown (D6, D18, D32, D34, D35). A contact gets several ordinary messages (D48) |
| Notification | One per message | One per long message, for its first part, with the beginning of the text (D11) |
| Claude Code sessions | Prompts of up to 15 KB; long answers in several messages | Prompts of up to 120 KB, passed once complete (D11); long answers still in several messages, until a later plugin release (D19) |
| Bots, the terminal app and the API | — | A long message is created from its first part and updated as its parts are received; the item includes the number of parts, the parts lost and a lost edit (D11, D12, D24, D28). The core folds long messages only for an app that tells it the numbers of the fold, so bots, the plugin and the terminal app get whole texts (D37) |

A received message of a CI log, folded, at the real size of a phone:

![The fold in both apps](images/1-14-fold.svg)

A cut inside a long line:

![The mark of the cut](images/1-18-cut-mark.svg)

The fold in the terminal layout, in a Claude Code session:

![The fold in the terminal layout](images/1-15-fold-terminal.svg)

After a tap on "Read more", at full size:

![The whole message in place](images/1-19-in-place.svg)

The full-screen view after a tap on the expand icon, on phones and on desktop:

![The full-screen view on phones](images/1-16-full-screen.svg)

![The full-screen view on desktop](images/1-17-full-screen-desktop.svg)

On desktop, a drag selection copies a folded message as it is shown, up to "…" (Kotlin `views/chat/TextSelection.kt:215-258`). Search results are folded as other messages, so a match below the fold is shown after "Read more". The full-screen view of an image, video, file or link preview shows only its caption's text, not the image or video. On iOS, a tap on "Read more" in a message that failed to send also shows its status alert, as a tap on a link in it does now.

Parts on their way:

![Parts on their way](images/1-05-parts-arriving.svg)

A lost part, with its alert (D47); the warning beside the time, the expand icon at the top right (D52):

![A lost part](images/1-20-part-lost.svg)

A lost edit:

![A lost edit](images/1-07-edit-skipped.svg)

What older apps show:

![What older apps show](images/1-04-older-app.svg)

A long text to a contact whose app is older: the alert before sending, option A of Q33 (D50):

![The alert for a contact whose app is older](images/1-21-older-contact.svg)

## 4. Flows

### 4.1. A long text (U1, U2, U6)

The head is the message with part 1, the number of parts and the version of the text. In a signed message, the head and each part are signed on their own (D49).

```mermaid
sequenceDiagram
  participant A as Sender's app
  participant SC as Sender's core
  participant N as SMP servers, relays in channels
  participant RC as Recipient's core
  participant B as Recipient's app, Claude or a bot
  A->>SC: send a text of up to 8 parts
  SC->>N: the head: part 1, the text for older apps, the number of parts, with notification
  SC->>N: parts 2 to n in order, each with its number, without notification
  N->>RC: the head
  RC->>B: new item with part 1, incomplete
  Note over B: the app shows that parts are on their way; Claude and bots wait
  N->>RC: parts 2 to n, in order
  RC->>B: the item updated with each part, without notification
  Note over B: complete: the sign is removed; Claude gets one prompt
```

### 4.2. An older app (U7)

```mermaid
sequenceDiagram
  participant N as SMP servers, relays in channels
  participant OC as Older core
  participant OA as Older app
  N->>OC: the head
  OC->>OA: part 1 and the text for older apps
  N->>OC: parts 2 to n
  Note over OC: events of an unknown type: not shown in the mobile and desktop apps; the terminal app prints an error line for each
```

### 4.3. A refused text, and a contact whose app is older (U19)

```mermaid
flowchart LR
  T["Text in compose"] --> C{"Core"}
  C -->|"one part, or up to 8 parts with sending in parts on"| M["One message"]
  C -->|"more than 8 parts, or more than one part with sending in parts off"| AL["Today's alert"]
  C -->|"up to 8 parts with sending in parts on, not live, to a contact whose app is older"| S["'Send as 3 messages?'; Send: several ordinary messages (D48, D50)"]
  C -->|"an edit or a live message of more than one part, to a contact whose app is older"| AL
```

### 4.4. An edit (U4, U13)

```mermaid
sequenceDiagram
  participant SC as Sender's core
  participant RA as Recipient A's core
  participant RB as Recipient B's core, which missed version 2
  SC->>RA: version 3: the splices from version 2
  SC->>RB: version 3: the splices from version 2
  Note over RA: has version 2: applies the splices
  Note over RB: has version 1: keeps it, marks the edit as skipped
  SC->>RA: version 4: the whole text, as a head and parts
  SC->>RB: version 4: the whole text, as a head and parts
  Note over RA,RB: the text is replaced; the mark is removed
```

### 4.5. Read more (U12, U14 to U18)

```mermaid
flowchart LR
  M["A message in the chat, in any layout"] --> L{"Over 24 lines; a silent one over 8"}
  L -->|"no"| W["Drawn whole"]
  L -->|"yes"| F["The first 16 lines, of a silent one 4; '…' when the cut falls inside a line; Read more; the expand icon at the top right"]
  F -->|"Read more"| E["The whole message in place; the expand icon at the top right"]
  E -->|"the chat is opened again"| F
  F -->|"expand icon"| V["Full-screen view: the whole message, Copy"]
  E -->|"expand icon"| V
  V -->|"back"| M
```

The app gets from the core only the part of a long message that it shows; "Read more" and the expand icon get the whole text from the core (D37).

### 4.6. Order of work

```mermaid
flowchart LR
  S1["One pull request: the core with the fold, both apps with Read more, the receiving of the plugin and the bot libraries; parts always received; sent with developer tools and a toggle, or a command in the terminal app"] -.-> S2["One version later, a second pull request: sending in parts on for everyone (D34)"]
  S2 -.-> S3["Plugin release: Claude's long answers as one message"]
```

## 5. Principles and rules

| | Principle | Source |
|---|---|---|
| P1 | A long text is one message, sent as text: one bubble, one notification, one item for Claude and bots. | D1, D10, D17 |
| P2 | The protocol and the core contain the change, and the core decides what the apps show of a long message; the apps change for the developer toggle, the signs of a long message (a field of the item), its forward alert, and the controls and views of Read more. | D2, D5, D15, D20, D23, D28, D37, D39 |
| P4 | Receiving parts is always on; in the first release, sending in parts is off unless it is turned on, with developer tools and a further toggle in the apps or with a command in the terminal app; one version later it is on for everyone. | D5, D19, D34 |
| P5 | An item includes the number of its parts and is incomplete while parts are on their way; clients that need the whole text wait until none is on its way. | D11, D12, D30 |
| P6 | A long message keeps the features of a message: signing, partial edits, replies and forwards. | D13, D14, D27 |
| P7 | Long messages are folded in the chat, against abuse; the whole message is one tap away, in place or full screen. | D15, D21, D41, D43 |
| P8 | The numbers of the fold are tuned in use; the app tells them to the core, so they change without a change of the core. | D21, D46, D51 |
| P9 | An app loads only the part of a long message that it shows; the whole text is loaded when a person asks for it. | D37 |

| | Rule | Source |
|---|---|---|
| R1 (U1, U2) | With sending in parts on, a text of up to 8 parts, about 120 KB, is sent as one message and shown as one item to the sender and to every recipient. | D1, D3, D5 |
| R2 (U2) | The head, with part 1, the number of parts and the version of the text, is sent first, then parts 2 to n in order, each with its number; the recipient's core appends each part in order (section 7). | D11, D24 |
| R3 (U2) | One notification is shown for a long message, for its head, with the beginning of the text; the item is updated with each part without notification. The head states the mentions of the whole text, up to five as a text today, so a mention in a later part counts for the head's notification as mentions do today; the message keeps the mentions its received text contains. The iOS notification extension reads the head first, so it is not changed. | D1, D11 |
| R4 (U4) | An edit of a text of more than one part is sent as the splices that make it from the previous version, in one message; when they do not fit in one message or are longer than the new text, the whole new text is sent, as a new text is. An edit of a text of one part is sent with the whole text, as now. | D1, D14, D27 |
| R5 (U5) | A reply contains the beginning of a long quoted text, so that a reply to a long message is sent. | D1 |
| R6 (U5) | A forwarded long message is sent whole, in parts; with sending in parts off, it is refused, as a long new text is (R7). | P1, D19 |
| R20 (U5) | Forwarding a message whose parts are on their way, alone or with others, shows an alert modelled on today's alert for files not received yet (Kotlin `views/chat/ChatView.kt:3766-3833`, iOS `Shared/Views/Chat/ChatView.swift:1566-1628`), whose buttons are "Cancel" and "Forward" ("Forward messages" on iOS). Its title is today's "Forward 1 message(s)?"; its text "1 message(s) are still being received. Forward the received text?" and its buttons "Forward now", which sends the received text, and "Wait" are new in both apps. Forwarding a message with a lost part shows the alert with today's title and buttons and the new text "A part of 1 message(s) was lost. Forward the received text?"; the forwarded text is the received text (D47). The core reports both as new kinds of forward confirmation (`Controller.hs:1285-1290`), and reports one confirmation for all messages forwarded together (`Library/Commands.hs:1087-1101`): when a file of them is not received, today's alert for files is shown, with its actions, Download included, and the received text of a long message is forwarded as it is. | D23, D30, D47 |
| R7 (U19) | A text of more than 8 parts, or of more than one part while sending in parts is off, is refused with today's alerts. A text of 2 to 8 parts to a contact whose app is older is sent as several ordinary messages, each within one message, in order, after the alert "Send as 3 messages?", "**alice** uses an older app version.", with Cancel and Send, also in the iOS share extension; Cancel keeps the composed message: the first has the quote, the attachment and the forward mark. An edit to a text of more than one part, and a live message of more than one part, are refused there with today's alert. | D5, D7, D48, D50 |
| R8 (U7) | Parts are sent to every member of a group, whatever the version of the member's app; in channels and groups through relays, R9 applies; to a contact whose app is older, R7. The head contains, after part 1, the line "... (long message, upgrade the app)" in small font, and before it a line that closes a code block when part 1 ends inside one; older apps show part 1 and these lines and lose parts 2 to n; the new core removes them. Edits sent as splices are not shown by older apps, and no other edit is sent for them; an edit with the whole text updates part 1 there. | D6, D18, D32, D34, D35, D48 |
| R9 (U6) | In channels and groups through relays, parts are used only when every relay has the new version; otherwise the post, or an edit of a long post, is refused with the alert "Long message not sent", "Relay <name> of this channel uses an older version.", with OK. Relays, and admins in groups without relays, forward the head, each part and each edit when it is received. A member who receives a message through an admin with an older app sees what older apps show (R8). | D6, D9, D11, D38 |
| R10 (U6) | A long message is signed where messages are signed now: in groups with "Sign messages", in signed channel posts and in group texts with a payment address. In a signed message, the head, each part and each edit are signed on their own, and each is verified when it is received. The message shows as signed when every received part is signed, also while parts are on their way and after a part is lost. An unsigned part of a signed message is rejected, as an unsigned edit of a signed message is today: "message rejected: bad signature". A signed edit of an unsigned message carries the whole text, so the message becomes signed, as today; the edits by splices of a signed message are bounded, and the end of a signed live message carries the whole text. | D13, D49 |
| R11 | A live message can be updated beyond one part, in the same way as an edit. | D9 |
| R12 (U8) | In this release, the Claude Code plugin does not send in parts: Claude's long answers are split into several messages, as now, because a plugin that depends on sending in parts could not be released while it is off for users. In a later plugin release, a long answer is one message when the owner's app supports parts. | D4, D9, D19 |
| R13 (U1, U11) | The API types change by one field of an item, with the number of its parts, the number received, the parts lost and a lost edit; by the fold of a long item's text, for an app that tells the core the numbers of the fold; and by a command that returns the whole text of an item. | D2, D12, D24, D28, D37, D39 |
| R14 (U10) | An incomplete item is shown from part 1. While parts are on their way, dots follow its text: animated while parts are received, and still when none was received for 10 seconds, a new look (today the dots of a live message disappear after 10 seconds). A folded message shows the dots after "Read more", on its line. A lost part is shown by a warning icon beside the time, and a tap on the icon shows the alert "Message part lost", "A part of this message didn't arrive. The text has a gap where it was."; the text has no sign of it. | D20, D24, D29, D33, D39, D47, D52 |
| R21 | Parts are received in order: when a later part, an edit or another message of the same author in the same chat scope is received, the parts not received before it are shown as lost. A post made as the channel without a signature has no author, so it does not show the parts of another post as lost. An edit or another message that comes on the members' own connection, while the head came through an admin, does not show them as lost; the author's core also sends the parts to such a member directly when the two connect, and a deleted or removed message is not received again (section 6). A part is placed only with the head of the same author it was sent with, and not when it is received after its place was shown as lost; its copy through another relay is discarded as a duplicate. Parts can be received with messages of other members between them. | D20, D24, D30 |
| R22 | Every part is valid UTF-8 text on its own: parts are cut between characters, never inside one. | D25 |
| R23 (U13) | An edit is applied only to the version it was made from, and only when that version is complete; an edit of an earlier version is ignored. Otherwise the text stays at the last version applied, the time line shows a red pencil without text, and a tap on the message shows the alert "Edit skipped": "An edit of this message didn't arrive. Its text may be out of date."; the red pencil and the alert are removed when an edit with the whole text is received. | D28, D31 |
| R15 (U12) | A message over 24 lines is shown as its first 16 lines; a silent message at its own numbers (R31). Lines are counted as drawn: text wraps at the line width the app works to, 32 characters on phones and 80 on desktop, a link counts as the text drawn for it, and a line of a code block or a table row is drawn unwrapped and counts as one, or, when it is longer than 4 lines, as one for each 4 lines of its characters, so that a folded message stays small. A message whose text, with the addresses of its links, has more characters than 24 such lines is folded too, and its shown part has at most the characters of 16 such lines, so that a long link address that is not drawn is not loaded whole. When the cut falls inside a line, the last shown line ends with "…". Below it, on a line of its own, in the style of links: "Read more", with the time on that line. A diagonal expand icon is in the message's top right corner, on a line of its own above the text, so that it covers no text; a quote, an image or a link card above the text stays above it (D52). | D15, D21, D37, D40, D42, D44, D52 |
| R16 (U9) | Sending in parts is a core setting, off by default, changed by an API command. The apps turn it on when developer tools and the toggle under them, "Send long messages in parts", are both on, also in the iOS share extension; the terminal app and bots can change it with the command; the Claude Code plugin does not change it in this release. | D5, D19, D38 |
| R17 (U1, U11) | The Claude Code plugin and the bot libraries for Node.js and Python pass a long message on once none of its parts is on its way. For a lost part, the plugin passes the received text with "(a part of this message was lost)" after it, and bots get the received text and the numbers of the lost parts. The plugin does it from the release in which it uses a core with parts. | D11, D30, D47 |
| R18 | An attachment can be only in part 1, and it is not editable, as now. | D16 |
| R19 | Relays and admins forward parts and edits and send them in history to new members whatever the toggle; an item that already has parts is edited as R4 states whatever the toggle. | D5 |
| R24 (U15) | The terminal layout folds as the classic one (R15): the app tells the core the same numbers for every layout. | D40, D42, D44, D46 |
| R25 (U14) | After a tap on "Read more", the whole message is shown in place in the chat: the part on the screen stays where it is, and the rest appears below it. The expand icon stays in its top right corner. The message stays whole until the chat is opened again. | D41, D44, D52 |
| R26 (U16) | A live message is folded while it is updated. | D21 |
| R27 (U17) | Chat previews, quotes, the compose context and notifications show the beginning of a message, as now. A quote and the text of a notification contain at most its first 1,000 characters; the chat list and the compose context get the message as the chat has it, folded. | D21, D37 |
| R28 (U18) | After a tap on the expand icon, the whole message is shown on a screen of its own, drawn as in the chat, with Copy: on Android full screen, on iOS a sheet, on desktop over the chat. | D43, D44, D45 |
| R29 (U20) | Item info shows each version of a long message folded as in the chat, with "Read more", which shows that version whole in place; Copy and Share of a version get its whole text. | D37 |
| R30 (U12) | The app gets from the core only the part of a long message that it shows, in chats, items and events; "Read more", the expand icon, Copy, Share and Edit get the whole text from the core when they are tapped. The core folds every chat with the numbers that the app tells it: over how many lines a message is folded, how many it shows, the same two for silent messages (R31), and the line width; a client that tells none, as bots, the plugin and the terminal app, gets whole texts. | D37, D46, D51 |
| R31 (U21) | A message sent without notification, silent, folds at its own numbers: over 8 lines to its first 4, with "…", "Read more" and the expand icon as in R15. A message is silent by the priority its sender set, which every received item keeps; agents' messages in Claude Code sessions are sent silent, as the plugin sends them now. The numbers come from the hub's messages since agents' messages began (2026-12-08 to 12): 583 agents' messages, 57% of the text sent, a median of 62 lines on phones and 90% over 8 lines; 3,247 other silent messages, steps and notes, a median of 2 lines and 1% over 8, so they stay whole. | D51 |

## 6. System design

```mermaid
flowchart LR
  subgraph S["Sender's device"]
    SA["App, Claude Code plugin or bot"] --> SC["Core: splits the text when sending in parts is on; sends an edit as splices or as the whole text"]
  end
  SC -->|"the head, then parts 2 to n; edits"| N["SMP servers; relays in channels; admins in groups without relays"]
  N --> RC
  subgraph R["Recipient's device"]
    RC["Core: creates the item from the head, removes the text for older apps, appends the parts in order, applies an edit to its version; folds a long text with the app's numbers"] --> RA["App: draws the shown part with Read more, and loads the whole text on a tap; signs of parts on their way and of what was lost"]
    RC --> RB["Claude Code plugin, bots: get whole texts; wait while parts are on their way"]
  end
  SC -.->|"refused: too large, or a relay of the channel is older"| SA
```

What an app gets of a long message (D37):

```mermaid
sequenceDiagram
  participant A as App
  participant C as Core
  participant B as Bot, plugin, terminal app
  A->>C: the numbers of the fold: 24 and 16 lines, the line width
  C->>A: chats, items and events: each long text folded to its shown part
  A->>C: Read more, the expand icon, Copy, Share, Edit: the whole text of one item
  C->>A: the whole text
  C->>B: whole texts, as no numbers were told
```

A long item at the recipient's core and at a relay:

```mermaid
stateDiagram-v2
  [*] --> Receiving: a head of more than one part
  [*] --> Complete: a head of one part
  Receiving --> Receiving: the next part
  Receiving --> Complete: the last part
  Receiving --> PartSkipped: a later part, or another message of the author in the same chat scope (D30)
  PartSkipped --> PartSkipped: a later part
  Complete --> Complete: an edit of the next version
  Complete --> EditSkipped: an edit of a later version
  Receiving --> EditSkipped: an edit
  PartSkipped --> EditSkipped: an edit
  EditSkipped --> EditSkipped: an edit
  note right of EditSkipped: an edit with the whole text leads from every state to Receiving, or to Complete when it has one part; an older head or edit leaves the state as it is
```

Parts on their way are a state, not an error (D20); a lost part and a lost edit are shown (D24, D28; looks: D29, D31, D39). On one connection, a sender's parts are not mixed with the sender's other messages: a send command holds the chat lock (`Library/Commands.hs:778, 784, 825, 851`), and one call of the agent holds the locks of its connections and stores all its messages in one transaction (simplexmq `Agent.hs:2181-2187, 2514-2521`), so the head and the parts are sent in one call. The agent takes a notification flag for each message (simplexmq `Agent.hs:2199`), while the core sets one flag for all messages of a call today (`Library/Internal.hs:2310, 2775, 2809`) and sends the messages it stored for a member until the member connects all with notification (`Library/Internal.hs:2972-2977`): a flag for each batch, from the messages in it, is new core code, so that the head is sent with notification and the parts without. A relay already sets the flag for each batch it forwards (`Library/Subscriber.hs:4371`). Recipients can still receive other messages between the parts: in a group, messages of other members are received on other connections, and a relay forwards the messages of all members in one stream, in the order received (`Library/Subscriber.hs:1031-1040, 4368-4376`). The core therefore accepts messages of other members between parts; a message of the author after the head, in the same chat scope, shows the parts not received as lost (D30). Relays and admins forward the main chat and the chats with members in separate streams (`Delivery.hs:88-91`), so messages of two chat scopes are not in one order.

The messages of one connection are received in order: the agent reports a smaller message number as an error and a gap as skipped messages (simplexmq `Agent.hs:4376-4382`). A relay forwards messages in the order of their delivery tasks (`Store/Delivery.hs:117-135`). A subscriber is connected to every relay of a channel (`Library/Commands.hs:2429`) and keeps the first copy of each message (`Library/Internal.hs:3026-3029`); as each relay forwards in order, the first copies are in order unless a relay lost a message. A lost part is therefore found from a later part, a later edit or a later message of its author (D30); a lost edit is found only from a later edit of the same message. In direct and group chats, today's skipped-messages item is also created for the gap, where the next message is received (`Library/Subscriber.hs:575, 629, 1030, 1207, 2838-2841`); in a channel, it is shown as a message of the relay of that connection. The apps hide that item unless developer tools are on (Kotlin `views/chat/ChatItemsMerger.kt:121-122`, iOS `Shared/Views/Chat/ChatItemsMerger.swift:301-303`).

In groups without relays, admins forward a member's messages to the members not yet connected to that member (`Library/Subscriber.hs:1033-1039, 3911-3914, 4565-4590`). `x.msg.part` and `x.msg.edit` are forwarded events, as `x.msg.update` is (`Protocol.hs:552-574`), so the sender's core leaves the head and its parts to the admin to forward; with an event that is not forwarded in a call, the core stores all messages of the call until the members connect (`Library/Internal.hs:2921-2935`). After two members connect, a message of one can arrive on their own connection before parts still on their way through the admin (`Library/Internal.hs:3005-3013, 3030-3038`), so an edit or another message received on the members' own connection does not show as lost the parts of a message whose head was forwarded (section 7). Once the two connect, the admin stops forwarding the author's messages to that member (`Library/Subscriber.hs:3824-3829, 4576`), so parts still waiting at the admin are not forwarded; the author's core therefore also keeps the parts it leaves to an admin as pending messages of that member, and sends them when their connection is ready, as it sends pending messages now (`Library/Subscriber.hs:900`); a part received both ways is discarded as a duplicate, so the parts of a long message are sent twice to a member not yet connected to its author. Only parts are kept, not heads: a part creates no message, so a long message that the member deleted, or that a moderator removed, is not received again. Parts are placed only after their head, so parts that arrive before the head that the admin forwards are not placed. An admin's core forwards an unsigned message re-encoded from what it read, and a signed one in its original bytes (`Store/Delivery.hs:163-168`, `Protocol.hs:1680-1681`), and does not forward an event of an unknown type (`Library/Subscriber.hs:1142`). So a member who receives a long message through an admin with an older app sees part 1 and the text for older apps, as older apps show (D32); for a signed message, part 1, with parts 2 to n missing.

A relay forwards the head, each part and each edit when it is received, with the context of the item, as it forwards parts of file descriptions now (`Library/Subscriber.hs:2030-2052`). History for new members contains the current text of each long message as a head and its parts: up to 8 messages for one item, so up to 800 messages for the 100 items of history (`Library/Internal.hs:1424, 1432`). A new member's queue holds 128 messages (simplexmq `Server/Env/STM.hs:264-265`), so after 16 long messages the rest of the history waits until the member receives, as a sender's agent retries sending to a full queue (simplexmq `Agent.hs:2662-2673`).

The parts in history are the parts the relay received, with their numbers and the version of the text, so every relay sends the same parts, and a part lost at the relay is sent as lost and shown as lost to the new member too, also the last part; a text edited by splices is split again by the relay. A part is placed only with the head it was sent with, so the parts of two relays' new splits are never joined. Mention names are sent as received, so the text is the text of the author. A signed message is sent in history in its original bytes, as now (`Store/Messages.hs:2828-2838`, `Library/Internal.hs:1551-1555`): its head, its received parts and its edits by splices, each with its own signature, which the item keeps for this (D49). The new member verifies each and applies the edits in order, as any member did.

The text for older apps follows chat cards. A card's text ends with a newline and the link; the sender's app adds them (`views/chat/ComposeView.kt:923-927`, `Shared/Views/Chat/ComposeMessage/ComposeView.swift:1720`); an older core reads the unknown content type with its text (`Protocol.hs:959-961`), so older apps show the link; newer apps remove the link from the end of the text when they draw it (`views/chat/item/TextItemView.kt:839-856`, `Shared/Views/Chat/ChatItem/MsgContentView.swift:1211-1217`). The head's text is part 1, a newline and the line `!- ... (long message, upgrade the app)!` (D32); when part 1 ends inside an open code block, a line that closes the block precedes it (D35). The recipient's core removes these lines from a head with more than one part when it joins the parts.

The line is in the small-text markdown of SimpleX Chat, `!- text!` (`Markdown.hs:60, 446-451, 1007`), which the Claude Code plugin uses for its notes (plugin `messages.ts:450-452`). The receiving core parses it into the item's formatted text (`Messages.hs:670-671`), and the apps draw it small and grey: Android and desktop at 14 sp in the secondary colour (Kotlin `model/ChatModel.kt:5552`, `ui/theme/Type.kt:35-39`), iOS in the footnote style in the secondary label colour (`Shared/Views/Chat/ChatItem/MsgContentView.swift:676-679`), the terminal app faint (`Styled.hs:78`). It was added in https://github.com/simplex-chat/simplex-chat/pull/6697, first released in v6.5.0-beta.6 on 2026-03-30 and in v6.5.0 on 2026-04-30. Older apps show the line as follows (mockup 1-04):

| Apps | The line |
|---|---|
| 6.5.0 to 7.0 | Small and grey: each line of a text is parsed on its own (v7.0.4 `Markdown.hs:148-163`). |
| 7.1 | Small and grey. A code block that is not closed runs to the end of the text (v7.1.0 `Markdown.hs:642-651`; block markdown since v7.1.0, https://github.com/simplex-chat/simplex-chat/pull/7734), so when part 1 ends inside one, as a log pasted in a code block and longer than part 1 does, the sender closes the block before the line (D35); 6.5.0 to 7.0 show the closing line as text. |
| Before 6.5.0 | As text, with its marks: "!- ... (long message, upgrade the app)!", because their parser reads `!` only before a colour (v6.4.11 `Markdown.hs:222-223`). |

| Choice | Taken | Other options and their cost |
|---|---|---|
| How a long text is sent | As text parts, each one chat message (D1, D17) | One large SMP message: the SMP block is 16 KB (simplexmq `Transport.hs:155-156`), so every server and client would be changed. Files and inline files are not used (D17). |
| Rollout | Sending behind developer tools and a toggle in the first release, on for everyone one version later; receiving always on (D5, D34); to a contact whose app is older, ordinary messages (D48) | Sending decided by the versions of a group's members: members split by version (D5). |
| Order of the messages | The head first, then parts 2 to n, sent and received in order; a lost part stays lost (D11, D24) | In any order, placed by a digest of each part (the previous design): digests in the head, a store of parts received before their head. Parts first, the head last: the core keeps parts without an item, relays hold them until the head, and on iOS the notification extension reads parts before the head. |
| Identity of parts | A random ID of each sending of a text in parts, stated in the head and in each part, and the number of the part | The ID of the item and the version of the text: the item's ID exists only after its first message is created, and two relays' splits of one version in history would be joined. A digest of each part, listed in the head: up to 7 digests, about 300 bytes of part 1's room. |
| Signing (D13, D49) | The head, each part and each edit signed on their own, each verified when it is received; the signed bytes of each kept with the item and sent in history. | A digest of the whole text in the head and in each edit, parts unsigned (the previous design): nothing can be shown as signed until every part is received, and a lost part leaves the message unsigned. |
| Text for older apps | Part 1, a newline, a line that closes an open code block, and the line in small-text markdown, removed by the recipient's core (D18, D32, D35) | Removed by the apps when they draw it, as the card's link: every app, bot and the plugin would remove it, and the API text would contain it. |
| Where parts are joined | The recipient's core | Each app, plugin and bot: the same work in every client. |
| Where a long text is folded | The core, with the numbers that the app tells it; the whole text is loaded on a tap (D37) | Each app, from the whole text: up to 120 KB loaded for each long message on the screen. |
| Notification | On the head only | On every part: up to 8 notifications for one message. |
| Limit | 8 parts (D3); history of up to 800 messages for 100 items | 32 parts, about 500 KB: the queue of an offline recipient, 128 messages (simplexmq `Server/Env/STM.hs:264-265`), is filled by 4 such messages. |
| An edit | Splices in one message, or the whole text when they do not fit (D27) | The changed parts (the previous design): up to 15 KB for a one-word edit. The whole text always: up to 8 messages for a one-word edit. |

## 7. Parts and edits

Parts are sent and received in order and appended. An edit is a numbered version, made from the previous one by splices, or the whole new text. What a recipient misses is shown and stays missing; it is repaired only by an edit with the whole text.

Splitting:
- A part is a run of whole characters, so it is valid UTF-8 on its own (D25). The core holds texts as Unicode characters and cuts only between them, never inside a character, and not between a character and its combining marks.
- Size: each message of a long text fits the limits of one message. Its encoded JSON is at most 15,602 bytes (`Protocol.hs:999-1000`, measured at `:1056-1063`); in a binary batch, a signed head, part or edit also contains its signature before the JSON, within the same limit, at the sender, at relays and in history (`Messages/Batch.hs:46-49, 65-74, 91`; `Library/Internal.hs:1432, 2528`). On a connection with post-quantum encryption, a message over 13,380 bytes is compressed and is refused when it is still larger (`Library/Internal.hs:2557-2561, 2640`; `Protocol.hs:1011-1012`), so the splitter compresses such a part and cuts it shorter when it does not fit. The JSON encoder, aeson, writes a printable ASCII character as 1 byte, `"`, `\`, a line break, a carriage return and a tab as 2, another control character as 6 (`\u00XX`), and every other character as its UTF-8 bytes, 2 to 4 (`escapeAscii` in aeson's `Data/Aeson/Encoding/Builder.hs`). The splitter counts each character at this cost against the room the message leaves; part 1 has less room, as the head also contains the number of parts and the version, the text for older apps, and any quote, mentions or attachment; every part leaves room for a signature.
- Boundaries: before the last line break that fits, so that the next part starts with it; without one, after the last space; without one, between two characters.
- At most 8 parts; a longer text is refused (R7).

Sending:
- A new text: the head, with part 1, the number of parts n, version 0 and a new random ID of this sending, then parts 2 to n, each with that ID and its number, in one call of the agent. In a signed message, each of them is signed.
- An edit of a text of more than one part: version v + 1, with the splices that make it from version v, signed in a signed message. A splice is a position, a number of characters removed and the text inserted; the splices are applied in order, each to the text that the previous one made. The sender's core finds them with a diff of the lines of the two texts, so two changes far apart are two splices.
- When the splices do not fit in one message, or are longer than the new text, the edit is the whole new text instead: a head with version v + 1 and its parts, or a head of one part with version v + 1 when the new text has one part.
- An edit of a text of one part is sent with the whole text, as now. Once an item has a version, each of its edits states the next version; an edit without one, from an older app or of a text that never had more than one part, is applied as now.
- Edits are accepted within the edit window, as now: a day in direct chats, or as the group allows, and 54 hours more at the recipient (`Messages.hs:568-593`, `Library/Subscriber.hs:2154, 2449`).

Receiving, for one item:

```
on head(v, s, n, part1):                 -- a new text, or an edit with the whole text; s: the ID of this sending
  if the item exists and v <= version: ignore            -- an older copy, through another relay
  text = part1; version = v; sending = s; count = n; next = 2; skipped = []; editSkipped = false
on part(s, k, t):                        -- t: none for a part lost at the relay that sends history
  if no head of sending s by this author, or k < next: ignore   -- before its head, of another sending, or after its place was shown as lost
  if no t: lost(k); stop
  if the head is signed and the part is not: ignore, and show a message whose signature fails
  lost(k - 1)                                            -- a later part: the parts before it are lost
  text += t; next = k + 1
on edit(v, splices):
  if no item or v <= version: ignore                     -- an older edit, through another relay
  if inOrder: lost(count)                                -- the edit was sent after all parts
  if v == version + 1 and complete and the splices apply:
    text = apply(splices, text); version = v
  else editSkipped = true                                -- the text stays at its version
on another message of the same author in the same chat scope:   -- D30
  if inOrder: lost(count)
lost(k): for each part from next to k: skipped += part, at the end of the text
         next = max(next, k + 1)
inOrder: false when this message came on the members' own connection and the head was forwarded by an admin
complete: next > count and skipped == []
```

A part or an edit whose item does not exist is not placed: when its head is lost, the message is lost, as a lost message is lost today. On an item deleted on this device, parts and splice edits are not placed, and an edit with the whole text creates the item again, as an edit does now (`Library/Subscriber.hs:2129-2145, 2379-2414`). A head that the group's rules reject creates today's rejected item, and its parts and edits are not placed.

Signing (D13, D49): in a signed message, the head, each part and each edit are signed on their own, and each is verified when it is received, as any signed message is. A message whose signature fails is rejected before it reaches the item, and relays do not forward it (`Library/Subscriber.hs:1068, 4186-4188`). An item whose head is signed takes only signed and verified parts and edits, as a signed item takes only verified edits now (`Library/Subscriber.hs:2439-2446`); an unsigned one shows today's "message rejected: bad signature" (`Messages/CIContent.hs:376`). So every received part of a signed item is signed, and the item shows as signed while parts are on their way and after a part is lost.

A lost part is found from a later part, a later edit or a later message of the same author (D30); a lost edit is found only from a later edit of the same message. When the last edit is lost, the text stays at the previous version without a mark.

Example 1, a text of 5 parts whose part 3 is lost (⟨…⟩: the sign of parts on their way; ⚠: the warning icon beside the time):

| Received | Shown | Parts |
|---|---|---|
| the head: part 1 of 5 | p1 ⟨…⟩ | 1 of 5 |
| part 2 | p1 p2 ⟨…⟩ | 2 of 5 |
| part 4 | p1 p2 p4 ⟨…⟩ ⚠ | 3 of 5, part 3 lost |
| part 5 | p1 p2 p4 p5 ⚠; Claude gets it now, with the note of D47 | 4 of 5, part 3 lost |
| part 3, through a second relay | not placed: p1 p2 p4 p5 ⚠ | as before |

Example 2, recipient B misses an edit; then an edit, then an edit with the whole text:

| Sent by the author | Recipient A | Recipient B |
|---|---|---|
| version 0: the head and parts 2 to 4, text T0 | T0 | T0 |
| version 1: one splice: at 120, remove 5, insert "fixed" | T1 | not received: T0 |
| version 2: one splice: at 8,000, remove 0, insert 300 characters | T2 | made from version 1: T0, "edit skipped" |
| version 3: 20 KB pasted, the splices do not fit in one message: the whole text, a head and parts 2 to 6 | T3 | T3, the mark removed |

B learns that version 1 was lost only when version 2 is received.

Example 3, a channel with relays R1 and R2; R1 loses version 1:

| Received | Shown |
|---|---|
| version 0, complete, through R1 | T0 |
| version 2 through R1 | T0, "edit skipped" |
| version 1 through R2, its first copy | T1, "edit skipped": version 2 is still missing |
| version 2 through R2 | discarded as a duplicate: T1, "edit skipped" |

| Choice | Taken | Other options and their cost |
|---|---|---|
| Where a part goes | Appended, by its number (D24) | By a digest of each part listed in the head, in any order (the previous design): digests in the head, a store of parts received before their head, parts reused across edits. |
| Which text an edit applies to | A version number; applied only to the matching version (D28) | Only the digest of the result: one field fewer, but a part of an edit with the whole text needs another reference to its edit, and a wrong base text is found only after the splices are applied. Neither: an edit applied to a wrong text gives a wrong text without a mark. |
| The size of an edit | Splices in one message, or the whole text (D27) | Splices in several messages: an edit with parts of its own, and lost pieces of an edit. |

## 8. Core types

```haskell
-- The head of a text of more than one part is x.msg.new, or x.msg.update for an edit with the whole text:
-- content.text is part 1, a newline, a closing line when part 1 ends inside a code block, and the text for older apps, "!- ... (long message, upgrade the app)!".
data MsgParts = MsgParts {version :: TextVersion, split :: Maybe TextSplit} -- split: when the text needs more than one message
data TextSplit = TextSplit {partsId :: PartsId, count :: Int, olderAppsLength :: Int} -- partsId: random, one per sending
data MsgContainer = MsgContainer {content, mentions, file, ttl, live, scope, asGroup, priority, quote, parent, forward, forwardLink, parts :: Maybe MsgParts}
XMsgUpdate :: {msgId, content, mentions, ttl, live, scope, asGroup, priority, asNew, parts :: Maybe MsgParts} -> ChatMsgEvent 'Json

-- x.msg.part: part k of the sending partsId, 2 <= k <= count, sent after its head, without notification;
-- without text: a part lost at the relay that sends it in history.
XMsgPart :: {partsId :: PartsId, part :: Int, text :: Maybe Text} -> ChatMsgEvent 'Json

-- x.msg.edit: version `version` of a text of more than one part, made from version - 1;
-- the other fields are those of x.msg.update, except content and parts.
XMsgEdit :: {msgId :: SharedMsgId, version :: TextVersion, splices :: [Splice], mentions, ttl, live, scope, asGroup, priority, asNew} -> ChatMsgEvent 'Json
-- In a signed message, the head, each x.msg.part and each x.msg.edit are signed on their own (D49).
data Splice = Splice {at :: Int, remove :: Int, insert :: Text} -- in characters, applied in order

-- The API between the core and the apps: an item with more than one part.
data CIMeta = CIMeta {..., msgParts :: Maybe CIMsgParts, textFolded :: Maybe TextFold}   -- textFolded: the text is the shown part (D37)
data TextFold = TextFold {chainAddress :: Bool}           -- the whole text has a payment address: for the signing notice of a forward
data CIMsgParts = CIMsgParts {count :: Int, received :: Int, skipped :: [SkippedPart], editSkipped :: Bool}
data SkippedPart = SkippedPart {part :: Int, at :: Int}                              -- at: the place of the lost part in the text

-- The API of the fold (D37, D46): the app sets the numbers of the fold; the whole text of an item or of a version is loaded on request.
APISetFoldSettings FoldSettings            -- "/_fold 24 16 32 8 4": over 24 lines folded to 16, 32 characters a line; silent over 8 to 4
APIGetChatItem {chatRef, chatItemId}       -- the whole item
APIGetChatItemVersion {chatRef, chatItemId, chatItemVersionId}   -- the whole version, for item info

msgPartsVersion = VersionChat 24 -- the next free chat version
maxMsgParts = 8
```

An absent `parts` field is read as one message without a version, so messages from older apps are read as now. Older cores do not show `x.msg.part` and `x.msg.edit` (R8). An item contains its received text, without the text for older apps; for an app that told the core the numbers of the fold, a long text is folded (D37). The text has no sign of a lost part (D39): `skipped` lists the lost parts, for the warning icon, and the terminal app shows "[part 3 skipped]" in place of a lost part (D38). For a lost part, Copy and Forward get the received text, Claude the received text with a note after it, and bots the numbers of the lost parts in `skipped` (D47). The names are illustrative; part 3 fixes them.
