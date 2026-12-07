# Long texts as one message: decisions

The owner's decisions, each with the words it follows. Place: the SimpleX group of the Claude Code session, unless an entry names the decision page of this plan.

## The solution

### D1. The documented solution
- Decision: a text longer than one chat message is sent as up to 8 parts, each within one message, and shown as one chat item; for an edit, only the changes are sent (D27). This is the solution of `plans/2026-10-13-message-parts.md`; the open questions of that plan are not decided by it, the order of its messages is replaced by D11 and D24, and its edits by D27.
- Date: 2026-12-05.
- Words: "no, we discussed the solution, I think it might be even in our roadmap?"
- Shapes: P1, R1, R2, R3, R4, R5

### D2. Where the change is
- Decision: the change is mostly in the protocol and the core; the apps are changed little or not at all.
- Date: 2026-12-05.
- Words: "it's mostly protocol/core with minimal UI changes (or maybe no UI changes)"
- Shapes: P2, R13

### D3. The limit
- Decision: a long message is limited to about 120 KB, the 8 parts of D1; a longer text is refused (D7), and it is not sent as a file (D17).
- Date: 2026-12-05.
- Words: "though UI can be doing "send as file" over 120kb too."; "send as file can only be offered over 120kb"
- Shapes: R1, R7

### D10. The goal is long messages
- Decision: the goal is to support long messages; sending a long text as a file was only the owner's way around the missing support. People see a message.
- Date: 2026-12-05.
- Words: "I only explained that I am sending as files because app doesn't support long messages, the goal is to support them. We can use files under the hood later, but ux still should be it's a message with attachments."
- Shapes: P1; the problem statement
- Note: files under the hood are not used either (D17).

### D17. Text only
- Decision: a long text is sent only as text parts. A text sent as a file, several attachments, sending as a file and inline files are not used.
- Date: 2026-12-06.
- Words: "text as file, multiple attachments is not needed."; "Sending as file not needed too, only as text chunks. Using inline files is a bad idea, as people want text."
- Shapes: P1, the choices of part 1

### D11. The head first, the item incomplete until its parts are received
- Decision: part 1, the head with the number of parts, is sent first, then parts 2 to n. The chat item is marked as not complete until all its parts are received. Clients that need the whole text, such as the Claude Code plugin and bots, hold an incomplete item until it is complete.
- Date: 2026-12-05.
- Words: "this makes no sense, as plugin knows it's part 1 and can hold it. We just need some flag on chat item that it's not complete. Obv part 1 should arrive first."
- Shapes: P5, R2, R3, R9, R14, R17
- Note: with D24, an item with a lost part is never complete; Claude and bots get such an item once none of its parts is on its way, with "[part 3 skipped]" in place of a lost part (D30).

### D24. Order: parts in order, appended
- Decision: parts are sent and received in order, and each part is appended to the text. Parts in any order are not supported. A lost part is missing forever.
- Date: 2026-12-06, item 38999; it replaces the earlier decision that parts are received in any order.
- Words: "I think your splitting/editing algorithm is overcomplicated tbh. I'd drop in any order idea, in this case they can be just appended"; "I think by requiring in-order delivery simplifies things. This way missing part is missing forever"
- Shapes: R2, R21, part 1, section 7

### D25. Every part is valid UTF-8
- Decision: every part is valid UTF-8 text on its own: a text is split between characters, never inside one, and is not sent as bytes.
- Date: 2026-12-06.
- Words: "also important that every part is valid utf8 - I've not seen this constraint. So it cannot be just sent as bytes"
- Shapes: R22, section 7

### D12. The item includes the number of parts
- Decision: the head and the chat item include the number of parts, not only a flag; the item is incomplete while fewer parts than that number are received.
- Date: 2026-12-06.
- Words: "the message **includes** not just the flag, but the number of parts. We could use inline files I think but it might be worse for partial edits."
- Shapes: P5, R2, R13

## Rollout and older apps

### D5 (Q1). Staged rollout, without a file step
- Decision: the work is the protocol change. Receiving parts is always on. Sending in parts is off unless developer tools are on and a further toggle is on. Older versions show the beginning of a long text. Sending decided by the recipients' versions, which needs members split by version, is not built; it is a possible later step, to be explored.
- Date: 2026-12-05.
- Words: "I already said, that "send as file" makes no sense, we are doing protocol change, and send as file can only be offered over 120kb. We can have it enabled with dev tools only, as we need staged rollout. Or we can have it version dependent, but it requires splitting of members by version - has to be explored. I'd simply disable without dev tools + some extra toggle, the older versions would simply see the beginning."
- Shapes: P2, P4, R1, R7, R16, R19

### D19 (Q6). Who turns on sending in parts
- Decision: sending in parts is a core setting, off by default, changed by an API command; the apps change it with the toggle under developer tools, and the terminal app can use the command. The Claude Code plugin does not send in parts in this release and keeps splitting long answers into several messages, because a plugin that depends on sending in parts could not be released while it is off for users. The plugin still holds incomplete received items (D11).
- Date: 2026-12-06.
- Words: "I'd say don't use it in plugin yet, as it'll be unreleasable otherwise, CLI can use it - nobody will send 120kb texts there. So plugin will continue splitting."
- Shapes: P4, R6, R12, R16, the order of work

### D6 (Q2). Parts to all recipients
- Decision: parts are sent to every recipient, whatever the version of the recipient's app; older apps show part 1.
- Date: 2026-12-05.
- Words: "but yes, updating files is not possible, it's a mess. Parts to all."
- Shapes: R8

### D18. What older apps show
- Decision: older apps lose parts 2 to n. Part 1 contains a short text that older apps show and new clients remove, as the link in the text of a chat card.
- Date: 2026-12-06.
- Words: "Parts 2-n in old clients would simply be lost, and we can include some cuttable text in part 1 that old clients would show and new clients would remove - we already did it in some other case."; on the case: "I think it was chat cards"
- Shapes: R8; the text for older apps in part 1

### D22 (Q10). The text for older apps is true after an update
- Decision: the text that older apps show after part 1 does not promise that an update shows the rest, because the older app keeps part 1 after it is updated. The text: D32.
- Date: 2026-12-06.
- Words: "q10 that's a lie, as updating won't show this message. Propose better."
- Shapes: R8
- Note: on 2026-12-07 the owner chose the text of D32 with option C of Q22, for which the decision page stated "An update does not show the rest, so the text misleads."

### D32 (Q22). The text for older apps
- Decision: older apps show, after part 1, "... (long message, upgrade the app)" in small font. Whether each edit sent as splices is followed by an edit for older apps is open in Q22.
- Date: 2026-12-07, on the decision page.
- Words: "C", with the note "neither "... (long message, upgrade the app)" in small font. Explain D."
- Shapes: R8; the text for older apps in section 6 of part 1
- Note: option C on the page was "“… (long message: the rest needs a newer app version)”. An update does not show the rest, so the text misleads."; the text of the note replaces its text. Small font is the small-text markdown of the apps since 6.5.0 (part 1, section 6).

### D7 (Q3). No file offer
- Decision: a text over 8 parts is refused by the core as today, with today's alerts.
- Date: 2026-12-05.
- Words: "I htink file is extra, not needed initially. It's just bad UX."
- Shapes: R7

## Features of a long message

### D13. Signing
- Decision: long messages are signed where messages are signed now. How parts are covered by the signature is a technical choice (part 1, "Signing").
- Date: 2026-12-06.
- Words: "signing needs to be supported for parts I think, I don't see why it's a problem."
- Shapes: P6, R10

### D14. Partial edits
- Decision: for an edit of a long message, only the changes are sent, as D27 states.
- Date: 2026-12-06.
- Words: "Partial edits need to be supported too."
- Shapes: P6, R4

### D27. Edits are splices, or the whole text
- Decision: an edit of a long message is sent as a list of splices, applied in order; each splice states a position, what is removed and the text inserted. The sender's core makes the list compact with a diff; when it is not compact, the whole new text is sent.
- Date: 2026-12-06, item 38999.
- Words: "edits are just diffs - require some diffing algorithm to make them compact, and if they are not - just send the whole new message."; "For edits - maybe like OT did for partial string changes when any edit is a splice (what to replace with what, where "what" can include both position and text), and update message is a list of such splices applied sequentially?"
- Shapes: P6, R4, R11, section 7

### D28. A skipped edit is shown
- Decision: a recipient that misses an edit shows that an edit was skipped. The look: D31.
- Date: 2026-12-06, item 38999.
- Words: "Maybe we should number such edits, not to apply when they are skipped? not sure, complex... But yes, just show edit skipped status somehow. Propose UX. Most of the time it'll just work correctly"
- Shapes: R13, R23, section 7
- Note: the owner was unsure about numbering edits; part 1 proposes numbered versions (section 7), as the condition for showing a skipped edit.

### D31 (Q16). The mark of a lost edit
- Decision: a red pencil, without text, in the time line of the message; a tap on the message shows the alert "Edit skipped", "An edit of this message didn't arrive. Its text may be out of date."
- Date: 2026-12-07, on the decision page.
- Words: "B", the option "A red pencil, no text; the same alert on a tap."
- Shapes: R23
- Note: "the same alert" is the alert of option A on the page: "Edit skipped": "An edit of this message didn't arrive. Its text may be out of date."

### D16. Attachments
- Decision: an attachment can be only in part 1, and it is not editable, as now.
- Date: 2026-12-06.
- Words: "Attachment can be only in part one, and it's not editable as now - it's fine."
- Shapes: R18

### D8 (Q4). App changes
- Decision: replaced. The iOS notification extension is not changed, because it reads the head first (D11); "Read more" is built (D15); parts on their way are shown in the message itself (D20); a lost part is shown (D29); a lost edit is shown (D28, D31); the item's API field is the number of parts, the number received, the parts skipped and a skipped edit (D12, D24, D28).
- Date: 2026-12-05.
- Words: "q4 - D"
- Shapes: R13

### D20 (Q8). Incomplete is a state, not an error
- Decision: an incomplete item is shown from part 1. Parts on their way are a state, not an error, shown in the message itself. Parts may be received with other messages between them.
- Date: 2026-12-06.
- Words: "yes, from part 1 of course, and not with read mark but with something in the message itself - propose. Red is for errors, this is not. Error should only be recorded if not all parts arrive, and then something else arrives, but I think all parts are queued under one connection lock, so nothing should interleave while sending, really. Though maybe we should even allow interleaving and not treat it as error - too - one state less. So yes, it's just _incomplete_, not an error, propose how to show to the user."
- Shapes: P2, R13, R14, R21
- Note: the earlier "an item whose parts are never received stays incomplete" is replaced by D24, a lost part is missing forever. How a lost part is shown: D29; the owner wrote before it, item 38999, "there will then be dots like you proposed or "part 3 skipped" in red, like with skipped messages." A message of the same author between parts shows the parts not received as lost (D30).

### D29 (Q20). How parts on their way and a lost part look
- Decision: while parts are on their way, dots follow the received text: animated while parts arrive; after 10 seconds without a part, the dots stay, still. A lost part is a red italic "part 3 skipped" on a line of its own, in its place. In the chat, a folded message shows both after "Read more"; after "Read more", the message shows each in its place (D33).
- Date: 2026-12-07, on the decision page.
- Words: "A", the option "Dots while parts arrive, red when lost: the dots stay, still, after 10 seconds without a part; a lost part is red italic "part 3 skipped" on its own line, in its place. In the chat both show after "Read more"."
- Shapes: R14, R21, section 7

### D23 (Q11). Forwarding an incomplete message
- Decision: forwarding an incomplete message works as forwarding a message whose file is not received yet: an alert offers to wait until it is received or to forward now; "forward now" sends the received text. An incomplete message is not prohibited from forwarding, so that a message with a part that never arrives can still be forwarded.
- Date: 2026-12-06.
- Words: "q11 yes, makes sense to do what files do - show something like "wait until received" / "forward now" or something. Simply prohibiting would make errored messages not forwardable which is not good."
- Shapes: P2, R20

### D30 (Q21). When a part is shown as lost, and what copies get
- Decision: a part is shown as lost as soon as its author sends anything after it. Copy, Forward, Claude and bots get "[part 3 skipped]" in its place. Forwarding a message with a lost part asks "A part of 1 message(s) was lost. Forward the received text?"
- Date: 2026-12-07, on the decision page.
- Words: "A", the option "When the author sends anything after it; Copy, Forward, Claude and bots get "[part 3 skipped]" in its place. Forwarding asks "A part of 1 message(s) was lost. Forward the received text?""
- Shapes: P5, R17, R20, R21, sections 6 and 7

### D15. Read more
- Decision: long messages are folded with "Read more", against abuse.
- Date: 2026-12-06.
- Words: "Read more is needed I think - 120k text is a recipe for abuse."
- Shapes: P2, R15

### D21 (Q9). Thresholds of Read more
- Decision: the thresholds of Q9 option A; the numbers are tuned in use. The viewer of that option is replaced by D33.
- Date: 2026-12-06.
- Words: "q9 looks ok, not convinced about numbers but we'll see."
- Shapes: R15

### D33. No viewer: Read more shows the message in place
- Decision: there is no viewer. A tap on "Read more" shows the whole message in place in the chat; the Read more plan, `plans/2026-12-07-read-more/` on the branch `ep/read-more`, decides its details. The signs that this plan showed in the viewer are shown in place in the message after "Read more" (D29).
- Date: 2026-12-07, on the decision page, with the answer to Q20.
- Words: "where did "viewer" idea come from? I never suggested the viewer. There must be no "viewer"."
- Shapes: R14, R15
- Note: the viewer came from the agents, not from the owner. Open question 4 of `plans/2026-10-13-message-read-more.md` (https://github.com/simplex-chat/simplex-chat/pull/7811) proposed "a viewer screen in place of expansion in the item". Option A of Q9 of this plan, written by its author with the numbers of that question, said "A tap opens a viewer with the whole message and Copy", and its wireframe drew the viewer; the owner approved Q9 as "q9 looks ok, not convinced about numbers but we'll see." (D21).
- Note: later on 2026-12-07, in the SimpleX group, on that sentence of Q9 option A: "that may be a good idea if it's the second option, because it's not what people expect as default on "read more" I think". The Read more plan decides it.

### D9 (Q5). Scope of the core release
- Decision: channels and groups through relays are included, and a post is refused with the relay's name until every relay of the channel is updated; live messages are included, updated as edits; Claude's long answers come in a later plugin step. Signing: D13.
- Date: 2026-12-05.
- Words: "the rest ok"
- Shapes: R9, R11, R12

## Claude Code plugin

### D4. Long answers
- Decision: the same support for large messages is used for Claude's long answers.
- Date: 2026-11-11, in a list of future features.
- Words: "large message support for long replies - it's documented"
- Shapes: R12
- Note: not in this release (D19).
