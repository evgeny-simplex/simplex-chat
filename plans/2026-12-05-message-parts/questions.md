# Long texts as one message: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered: Q1 to Q11, in [2-decisions.md](2-decisions.md). Q12 is open again: its answer, recorded earlier as D26, was the lead's proposal, not the owner's words. Open, in four questions: Q20 groups Q12, Q15 and Q19; Q21 groups Q14 and Q17; Q16; Q22 groups Q13 and Q18.

## Q20. How a missing part looks

Today: a live message shows three grey dots after its text, animated, and shows no dots 10 seconds after its last update (Kotlin `views/chat/item/TextItemView.kt:98-111`, `model/ChatModel.kt:4205`; iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:56, 84-91, 218-222`, `SimpleXChat/ChatTypes.swift:4563`). A lost message is shown as "1 skipped message(s)" in red italics, hidden without developer tools (Kotlin `views/chat/item/IntegrityErrorItemView.kt:52-60`, `strings.xml:1521`, `views/chat/ChatItemsMerger.kt:118-119`). A message over 24 lines is folded to 16 lines and "Read more" (D21), so parts 2 to 8 are below the fold.

The owner: "missing part is missing forever, there will then be dots like you proposed or "part 3 skipped" in red, like with skipped messages." Earlier: "Red is for errors, this is not." (D20, D24)

| Option | What people get |
|---|---|
| A. Dots after the received text while parts are on their way: animated while parts arrive, and still when none arrived for 10 seconds, a new look. A lost part: red italic "part 3 skipped" on a line of its own, in its place. In the chat, both show after "Read more"; in the viewer, in place. Mockups [1-05](images/1-05-parts-arriving.svg), [1-06](images/1-06-part-skipped.svg). | Waiting and loss look different; a loss reads as an error. |
| B. The owner's alternative: as A, but a lost part is shown as still grey dots in its place, without red. Mockups [1-05](images/1-05-parts-arriving.svg), [1-08](images/1-08-part-lost-dots.svg). | No red. A lost part looks like a part still on its way. |
| C. As A, but both signs show only in the viewer. | A folded message in the chat looks complete. |
| D. As A, with "part 3 of 5 skipped". | Also how many parts the message has. |

Recommendation: A.

## Q21. A lost part: when it is shown, and what Copy, Forward, Claude and bots get

Today: a gap is found only when a later message of the same connection arrives (simplexmq `Agent.hs:4376-4382`); a sender's app stops sending a message after 2 days of network errors, or 7 days of a full queue (simplexmq `Agent/Env/SQLite.hs:237, 242`). Copy puts the item's text on the clipboard (Kotlin `views/chat/item/ChatItemView.kt:450-455`). Forwarding a message whose file failed asks "1 file(s) failed to download. Forward messages without files?", with "Cancel" and "Forward" (Kotlin `views/chat/ChatView.kt:3743-3810`, `strings.xml:557-564`).

The owner: "Error should only be recorded if not all parts arrive, and then something else arrives" (D20); Claude and bots wait until a message is complete (D11); forwarding is never prohibited (D23).

| Option | What people get |
|---|---|
| A. A part is shown as lost as soon as its author sends anything after it. Copy, Forward, Claude and bots get the line "[part 3 skipped]" in its place. Forwarding such a message asks "A part of 1 message(s) was lost. Forward the received text?", with "Cancel" and "Forward". | The sign of parts on their way never stays on a message whose author keeps writing. Every copy shows where text is missing. |
| B. As A, but a part is shown as lost only when a later part or an edit of the same message arrives. | A lost last part keeps the sign of parts on their way until the author edits the message; Claude and bots never get it. |
| C. As A, and also 2 days after the last part received. | The sign never stays, even when the author is silent; a part delayed by a full queue, up to 7 days, is shown as lost and not placed when it arrives. |
| D. As A, but Copy, Forward, Claude and bots get the received parts joined, with nothing in the gap. | A copy reads as a complete text; the gap is seen only in the app. |

Recommendation: A.

## Q16. The mark of a lost edit

Today: the time line of an edited message shows a grey pencil (Kotlin `views/chat/item/CIMetaView.kt:101-103`, iOS `Shared/Views/Chat/ChatItem/CIMetaView.swift:138-140`); a message without its signature shows a red crossed seal there, and a tap shows "Signature missing", "Sent before the channel started signing, or fake." (Kotlin `CIMetaView.kt:137-140`, `views/chat/item/ChatItemView.kt:136-144`, `strings.xml:851-852`).

The owner: "just show edit skipped status somehow. Propose UX." (D28). A lost edit is found from the next edit; the text stays at the last version received until an edit with the whole text (R23).

| Option | What people get |
|---|---|
| A. Red "edit skipped" after the pencil; a tap on the message shows "Edit skipped", "An edit of this message didn't arrive. Its text may be out of date." Mockup [1-07](images/1-07-edit-skipped.svg). | The state in words, and its meaning on a tap. |
| B. A red pencil without text; the same alert on a tap. | A smaller mark; its meaning only in the alert. |
| C. Red "edit skipped" after the pencil, without an alert. | The state in words only. |

Recommendation: A.

## Q22. What older apps show

Today: an older app does not show a message of an unknown type, so it loses parts 2 to n and edits sent as splices (`Library/Subscriber.hs:617, 1142`). A chat card's text ends with a link that older apps show and newer apps hide (`views/chat/item/TextItemView.kt:839-856`).

Decided: older apps show part 1 and a short text that new apps remove (D18); the text stays true after the older app is updated (D22). A member who receives a message through an admin with an older app, in a group without relays, sees the same.

| Option | What people get |
|---|---|
| A. "… (only the beginning of this long message can be shown)". After an edit sent as splices, older apps keep the beginning of the last text sent whole. Mockup [1-04](images/1-04-older-app.svg), left. | True before and after an update. The beginning can be out of date after an edit. |
| B. As A, with "… (this message continues; this app version shows only its beginning)". Mockup [1-04](images/1-04-older-app.svg), middle. | True when received; after an update, the message stays cut although the text names "this app version". |
| C. As A, with "… (long message: the rest needs a newer app version)". Mockup [1-04](images/1-04-older-app.svg), right. | After an update, the reader has a newer version and still sees only the beginning. |
| D. As A, and each edit sent as splices is followed by an update of the beginning for older apps. | Older apps show the current beginning; each such edit costs one more message of up to 15 KB, which new apps ignore. |

Recommendation: A.
