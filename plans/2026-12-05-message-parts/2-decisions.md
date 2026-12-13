# Long messages: decisions

The owner's decisions. Place: an item of the SimpleX group of the Claude Code session, or a question on the decision page of this plan or of the Read more plan.

The Read more plan, `plans/2026-12-07-read-more/` on the branch `ep/read-more`, is part of this plan since D36. Its decisions have these IDs here:

| Read more | Here |
|---|---|
| D1 | D15, the same decision |
| D2 | D21, the same decision |
| D3 (its Q1) | D40 |
| D4 | D41 |
| D5 (its Q3) | D42 |
| D6 | D43 |
| D7 (its Q5) | D44 |
| D8 (its Q6) | D45 |

## One feature

### D36. Long messages and Read more are one feature
- Decision: long messages and Read more are one feature, with one plan, one pull request and one agent. The decisions of the Read more plan become decisions of this plan.
- Date: 2026-12-08.
- Place: the SimpleX group of the session, and the decision page of this plan, a note on Q26.
- Shapes: the whole plan; the IDs above

### D37. The core decides what a long message shows
- Decision: the core decides what the apps show of a long message. The app tells the core the screen width it works to, and the core sends only the part of a long message that is shown; "Read more" and the full-screen view are API calls that return the whole text. Item info folds long texts too. The reason: otherwise up to 120 KB would be loaded for every long message on the screen.
- Date: 2026-12-08.
- Place: the decision page of the Read more plan, a note on its Q8.
- Shapes: P2, P9, R13, R15, R29, R30, the API
- Note: it replaces the statement of the Read more plan that its change is in the apps only and that item info shows every version whole.
- Note: since D46, the app also tells the core over how many lines a message is folded and how many it shows, and the core folds every chat with these numbers.

## The solution

### D1. The documented solution
- Decision: a text longer than one chat message is sent as up to 8 parts, each within one message, and shown as one chat item; for an edit, only the changes are sent (D27). This is the solution of `plans/2026-10-13-message-parts.md`; the open questions of that plan are not decided by it, the order of its messages is replaced by D11 and D24, and its edits by D27.
- Date: 2026-12-05.
- Place: item 35264.
- Shapes: P1, R1, R2, R3, R4, R5

### D2. Where the change is
- Decision: the change is mostly in the protocol and the core; the apps are changed little or not at all.
- Date: 2026-12-05.
- Place: item 35293.
- Shapes: P2, R13

### D3. The limit
- Decision: a long message is limited to about 120 KB, the 8 parts of D1; a longer text is refused (D7), and it is not sent as a file (D17).
- Date: 2026-12-05.
- Place: items 35293 and 35366.
- Shapes: R1, R7

### D10. The goal is long messages
- Decision: the goal is to support long messages; sending a long text as a file was only the owner's way around the missing support. People see a message.
- Date: 2026-12-05.
- Place: the SimpleX group of the session.
- Shapes: P1; the problem statement
- Note: files under the hood are not used either (D17).

### D17. Text only
- Decision: a long text is sent only as text parts. A text sent as a file, several attachments, sending as a file and inline files are not used, because people want text.
- Date: 2026-12-06.
- Place: item 35386.
- Shapes: P1, the choices of part 1

### D11. The head first, the item incomplete until its parts are received
- Decision: part 1, the head with the number of parts, is sent first, then parts 2 to n. The chat item is marked as not complete until all its parts are received. Clients that need the whole text, such as the Claude Code plugin and bots, hold an incomplete item until it is complete.
- Date: 2026-12-05.
- Place: item 35375.
- Shapes: P5, R2, R3, R9, R14, R17
- Note: with D24, an item with a lost part is never complete; Claude and bots get such an item once none of its parts is on its way (D30); what they get for a lost part: D47.

### D24. Order: parts in order, appended
- Decision: parts are sent and received in order, and each part is appended to the text. Parts in any order are not supported. A lost part is missing forever.
- Date: 2026-12-06; it replaces the earlier decision that parts are received in any order.
- Place: item 38999.
- Shapes: R2, R21, part 1, section 7

### D25. Every part is valid UTF-8
- Decision: every part is valid UTF-8 text on its own: a text is split between characters, never inside one, and is not sent as bytes.
- Date: 2026-12-06.
- Place: item 36396.
- Shapes: R22, section 7

### D12. The item includes the number of parts
- Decision: the head and the chat item include the number of parts, not only a flag; the item is incomplete while fewer parts than that number are received.
- Date: 2026-12-06.
- Place: item 35379.
- Shapes: P5, R2, R13

## Rollout and older apps

### D5 (Q1). Staged rollout, without a file step
- Decision: the work is the protocol change. Receiving parts is always on. Sending in parts is off unless developer tools are on and a further toggle is on. Older versions show the beginning of a long text. Sending decided by the recipients' versions, which needs members split by version, is not built; it is a possible later step, to be explored.
- Date: 2026-12-05.
- Place: item 35366.
- Shapes: P2, P4, R1, R7, R16, R19
- Note: sending in parts is on for everyone one version after the first release (D34). A long text to a contact whose app is older is sent as several ordinary messages (D48).

### D19 (Q6). Who turns on sending in parts
- Decision: sending in parts is a core setting, off by default, changed by an API command; the apps change it with the toggle under developer tools, and the terminal app can use the command. The Claude Code plugin does not send in parts in this release and keeps splitting long answers into several messages, because a plugin that depends on sending in parts could not be released while it is off for users. The plugin still holds incomplete received items (D11).
- Date: 2026-12-06.
- Place: item 36371.
- Shapes: P4, R6, R12, R16, the order of work

### D6 (Q2). Parts to all recipients
- Decision: parts are sent to every recipient, whatever the version of the recipient's app; older apps show part 1.
- Date: 2026-12-05.
- Place: item 35366.
- Shapes: R8
- Note: in channels and groups through relays, a post is refused while a relay is older (D9). To a contact whose app is older, a long text is sent as several ordinary messages (D48).

### D48 (Q32). A long text to a contact whose app is older
- Decision: a long text to a contact whose app is older is split automatically into ordinary messages, with an alert; in channels and groups it is sent in parts. Which alert: Q33.
- Date: 2026-12-08.
- Place: the SimpleX group of the session, Q32, option B, with an alert.
- Shapes: U7, U19, R7, R8, section 3.3 of part 3
- Note: D9 stays: a long post to a channel with an older relay is refused. The core checks the relays where it sends to a channel and the contact where it sends to a contact (part 3, section 3.3), so the two decisions do not conflict. The alert: D50.

### D50 (Q33). The alert before sending
- Decision: before a long text goes to a contact whose app is older, the alert "Send as 3 messages?", "**alice** uses an older app version.", with Cancel and Send; Cancel keeps the composed message.
- Date: 2026-12-08.
- Place: the decision page, Q33, option A.
- Shapes: U19, R7, part 3 sections 3.3 and 4.9
- Note: the notice after sending, option B, is not built.

### D38 (Q26). The new texts
- Decision: the texts of Q26 option A: the alert "Long message not sent", "Relay <name> of this channel uses an older version.", with OK; the developer toggle "Send long messages in parts"; in the terminal app, " (part 1 of 5)" while parts are on their way, "[part 3 skipped]" in place of a lost part and " (edit skipped)" after a text whose edit was lost.
- Date: 2026-12-08.
- Place: the decision page, Q26, option A, with a note.
- Shapes: R9, R16, the terminal app
- Note: the note on Q26 also speaks of splitting automatically and of checking the recipient's version in direct chats and channels. What it asks for direct chats was asked of the owner in the session group as Q32: D48.

### D18. What older apps show
- Decision: older apps lose parts 2 to n. Part 1 contains a short text that older apps show and new clients remove, as the link in the text of a chat card.
- Date: 2026-12-06.
- Place: items 35386 and 35389.
- Shapes: R8; the text for older apps in part 1

### D22 (Q10). The text for older apps is true after an update
- Decision: the text that older apps show after part 1 does not promise that an update shows the rest, because the older app keeps part 1 after it is updated. The text: D32.
- Date: 2026-12-06.
- Place: item 36387.
- Shapes: R8
- Note: on 2026-12-07 the owner chose the text of D32 with option C of Q22, whose stated consequence was that an update does not show the rest.

### D32 (Q22). The text for older apps
- Decision: older apps show, after part 1, "... (long message, upgrade the app)" in small font. Edits for older apps: D34; the line after a code block: D35.
- Date: 2026-12-07.
- Place: the decision page, Q22, option C with a text of the owner in place of the text of the option.
- Shapes: R8; the text for older apps in section 6 of part 1
- Note: small font is the small-text markdown of the apps since 6.5.0 (part 1, section 6).

### D34 (Q24). No edits for older apps
- Decision: an edit sent as splices is not followed by an edit for older apps; older apps keep the beginning they show until an edit with the whole text. Sending long texts is on only with developer tools in the first release and on for everyone one version later, so older apps need nothing beyond the beginning of a long text.
- Date: 2026-12-07.
- Place: the decision page, Q24, option A, without D.
- Shapes: P4, R8, the order of work

### D35 (Q25). A code block is closed before the line for older apps
- Decision: when part 1 ends inside an open code block, the sender's core adds a line that closes the block before the line for older apps; new cores remove both. Apps 7.1 then draw the line small; apps before 7.1 show the closing line.
- Date: 2026-12-07.
- Place: the decision page, Q25, option A.
- Shapes: R8; the text for older apps in section 6 of part 1

### D7 (Q3). No file offer
- Decision: a text over 8 parts is refused by the core as today, with today's alerts.
- Date: 2026-12-05.
- Place: item 35366.
- Shapes: R7

## Features of a long message

### D13. Signing
- Decision: long messages are signed where messages are signed now. How parts are covered by the signature is a technical choice (part 1, "Signing").
- Date: 2026-12-06.
- Place: item 35386.
- Shapes: P6, R10
- Note: how a long message shows as signed: D49.

### D49. Signed when every received part is signed
- Decision: a long message shows as signed when every received part is signed, also while parts are on their way and after a part is lost. Each part and each edit is signed on its own and verified when it arrives; the digest of the whole text is removed.
- Date: 2026-12-08.
- Place: the decision page, a note on Q31.
- Shapes: R10, part 1 sections 7 and 8, part 3 sections 1.1, 1.2, 2.1, 4.4 to 4.6 and 6
- Note: it replaces the design of the agents, which part 1 stated and Q31 asked to confirm: a signed digest of the whole text, and nothing shown as signed until every part was received. The owner found that more complex, with bad side effects.

### D14. Partial edits
- Decision: for an edit of a long message, only the changes are sent, as D27 states.
- Date: 2026-12-06.
- Place: item 35386.
- Shapes: P6, R4

### D27. Edits are splices, or the whole text
- Decision: an edit of a long message is sent as a list of splices, applied in order; each splice states a position, what is removed and the text inserted. The sender's core makes the list compact with a diff; when it is not compact, the whole new text is sent.
- Date: 2026-12-06.
- Place: item 38999.
- Shapes: P6, R4, R11, section 7

### D28. A skipped edit is shown
- Decision: a recipient that misses an edit shows that an edit was skipped. The look: D31.
- Date: 2026-12-06.
- Place: item 38999.
- Shapes: R13, R23, section 7
- Note: the owner was unsure about numbering edits; part 1 proposes numbered versions (section 7), as the condition for showing a skipped edit.

### D31 (Q16). The mark of a lost edit
- Decision: a red pencil, without text, in the time line of the message; a tap on the message shows the alert "Edit skipped", "An edit of this message didn't arrive. Its text may be out of date."
- Date: 2026-12-07.
- Place: the decision page, Q16, option B, with the alert of option A.
- Shapes: R23

### D16. Attachments
- Decision: an attachment can be only in part 1, and it is not editable, as now.
- Date: 2026-12-06.
- Place: item 35386.
- Shapes: R18

### D8 (Q4). App changes
- Decision: replaced. The iOS notification extension is not changed, because it reads the head first (D11); "Read more" is built (D15); parts on their way are shown in the message itself (D20); a lost part is shown (D39); a lost edit is shown (D28, D31); the item's API field is the number of parts, the number received, the parts skipped and a skipped edit (D12, D24, D28).
- Date: 2026-12-05.
- Place: item 35366.
- Shapes: R13

### D20 (Q8). Incomplete is a state, not an error
- Decision: an incomplete item is shown from part 1. Parts on their way are a state, not an error, shown in the message itself; red is kept for errors. Parts may be received with other messages between them.
- Date: 2026-12-06.
- Place: item 36387.
- Shapes: P2, R13, R14, R21
- Note: the earlier decision that an item whose parts are never received stays incomplete is replaced by D24: a lost part is missing forever, and D39 shows it. A message of the same author between parts shows the parts not received as lost (D30).

### D29 (Q20). How parts on their way look
- Decision: while parts are on their way, dots follow the received text: animated while parts arrive; after 10 seconds without a part, the dots stay, still. A lost part: D39.
- Date: 2026-12-07; the look of a lost part replaced on 2026-12-08 by D39.
- Place: the decision page, Q20, option A.
- Shapes: R14

### D39 (Q29). A lost part: a warning icon
- Decision: a lost part is an edge case: the message shows a warning icon in its meta, and a tap on it shows an alert; the text of the message has no lines for lost parts. None of the options of Q29 is taken.
- Date: 2026-12-08.
- Place: the decision page, Q29, a note.
- Shapes: R13, R14, sections 7 and 8
- Note: it replaces the red line in place of a lost part of D29, and with it Q29, where the time of a folded message goes when such a line follows "Read more". The alert: D47.
- Note: on 2026-12-08, in a note on Q31, the owner found two icons in the meta too close to tap and the place of the warning bad; its place was asked in Q34. D52: the warning stays beside the time, and the expand icon moves to the top right corner.

### D47 (Q30). A lost part: the alert, and what copies get
- Decision: a tap on the warning icon of a lost part shows the alert "Message part lost", "A part of this message didn't arrive. The text has a gap where it was." Copy and Forward give the received text; Claude gets it with "(a part of this message was lost)" after it; bots get the received text and the numbers of the lost parts.
- Date: 2026-12-08.
- Place: the decision page, Q30, option A; the title "Message part lost" in the SimpleX group of the session, in place of "Part lost" of the option.
- Shapes: R14, R17, the alert and the plugin in part 3
- Note: copies no longer get "[part 3 skipped]", which D30 set before D39; the terminal app still shows it in place of a lost part (D38).

### D23 (Q11). Forwarding an incomplete message
- Decision: forwarding an incomplete message works as forwarding a message whose file is not received yet: an alert offers to wait until it is received or to forward now; "forward now" sends the received text. An incomplete message is not prohibited from forwarding, so that a message with a part that never arrives can still be forwarded.
- Date: 2026-12-06.
- Place: item 36387.
- Shapes: P2, R20

### D30 (Q21). When a part is shown as lost, and what copies get
- Decision: a part is shown as lost as soon as its author sends anything after it. Forwarding a message with a lost part asks "A part of 1 message(s) was lost. Forward the received text?" What Copy, Forward, Claude and bots get in place of a lost part: D47, as the text has no lines for lost parts (D39).
- Date: 2026-12-07; changed on 2026-12-08 by D39, which replaced "[part 3 skipped]" in place of a lost part.
- Place: the decision page, Q21, option A.
- Shapes: P5, R17, R20, R21, sections 6 and 7

### D9 (Q5). Scope of the core release
- Decision: channels and groups through relays are included, and a post is refused with the relay's name until every relay of the channel is updated; live messages are included, updated as edits; Claude's long answers come in a later plugin step. Signing: D13.
- Date: 2026-12-05.
- Place: item 35366.
- Shapes: R9, R11, R12

## Read more

### D15. Read more
- Decision: long messages are folded with "Read more", against abuse.
- Date: 2026-12-06.
- Place: item 35386.
- Shapes: P2, P7, R15, R24
- Note: D1 of the Read more plan records the same decision.

### D21 (Q9). Thresholds
- Decision: a message over 24 lines is folded to its first 16 lines; a line counts as 32 characters on phones and 80 on desktop. In the terminal layout, a message over 500 lines is folded to its first 400. Chat previews, quotes, the compose context and notifications use the first 1,000 characters of a message. A live message is folded while it is updated. The numbers are adjusted after a trial. These are the thresholds of Q9 option A; the viewer of that option is replaced by D33.
- Date: 2026-12-06.
- Place: item 36387.
- Shapes: P8, R15, R26, R27
- Note: D2 of the Read more plan records the same decision. Since D37 and D46, the app tells the core the numbers of the fold, the same for every layout, and the core folds; the terminal layout folds over 24 lines to 16, and its 500 and 400 lines are replaced (D46). The chat list and the compose context get the message as the chat has it, folded: they draw the same lines as before, and the 1,000 characters remain the limit of quotes and notifications (R27).

### D33. No viewer: Read more shows the message in place
- Decision: there is no viewer. A tap on "Read more" shows the whole message in place in the chat; D40 to D45 set its details. The dots that this plan showed in the viewer are shown in the message after "Read more" (D29).
- Date: 2026-12-07.
- Place: the decision page, a note on Q20.
- Shapes: R14, R25
- Note: the viewer came from the agents, not from the owner. Open question 4 of `plans/2026-10-13-message-read-more.md` (https://github.com/simplex-chat/simplex-chat/pull/7811) proposed a viewer screen in place of expansion in the item. Option A of Q9 of this plan, written by its author with the numbers of that question, opened a viewer with the whole message and Copy, and its wireframe drew the viewer; the owner approved Q9 for its thresholds (D21).
- Note: later on 2026-12-07, in item 40748, the owner considered a viewer as a second option beside the default of "Read more"; D43 decides it.

### D40 (Read more Q1). The control on a line of its own
- Decision: the control of the fold is drawn on a line of its own below the 16th line, in the style of links, as "Read more" after a profile description; the time is on that line.
- Date: 2026-12-07.
- Place: the decision page of the Read more plan, Q1, option A.
- Shapes: R15, R24
- Note: the control on that line is "Read more" (D44).

### D41. The fold extends in place
- Decision: the default control of a folded message shows the message in place in the chat, not on another screen.
- Date: 2026-12-07.
- Place: the decision page of the Read more plan, on Q2 and Q4; the SimpleX group of the session, item 40725.
- Shapes: P7, R25
- Note: the whole message is shown, and it is folded again when the chat is opened again (D44).

### D42 (Read more Q3). The mark of the cut
- Decision: the 16th line ends with "…" only when the cut falls inside a line. A long line wrapped over many lines counts as many lines, of 32 or 80 characters each, so a message of one such line is folded.
- Date: 2026-12-07.
- Place: the SimpleX group of the session, item 40725; Q3 of the Read more plan, option A.
- Shapes: R15, R24

### D43. A full-screen view as the second control
- Decision: a folded message can also be opened in a full-screen view, with the whole message and Copy, for large messages and Markdown. The view is opened by a control of its own, an icon, as the second option; it is never the default of the fold.
- Date: 2026-12-07.
- Place: the SimpleX group of the session, items 40725 and 40748.
- Shapes: P7, R28
- Note: the control is the expand icon, in the message's top right corner (D44, D52); on desktop the view is shown over the chat (D45). Copy is also in the message menu, as now.

### D44 (Read more Q5). "Read more", and an expand icon beside the time
- Decision: the fold line has "Read more", which shows the whole message in place. An expand icon beside the time opens the full-screen view; it is shown on folded messages and on messages extended in place. An extended message is folded again only when the chat is opened again. The icon is diagonal, the common expand symbol, not a vertical arrow.
- Date: 2026-12-07.
- Place: the decision page of the Read more plan, Q5, option B, with the note on the diagonal icon.
- Shapes: R15, R24, R25, R28
- Note: the icon is in the message's top right corner since D52.

### D45 (Read more Q6). The full-screen view over the chat on desktop
- Decision: on desktop, the full-screen view is shown over the chat, as a Markdown file is.
- Date: 2026-12-07.
- Place: the decision page of the Read more plan, Q6, option A.
- Shapes: R28

### D46. The app sets the numbers of the fold
- Decision: the app tells the core the numbers of the fold: over how many lines a message is folded, how many lines it shows, and the line width. The numbers change with the app, without a change of the core. The app sends the same numbers for every chat and every layout: 24 and 16 lines, and 32 characters on phones or 80 on desktop. The terminal layout folds as the classic one; it no longer loads messages of up to 500 lines whole.
- Date: 2026-12-08.
- Place: the SimpleX group of the session, on line 1 of Q31.
- Shapes: P8, R15, R24, R30, the API
- Note: it replaces the terminal layout's numbers of D21, 500 and 400 lines, and the core's choice of numbers by the layout of each chat.
- Note: silent messages have numbers of their own: D51.

### D51. Silent messages fold at lower limits
- Decision: a message sent without notification, silent, folds at lower line limits than other messages, which the app sends as numbers of their own, beside those of D46. Agents' messages in Claude Code sessions are sent silent.
- Date: 2026-12-12.
- Place: the SimpleX group of the session.
- Shapes: U21, R31, part 3 sections 1.4, 1.7, 2.7 and 4.8
- Note: it gives the feature of Claude Code's terminal, which shows an agent's message to the lead as one dim line that expands. The plugin already sends agents' messages silent, with priority -1 (`hub.ts:577` of master e76b323e2). The default numbers, over 8 lines to 4, come from the measured messages of the hub (part 1, R31).

### D52 (Q34). The expand icon at the top right, the warning beside the time
- Decision: the expand icon, which opens the full-screen view, is in the message's top right corner, in place of beside the time (D44, D7 of the Read more plan). The warning icon of a lost part is beside the time.
- Date: 2026-12-12.
- Place: the decision page: a note on Q34, the warning next to the time, and a later note in "Anything else".
- Shapes: R14, R15, R25, part 3 section 4.8 and the tests
- Note: the two icons are at the two ends of the message, each with a full touch area. The expand icon is on a line of its own above the text, so that it covers no text; a quote, an image or a link card above the text stays above it (part 3, section 4.8).

### D53 (Q31). The premises confirmed, but one
- Decision: the premises of Q31 are confirmed, except line 8, that the parts of a long message wait at the author for a member who connects later, so that a deleted message never comes back; that line is asked again as Q35.
- Date: 2026-12-12.
- Place: the decision page, Q31, option B with a note.
- Shapes: part 1 and part 3 as they stand; line 8: R21 and part 1, section 6, pending Q35
- Note: the confirmed lines: the app loads only the shown lines; item info folds; long lines and links count as several lines; after Read more the screen stays put; search finds text below the fold; full screen of a captioned image shows its text; a mention in any part notifies; silent messages fold over 8 lines to 4.

## Claude Code plugin

### D4. Long answers
- Decision: the same support for large messages is used for Claude's long answers.
- Date: 2026-11-11.
- Place: item 162, in a list of future features.
- Shapes: R12
- Note: not in this release (D19).
