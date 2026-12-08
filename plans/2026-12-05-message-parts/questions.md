# Long messages: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered, in [2-decisions.md](2-decisions.md): Q1 to Q11; Q20, which grouped Q12, Q15 and Q19 (D29); Q21, which grouped Q14 and Q17 (D30); Q16 (D31); Q22 (D32); Q24 (D34); Q25 (D35); Q26 (D38); Q29 (D39). Q27, the confirmation of part 1 and the types, is asked again as Q31, the premises of each change. Open: Q30, which D39 leaves open, Q31, and Q32, asked of the owner in the session group.

The questions of the Read more plan (D36) keep their numbers, named "Read more Q1" and so on. Answered: its Q1 (D40), Q3 (D42), Q5 (D44) and Q6 (D45). Its Q8, the confirmation of its part 1 and types, got a note and no answer: the note is recorded as D37, and the changes it asked to confirm are asked again in Q31. Its Q2 was replaced by its Q6, and its Q4 by its Q5. Withdrawn: its Q7, as tablets run the phone apps and use their line of 32 characters, and its Q9, as D6 of `plans/2026-12-06-ui-jump-live-bell/2-decisions.md` decides it.

## Q30. A lost part: the alert, and what copies and Claude get

Today: a message whose signature is missing shows a red mark in its meta, and a tap shows an alert (Kotlin `views/chat/item/CIMetaView.kt:137-140`, `views/chat/item/ChatItemView.kt:136-144`). A lost edit is shown by a red pencil in the meta and the alert "Edit skipped" (D31).

Decided: a lost part is shown by a warning icon in the message's meta, and a tap on the icon shows an alert, with a touch area as the expand icon's; the text has no lines for lost parts (D39). Forwarding a message with a lost part asks "A part of 1 message(s) was lost. Forward the received text?" (D30). Not decided: the alert's text, and what Copy, Forward, Claude and bots get in place of the lost part, which D30 set as "[part 3 skipped]" before D39.

| Option | What people get |
|---|---|
| A. The alert "Part lost", "A part of this message didn't arrive. The text has a gap where it was."; Copy and Forward get the received text; Claude gets it with a note after it, "(a part of this message was lost)"; bots get the received text and the numbers of the lost parts. | The text is the same everywhere; Claude knows the text is incomplete. |
| B. The same alert; Copy, Forward, Claude and bots get "[part 3 skipped]" in place of the lost part, as D30 set before. | Copies show where the gap is; the copied text differs from the text shown. |

Recommendation: A.

![A lost part](images/1-20-part-lost.svg)

## Q31. The premises of the changes since part 1 was approved

Q27 of this plan and Q8 of the Read more plan, the lists of these changes, are asked again as their premises: what changes for people, and why, one line each, grouped.

1. The app gets only the part of a long message that the chat shows: in the classic layout, about one screen; in the terminal layout of Claude Code sessions, a message of up to 500 lines whole and the first 400 lines of a longer one. Read more, full screen, Copy, Share and Edit load the whole message. So in the classic layout a chat no longer loads up to 120 KB for each long message; in the terminal layout, a log of long code lines can still load whole (D37; R15, R24, R30).
2. Item info shows each version of a long message folded, with Read more, for the same reason (D37; R29).
3. Lines are counted as drawn: a link as its text, and a line of code or a table row as one line. New: a line of code or a table row longer than 4 lines of the screen counts as several, because otherwise a message of a few very long code lines would not be folded and would load whole (R15).
4. After "Read more", what is on the screen stays where it is and the rest appears below it; on iOS, "Read more" in a message that failed to send also shows its error alert, as a link in it does now (R25; section 3).
5. Search also finds text below the fold, which shows after "Read more"; a drag selection of a folded message on desktop copies what is shown, and Copy in its menu copies all of it (section 3).
6. The full-screen view of an image, video, file or link with a long caption shows only the caption's text, not the image or video (section 3).
7. A lost part shows a warning icon beside the time; a tap on the icon explains it; the text has no line for it (D39; R14).
8. Until all its parts arrive, nothing in a long message is shown as signed: no verified mark, and a payment address marked "not signed", so a partial text never passes for the signed one (R10).
9. A mention in any part of a long message notifies, as in a short message (R3).
10. When two members connect after an admin relayed a long message between them, its parts also come directly, so it completes, unless they arrive before its beginning; a message that was deleted or removed never comes back (R21; part 1, section 6).

| Option | What follows |
|---|---|
| A. Confirm these premises. | The types of the core and both apps are shown, then the code: one pull request, sending behind the developer toggle. |
| B. Change them, with a note on which and how. | The plan is changed and shown again before the types. |

Recommendation: A.

## Q32. A long message to a contact whose app is older

Asked of the owner in the session group on 2026-12-08, about the note on Q26 on checking the recipient's version in direct chats; not on the page. Pending; until it is answered, D6 applies to direct chats (option C).

Today: the core refuses a text over one message; with parts, D6 sends them to every recipient, and an older app shows part 1 and the small line (R8).

| Option | What people get |
|---|---|
| A. Refused, with the alert "Long message not sent", "<name> uses an older version.", OK, as for an older relay of a channel. | The sender knows why; the contact never gets a cut message. |
| B. Sent as several ordinary messages. | The contact gets the whole text, in pieces. |
| C. As today: the head and the parts; the contact sees part 1 and "... (long message, upgrade the app)". | No new behaviour; the contact sees the beginning. |

Each answer fills one branch point of the sender's core (part 3, section 3.3).
