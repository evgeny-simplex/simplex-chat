# Long texts as one message

Part 1 of the plan, for people. Decisions: [2-decisions.md](2-decisions.md). Open questions: [questions.md](questions.md). Material for part 3: the earlier plans [2026-10-13-message-parts.md](../2026-10-13-message-parts.md) and [2026-10-13-message-read-more.md](../2026-10-13-message-read-more.md).

A rule with a question in its source column is a proposal until that question is answered: it states the recommended option.

Paths: core `src/Simplex/Chat/`, Kotlin `apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/`, iOS `apps/ios/`, plugin `packages/simplex-chat-mcp/src/`.

## 1. Problem

The apps do not support long messages, so a long text is sent as a file instead (D10). The owner, 2026-12-05: "I keep hitting the same productivity block. Something fails, I need to save it to agents, get the message too large, go open the file, save there, save, attach the file, send. Not fun at all."

A chat message is limited to 15,602 bytes of encoded JSON, about 15 KB of text (`Protocol.hs:999-1000`), and the core refuses a longer text (`Store/Messages.hs:248-249`): Android and desktop show "Message is too large!" (`model/SimpleXAPI.kt:1284-1294`), iOS shows "Error sending message" with an internal error name (`Shared/Model/SimpleXAPI.swift:587-601, 648-654`). A reply contains the whole quoted text, so a reply to a message near the limit is refused as well (`Library/Internal.hs:374-400`). Claude's long answers are posted as several messages (`hub.ts:890, 1592-1609`).

## 2. User stories

| | Who, when | Outcome |
|---|---|---|
| U1 | The owner, when a failure leaves a long log | Pastes it into the session chat and sends it; Claude gets the whole text as one prompt, once all its parts are received |
| U2 | Anyone sending a text of up to about 120 KB to a contact or a group, while sending in parts is on | Recipients see one message, folded with "Read more", and get one notification |
| U4 | The author of a long message | Edits it; only the changes are sent; recipients see the new text |
| U5 | Anyone replying to or forwarding a long message | The reply or the forward is sent |
| U6 | A channel owner with a long post, signed or not | Subscribers see one post, verified when it is signed |
| U7 | A recipient whose app is older | Sees part 1, about 15 KB, and a short text that says the message continues |
| U8 | The owner, reading Claude's long answer | Sees several messages, as now; one message in a later plugin release |
| U9 | A tester, before sending in parts is on for everyone | Turns it on with developer tools and a further toggle in the apps, or with a command in the terminal app |
| U10 | A recipient of a long message that is not complete yet | Sees the received text, a sign that parts are on their way, and a sign in place of a part that was lost (Q20) |
| U11 | A bot author | Gets a long message once it is complete |
| U12 | Anyone in a chat that receives very long messages | Scrolls past them: each is folded to its beginning and opens whole on a tap |
| U13 | A recipient who missed an edit of a long message | Sees the last text received, marked as out of date, until an edit with the whole text is received (Q16) |

U3, a text sent as a file with one tap, is not built (D7, D17).

## 3. Product surface

| Where | Today | After |
|---|---|---|
| Developer tools | — | A further toggle for sending in parts (D5, D19) |
| Terminal app | — | A command that turns on sending in parts (D19) |
| Compose, sending in parts on | A text over about 15 KB is refused | Up to about 120 KB is sent as one message; a longer text is refused as today (D7) |
| Compose, sending in parts off | As above | As today (D5) |
| Chat | Every message drawn whole | A long message folded to its beginning, with "Read more" that opens it whole (D15, D21). A sign while parts are on their way, a sign in place of a lost part, and a mark of a lost edit in the time line (D20, D24, D28; looks: Q20, Q16) |
| Forward | Messages with files not yet received: an alert to forward them without files | A message whose parts are on their way: an alert to wait or to forward the received text now (D23); a message with a lost part: Q21 |
| Older apps | — | Part 1 and a short text that says only the beginning is shown; edits sent as splices are not shown (D18, D22; Q22) |
| Notification | One per message | One per long message, for its first part, with the beginning of the text (D11) |
| Claude Code sessions | Prompts of up to 15 KB; long answers in several messages | Prompts of up to 120 KB, passed once complete (D11); long answers still in several messages, until a later plugin release (D19) |
| Bots, the terminal app and the API | — | A long message is created from its first part and updated as its parts are received; the item includes the number of parts, the parts skipped and a skipped edit (D11, D12, D24, D28) |

![Read more](images/1-02-read-more.svg)

![Parts on their way](images/1-05-parts-arriving.svg)

![A lost part, option A of Q20](images/1-06-part-skipped.svg)

![A lost part, option B of Q20](images/1-08-part-lost-dots.svg)

![A lost edit](images/1-07-edit-skipped.svg)

## 4. Flows

### 4.1. A long text (U1, U2, U6)

The head is the message with part 1, the number of parts and the version of the text; in a signed message, also the digest of the whole text.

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
  Note over OC: events of an unknown type: not shown
```

### 4.3. A refused text

```mermaid
flowchart LR
  T["Text in compose"] --> C{"Core"}
  C -->|"one part, or up to 8 parts with sending in parts on"| M["One message"]
  C -->|"more than 8 parts, or more than one part with sending in parts off"| AL["Today's alert"]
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

### 4.5. Read more (U12)

```mermaid
flowchart LR
  I["Long message in the chat"] --> F["Its beginning and Read more"]
  F -->|"tap"| V["Viewer with the whole message and Copy"]
```

### 4.6. Order of work

```mermaid
flowchart LR
  S1["Core, apps with Read more, and the plugin's receiving: parts always received; sent with developer tools and a toggle, or a command in the terminal app"] -.-> S2["Later plugin release, once sending in parts is on for users: Claude's long answers as one message"]
  S1 -.-> S3["Later, to explore: sending decided by recipients' versions"]
```

## 5. Principles and rules

| | Principle | Source |
|---|---|---|
| P1 | A long text is one message, sent as text: one bubble, one notification, one item for Claude and bots. | D1, D10, D17 |
| P2 | The protocol and the core contain the change; the apps change for the developer toggle, the signs of a long message (a field of the item and a span kind of its formatted text), its forward alert and "Read more". | D2, D5, D15, D20, D23, D28 |
| P4 | Receiving parts is always on; sending in parts is off unless it is turned on, with developer tools and a further toggle in the apps or with a command in the terminal app, for a staged rollout. | D5, D19 |
| P5 | An item includes the number of its parts and is incomplete while parts are on their way; clients that need the whole text wait until none is on its way. | D11, D12; a lost part: Q21 |
| P6 | A long message keeps the features of a message: signing, partial edits, replies and forwards. | D13, D14, D27 |

| | Rule | Source |
|---|---|---|
| R1 (U1, U2) | With sending in parts on, a text of up to 8 parts, about 120 KB, is sent as one message and shown as one item to the sender and to every recipient. | D1, D3, D5 |
| R2 (U2) | The head, with part 1, the number of parts and the version of the text, is sent first, then parts 2 to n in order, each with its number; the recipient's core appends each part in order (section 7). | D11, D24 |
| R3 (U2) | One notification is shown for a long message, for its head, with the beginning of the text; the item is updated with each part without notification. The iOS notification extension reads the head first, so it is not changed. | D1, D11 |
| R4 (U4) | An edit of a text of more than one part is sent as the splices that make it from the previous version, in one message; when they do not fit in one message or are longer than the new text, the whole new text is sent, as a new text is. An edit of a text of one part is sent with the whole text, as now. | D1, D14, D27 |
| R5 (U5) | A reply contains the beginning of a long quoted text, so that a reply to a long message is sent. | D1 |
| R6 (U5) | A forwarded long message is sent whole, in parts; with sending in parts off, it is refused, as a long new text is (R7). | P1, D19 |
| R20 (U5) | Forwarding a message whose parts are on their way, alone or with others, shows an alert modelled on today's alert for files not received yet (Kotlin `views/chat/ChatView.kt:3743-3810`, iOS `Shared/Views/Chat/ChatView.swift:1571-1633`), whose buttons are "Cancel" and "Forward" ("Forward messages" on iOS). Its title is today's "Forward 1 message(s)?"; its text "1 message(s) are still being received. Forward the received text?" and its buttons "Forward now", which sends the received text, and "Wait" are new in both apps. The core reports it as a new kind of forward confirmation (`Controller.hs:1285-1290`). | D23; a lost part: Q21 |
| R7 | A text of more than 8 parts, or of more than one part while sending in parts is off, is refused with today's alerts. | D5, D7 |
| R8 (U7) | Parts are sent to every recipient. The head contains, after part 1, a short text for older apps; older apps show part 1 and that text and lose parts 2 to n; the new core removes the text. The text stays true after the older app is updated. Edits sent as splices are not shown by older apps; an edit with the whole text updates part 1 there. | D6, D18, D22; text and edits: Q22 |
| R9 (U6) | In channels and groups through relays, parts are used only when every relay has the new version; otherwise the post is refused with the relay's name. Relays, and admins in groups without relays, forward the head, each part and each edit when it is received. A member who receives a message through an admin with an older app sees what older apps show (R8). | D6, D9, D11 |
| R10 (U6) | A long message is signed where messages are signed now: in groups with "Sign messages", in signed channel posts and in group texts with a payment address. In a signed message, the head and each edit state the digest of the whole resulting text, which the signature covers; parts are not signed. The item is shown as verified when its text is complete and has that digest; while parts are on their way, and after a part is lost, it shows no signature mark. | D13 |
| R11 | A live message can be updated beyond one part, in the same way as an edit. | D9 |
| R12 (U8) | In this release, the Claude Code plugin does not send in parts: Claude's long answers are split into several messages, as now, because a plugin that depends on sending in parts could not be released while it is off for users. In a later plugin release, a long answer is one message when the owner's app supports parts. | D4, D9, D19 |
| R13 (U1, U11) | The API types change by one field of an item, with the number of its parts, the number received, the parts skipped and a skipped edit, and by one span kind of the item's formatted text, for a lost part, which both apps decode. | D2, D12, D20, D24, D28 |
| R14 (U10) | An incomplete item is shown from part 1. While parts are on their way, dots follow its text: animated while parts are received, and still when none was received for 10 seconds, a new look (today the dots of a live message disappear after 10 seconds). A lost part is shown in its place as a red "part 3 skipped" on a line of its own, in the style of the skipped-messages item. A folded message shows both after "Read more"; the viewer shows each in its place. | D20, D24; look: Q20 |
| R21 | Parts are received in order: when a later part is received, the parts before it are shown as lost. A part is not placed when it is received after its place was shown as lost, before its head, or with another version; its copy through another relay is discarded as a duplicate. Parts can be received with other messages between them. | D20, D24 |
| R22 | Every part is valid UTF-8 text on its own: parts are cut between characters, never inside one. | D25 |
| R23 (U13) | An edit is applied only to the version it was made from, and only when that version is complete; an edit of an earlier version is ignored. Otherwise the text stays at the last version applied, the time line shows a red "edit skipped", and a tap on the message explains it; the mark is removed when an edit with the whole text is received. | D28; look: Q16 |
| R15 (U12) | A message over 24 lines is shown as its first 16 lines and "Read more" (a line is 32 characters on phones, 80 on desktop); in the terminal layout, over 500 lines as 400. "Read more" opens the whole message in a viewer with Copy. Chat previews, quotes, the compose context and notifications use the first 1,000 characters; a live message is folded while it is updated. The thresholds are tuned in use. | D15, D21 |
| R16 (U9) | Sending in parts is a core setting, off by default, changed by an API command. The apps change it with the toggle under developer tools; the terminal app and bots can change it with the command; the Claude Code plugin does not change it in this release. | D5, D19 |
| R17 (U1, U11) | The Claude Code plugin and the bot libraries pass a long message on once none of its parts is on its way; the plugin does it from the release in which it uses a core with parts. | D11; a lost part: Q21 |
| R18 | An attachment can be only in part 1, and it is not editable, as now. | D16 |
| R19 | Relays and admins forward parts and edits and send them in history to new members whatever the toggle; an item that already has parts is edited as R4 states whatever the toggle. | D5 |

## 6. System design

```mermaid
flowchart LR
  subgraph S["Sender's device"]
    SA["App, Claude Code plugin or bot"] --> SC["Core: splits the text when sending in parts is on; sends an edit as splices or as the whole text"]
  end
  SC -->|"the head, then parts 2 to n; edits"| N["SMP servers; relays in channels; admins in groups without relays"]
  N --> RC
  subgraph R["Recipient's device"]
    RC["Core: creates the item from the head, removes the text for older apps, appends the parts in order, applies an edit to its version"] --> RA["App: folds it with Read more; signs of parts on their way and of what was lost"]
    RC --> RB["Claude Code plugin, bots: wait while parts are on their way"]
  end
  SC -.->|"refused: too large"| SA
```

A long item at the recipient's core and at a relay:

```mermaid
stateDiagram-v2
  [*] --> Receiving: a head of more than one part
  [*] --> Complete: a head of one part
  Receiving --> Receiving: the next part
  Receiving --> Complete: the last part
  Receiving --> PartSkipped: a later part, or another message of the author (Q21)
  PartSkipped --> PartSkipped: a later part
  Complete --> Complete: an edit of the next version
  Complete --> EditSkipped: an edit of a later version
  Receiving --> EditSkipped: an edit
  PartSkipped --> EditSkipped: an edit
  EditSkipped --> EditSkipped: an edit
  note right of EditSkipped: an edit with the whole text leads from every state to Receiving, or to Complete when it has one part; an older head or edit leaves the state as it is
```

Parts on their way are a state, not an error (D20); a lost part and a lost edit are shown (D24, D28; looks: Q20, Q16). On one connection, a sender's parts are not mixed with the sender's other messages: a send command holds the chat lock (`Library/Commands.hs:778, 784, 825, 851`), and one call of the agent holds the locks of its connections and stores all its messages in one transaction (simplexmq `Agent.hs:2181-2187, 2514-2521`), so the head and the parts are sent in one call. The agent takes a notification flag for each message (simplexmq `Agent.hs:2199`), while the core sets one flag for all messages of a call today (`Library/Internal.hs:2310, 2775, 2809`) and sends the messages it stored for a member until the member connects all with notification (`Library/Internal.hs:2972-2977`): a flag for each batch, from the messages in it, is new core code, so that the head is sent with notification and the parts without. A relay already sets the flag for each batch it forwards (`Library/Subscriber.hs:4371`). Recipients can still receive other messages between the parts: in a group, messages of other members are received on other connections, and a relay forwards the messages of all members in one stream, in the order received (`Library/Subscriber.hs:1031-1040, 4368-4376`). The core therefore accepts other messages between parts.

The messages of one connection are received in order: the agent reports a smaller message number as an error and a gap as skipped messages (simplexmq `Agent.hs:4376-4382`). A relay forwards messages in the order of their delivery tasks (`Store/Delivery.hs:117-135`). A subscriber is connected to every relay of a channel (`Library/Commands.hs:2429`) and keeps the first copy of each message (`Library/Internal.hs:3026-3029`); as each relay forwards in order, the first copies are in order unless a relay lost a message. A lost part is therefore found from a later part, a later edit or (Q21) a later message of its author; a lost edit is found only from a later edit of the same message. In direct and group chats, today's skipped-messages item is also created for the gap, where the next message is received (`Library/Subscriber.hs:575, 629, 1030, 1207, 2838-2841`); in a channel, it is shown as a message of the relay of that connection. The apps hide that item unless developer tools are on (Kotlin `views/chat/ChatItemsMerger.kt:118-119`, iOS `Shared/Views/Chat/ChatItemsMerger.swift:301-303`).

In groups without relays, admins forward a member's messages to the members not yet connected to that member (`Library/Subscriber.hs:1033-1039, 3911-3914, 4565-4590`). `x.msg.part` and `x.msg.edit` are forwarded events, as `x.msg.update` is (`Protocol.hs:552-574`), so the sender's core leaves the head and its parts to the admin to forward; with an event that is not forwarded in a call, the core stores all messages of the call until the members connect (`Library/Internal.hs:2921-2935`). After two members connect, a message of one can arrive on their own connection before parts still on their way through the admin (`Library/Internal.hs:3005-3013, 3030-3038`), so an edit or another message received on the members' own connection does not show as lost the parts of a message whose head was forwarded (section 7). An admin's core forwards an unsigned message re-encoded from what it read, and a signed one in its original bytes (`Store/Delivery.hs:163-168`, `Protocol.hs:1680-1681`), and does not forward an event of an unknown type (`Library/Subscriber.hs:1142`). So a member who receives a long message through an admin with an older app sees part 1 and the text for older apps, as older apps show (Q22); for a signed message, part 1, with parts 2 to n missing.

A relay forwards the head, each part and each edit when it is received, with the context of the item, as it forwards parts of file descriptions now (`Library/Subscriber.hs:2030-2052`). History for new members contains the current text of each long message as a head and its parts: up to 8 messages for one item, so up to 800 messages for the 100 items of history (`Library/Internal.hs:1424, 1432`). A new member's queue holds 128 messages (simplexmq `Server/Env/STM.hs:264-265`), so after 16 long messages the rest of the history waits until the member receives, as a sender's agent retries sending to a full queue (simplexmq `Agent.hs:2662-2673`). A signed message is sent in history with its last signed message in its original bytes, as now (`Store/Messages.hs:2828-2838`, `Library/Internal.hs:1551-1555`). When that is a head, it is sent with the parts of the current text. When it is an edit, it follows a head and parts of the current text, re-encoded as unsigned messages are now, and the recipient's core verifies the text by the digest signed in the edit, without applying the edit again (section 7).

The text for older apps follows chat cards. A card's text ends with a newline and the link; the sender's app adds them (`views/chat/ComposeView.kt:923-927`, `Shared/Views/Chat/ComposeMessage/ComposeView.swift:1720`); an older core reads the unknown content type with its text (`Protocol.hs:959-961`), so older apps show the link; newer apps remove the link from the end of the text when they draw it (`views/chat/item/TextItemView.kt:839-856`, `Shared/Views/Chat/ChatItem/MsgContentView.swift:1211-1217`). The head's text is part 1, a newline and a fixed text; the recipient's core removes that text from a head with more than one part when it joins the parts.

| Choice | Taken | Other options and their cost |
|---|---|---|
| How a long text is sent | As text parts, each one chat message (D1, D17) | One large SMP message: the SMP block is 16 KB (simplexmq `Transport.hs:155-156`), so every server and client would be changed. Files and inline files are not used (D17). |
| Rollout | Sending behind developer tools and a toggle; receiving always on (D5) | Sending decided by the recipients' versions: members split by version; to explore later (D5). |
| Order of the messages | The head first, then parts 2 to n, sent and received in order; a lost part stays lost (D11, D24) | In any order, placed by a digest of each part (the previous design): digests in the head, a store of parts received before their head. Parts first, the head last: the core keeps parts without an item, relays hold them until the head, and on iOS the notification extension reads parts before the head. |
| Identity of parts | The version of the text and the number of the part | A digest of each part, listed in the head: up to 7 digests, about 300 bytes of part 1's room. |
| Signing (D13) | In a signed message, the head and each edit state the digest of the whole resulting text, and the signature covers it, so the unsigned parts are covered by it, as an unsigned roster is covered by its signed header (`Protocol.hs:383-399`). One signed message is stored with the item and sent in history, as now. | Every part signed: the signed bytes of each part stored with the item and sent in history, and the item verified only when every part is. |
| Text for older apps | Part 1, a newline and a fixed text, removed by the recipient's core (D18) | Removed by the apps when they draw it, as the card's link: every app, bot and the plugin would remove it, and the API text would contain it. |
| Where parts are joined | The recipient's core | Each app, plugin and bot: the same work in every client. |
| Notification | On the head only | On every part: up to 8 notifications for one message. |
| Limit | 8 parts (D3); history of up to 800 messages for 100 items | 32 parts, about 500 KB: the queue of an offline recipient, 128 messages (simplexmq `Server/Env/STM.hs:264-265`), is filled by 4 such messages. |
| An edit | Splices in one message, or the whole text when they do not fit (D27) | The changed parts (the previous design): up to 15 KB for a one-word edit. The whole text always: up to 8 messages for a one-word edit. |

## 7. Parts and edits

Parts are sent and received in order and appended. An edit is a numbered version, made from the previous one by splices, or the whole new text. What a recipient misses is shown and stays missing; it is repaired only by an edit with the whole text.

Splitting:
- A part is a run of whole characters, so it is valid UTF-8 on its own (D25). The core holds texts as Unicode characters and cuts only between them, never inside a character, and not between a character and its combining marks.
- Size: each message of a long text fits the limits of one message. Its encoded JSON is at most 15,602 bytes (`Protocol.hs:999-1000`, measured at `:1056-1063`); in a binary batch, a signed head or edit also carries its signature before the JSON, within the same limit, at the sender, at relays and in history (`Messages/Batch.hs:46-49, 65-74, 91`; `Library/Internal.hs:1432, 2528`). On a connection with post-quantum encryption, a message over 13,380 bytes is compressed and is refused when it is still larger (`Library/Internal.hs:2557-2561, 2640`; `Protocol.hs:1011-1012`), so the splitter compresses such a part and cuts it shorter when it does not fit. The JSON encoder, aeson, writes a printable ASCII character as 1 byte, `"`, `\`, a line break, a carriage return and a tab as 2, another control character as 6 (`\u00XX`), and every other character as its UTF-8 bytes, 2 to 4 (`escapeAscii` in aeson's `Data/Aeson/Encoding/Builder.hs`). The splitter counts each character at this cost against the room the message leaves; part 1 has less room, as the head also contains the number of parts and the version, in a signed message the digest and the signature, the text for older apps, and any quote, mentions or attachment.
- Boundaries: before the last line break that fits, so that the next part starts with it; without one, after the last space; without one, between two characters.
- A sign in place of a lost part stands on a line of its own (Q20): the core adds a line break before and after it where the parts around it do not provide one.
- At most 8 parts; a longer text is refused (R7).

Sending:
- A new text: the head, with part 1, the number of parts n and version 0, then parts 2 to n, each with the version and its number, in one call of the agent. A signed head also states the digest of the whole text.
- An edit of a text of more than one part: version v + 1, with the splices that make it from version v; a signed edit also states the digest of the new text. A splice is a position, a number of characters removed and the text inserted; the splices are applied in order, each to the text that the previous one made. The sender's core finds them with a diff of the two texts.
- When the splices do not fit in one message, or are longer than the new text, the edit is the whole new text instead: a head with version v + 1 and its parts, or a head of one part with version v + 1 when the new text has one part.
- An edit of a text of one part is sent with the whole text, as now. Once an item has a version, each of its edits states the next version; an edit without one, from an older app or of a text that never had more than one part, is applied as now.
- Edits are accepted within the edit window, as now: a day in direct chats, or as the group allows, and 54 hours more at the recipient (`Messages.hs:568-593`, `Library/Subscriber.hs:2154, 2449`).

Receiving, for one item:

```
on head(v, n, part1, d):                 -- a new text, or an edit with the whole text; d: in a signed head
  if the item exists and v <= version: ignore            -- an older copy, through another relay
  text = part1; version = v; count = n; next = 2; skipped = []; editSkipped = false; digest = d
on part(v, k, t):
  if no item, v /= version or k < next: ignore           -- before its head, of another version, or after its place was shown as lost
  lost(k - 1)                                            -- a later part: the parts before it are lost
  text += t; next = k + 1
on edit(v, splices, d):                  -- d: in a signed edit
  if no item or v < version: ignore                      -- an older edit, through another relay
  if v == version: verified when d is signed and digest(text) == d; stop   -- history: the current text, then its signed edit
  if inOrder: lost(count)                                -- the edit was sent after all parts
  if v == version + 1 and complete and (no d or digest(apply(splices, text)) == d):
    text = apply(splices, text); version = v; digest = d
  else editSkipped = true                                -- the text stays at its version
on another message of the same author:   -- Q21, option A
  if inOrder: lost(count)
lost(k): for each part from next to k: skipped += part; text += its sign
         next = max(next, k + 1)
inOrder: false when this message came on the members' own connection and the head was forwarded by an admin
complete: next > count and skipped == []
```

A part or an edit whose item does not exist is not placed: when its head is lost, the message is lost, as a lost message is lost today. On an item deleted on this device, parts and splice edits are not placed, and an edit with the whole text creates the item again, as an edit does now (`Library/Subscriber.hs:2129-2145, 2379-2414`). A head that the group's rules reject creates today's rejected item, and its parts and edits are not placed.

Signing: in a signed message, the head and each edit state the digest of the whole resulting text, which the signature covers, and parts are not signed (D13). The item is verified when its text is complete and has the signed digest; while parts are on their way, and after a part is lost, the item shows no signature mark, because today's red mark of a missing signature says "Sent before the channel started signing, or fake." (`Types/Shared.hs:169-172`, Kotlin `views/chat/item/CIMetaView.kt:137-140`, `strings.xml:851-852`). An item whose head is signed takes only signed and verified edits, as a signed item does now (`Library/Subscriber.hs:2439-2446`).

A lost part is found from a later part, a later edit or (Q21) a later message of the same author; a lost edit is found only from a later edit of the same message. When the last edit is lost, the text stays at the previous version without a mark.

Example 1, a text of 5 parts whose part 3 is lost (⟨…⟩: the sign of parts on their way; ✗3: the sign of lost part 3):

| Received | Shown | Parts |
|---|---|---|
| the head: part 1 of 5 | p1 ⟨…⟩ | 1 of 5 |
| part 2 | p1 p2 ⟨…⟩ | 2 of 5 |
| part 4 | p1 p2 ✗3 p4 ⟨…⟩ | 3 of 5, part 3 skipped |
| part 5 | p1 p2 ✗3 p4 p5; Claude gets it now, with part 3 as Q21 decides | 4 of 5, part 3 skipped |
| part 3, through a second relay | not placed: p1 p2 ✗3 p4 p5 | as before |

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
-- content.text is part 1, a newline and the text for older apps.
data MsgParts = MsgParts {count :: Int, version :: Int, digest :: Maybe TextDigest} -- digest: in a signed head
data MsgContainer = MsgContainer {content, mentions, file, ttl, live, scope, asGroup, priority, quote, parent, forward, forwardLink, parts :: Maybe MsgParts}
XMsgUpdate :: {msgId, content, mentions, ttl, live, scope, asGroup, priority, asNew, parts :: Maybe MsgParts} -> ChatMsgEvent 'Json

-- x.msg.part: part k of a version, 2 <= k <= count, sent after its head, without notification;
-- msgId is the ID of the item.
XMsgPart :: {msgId :: SharedMsgId, version :: Int, part :: Int, text :: Text} -> ChatMsgEvent 'Json

-- x.msg.edit: version `version` of a text of more than one part, made from version - 1;
-- the other fields are those of x.msg.update, except content and parts.
XMsgEdit :: {msgId :: SharedMsgId, version :: Int, splices :: [Splice], digest :: Maybe TextDigest, mentions, ttl, live, scope, asGroup, priority, asNew} -> ChatMsgEvent 'Json -- digest: in a signed edit
data Splice = Splice {at :: Int, remove :: Int, insert :: Text} -- in characters, applied in order

-- The API between the core and the apps: an item with more than one part.
data CIMeta = CIMeta {..., msgParts :: Maybe CIMsgParts}
data CIMsgParts = CIMsgParts {count :: Int, received :: Int, skipped :: [Int], editSkipped :: Bool}
data Format = ... | PartSkipped {part :: Int} -- the sign of a lost part in the item's formatted text

msgPartsVersion = VersionChat 24 -- the next free chat version
maxMsgParts = 8
```

An absent `parts` field is read as one part, so messages from older apps are read as now. Older cores do not show `x.msg.part` and `x.msg.edit` (Q22). An item contains its received text, without the text for older apps, in every response and event; a lost part is a span of its own in the item's formatted text, drawn as Q20 decides, and its text is what Copy uses (Q21). The names are illustrative; part 3 fixes them.
