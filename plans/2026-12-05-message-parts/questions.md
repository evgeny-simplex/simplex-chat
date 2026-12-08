# Long messages: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered, in [2-decisions.md](2-decisions.md): Q1 to Q11; Q20, which grouped Q12, Q15 and Q19 (D29); Q21, which grouped Q14 and Q17 (D30); Q16 (D31); Q22 (D32); Q24 (D34); Q25 (D35); Q26 (D38); Q29 (D39). Q27, the confirmation of part 1 and the types, is asked again on the page as the premises of each change. Open: Q30, which D39 leaves open.

The questions of the Read more plan (D36) keep their numbers, named "Read more Q1" and so on. Answered: its Q1 (D40), Q3 (D42), Q5 (D44), Q6 (D45), and Q8, the confirmation of its part 1 and types, by the note that D37 records. Its Q2 was replaced by its Q6, and its Q4 by its Q5. Withdrawn: its Q7, as tablets run the phone apps and use their line of 32 characters, and its Q9, as D6 of `plans/2026-12-06-ui-jump-live-bell/2-decisions.md` decides it.

## Q30. A lost part: the alert, and what copies and Claude get

Today: a message whose signature is missing shows a red mark in its meta, and a tap shows an alert (Kotlin `views/chat/item/CIMetaView.kt:137-140`, `views/chat/item/ChatItemView.kt:136-144`). A lost edit is shown by a red pencil in the meta and the alert "Edit skipped" (D31).

Decided: a lost part is shown by a warning icon in the message's meta, and a tap on it shows an alert; the text has no lines for lost parts (D39). Forwarding a message with a lost part asks "A part of 1 message(s) was lost. Forward the received text?" (D30). Not decided: the alert's text, and what Copy, Forward, Claude and bots get in place of the lost part, which D30 set as "[part 3 skipped]" before D39.

| Option | What people get |
|---|---|
| A. The alert "Part lost", "A part of this message didn't arrive. The text has a gap where it was."; Copy and Forward get the received text; Claude gets it with a note after it, "(a part of this message was lost)"; bots get the received text and the numbers of the lost parts. | The text is the same everywhere; Claude knows the text is incomplete. |
| B. The same alert; Copy, Forward, Claude and bots get "[part 3 skipped]" in place of the lost part, as D30 set before. | Copies show where the gap is; the copied text differs from the text shown. |

Recommendation: A.
