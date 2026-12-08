# Long messages: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered, in [2-decisions.md](2-decisions.md): Q1 to Q11; Q20, which grouped Q12, Q15 and Q19 (D29); Q21, which grouped Q14 and Q17 (D30); Q16 (D31); Q22 (D32); Q24 (D34); Q25 (D35); Q26 (D38); Q29 (D39); Q30 (D47); Q32, asked in the session group (D48). Q27, the confirmation of part 1 and the types, is asked again as Q31, the premises of each change. Open: Q31 and Q33.

The questions of the Read more plan (D36) keep their numbers, named "Read more Q1" and so on. Answered: its Q1 (D40), Q3 (D42), Q5 (D44) and Q6 (D45). Its Q8, the confirmation of its part 1 and types, got a note and no answer: the note is recorded as D37, and the changes it asked to confirm are asked again in Q31. Its Q2 was replaced by its Q6, and its Q4 by its Q5. Withdrawn: its Q7, as tablets run the phone apps and use their line of 32 characters, and its Q9, as D6 of `plans/2026-12-06-ui-jump-live-bell/2-decisions.md` decides it.

## Q31. The premises of the changes since part 1 was approved

Q27 of this plan and Q8 of the Read more plan, the lists of these changes, are asked again as their premises: what changes for people, and why, one line each, grouped.

1. In every layout, the app gets only the part of a long message that the chat shows, at most its first 16 lines, and loads the whole message for Read more, full screen, Copy, Share and Edit, so a chat no longer loads up to 120 KB for each long message (D37, D46; R15, R24, R30).
2. Item info shows each version of a long message folded, with Read more, for the same reason (D37; R29).
3. Lines are counted as drawn: a link as its text, and a line of code or a table row as one line. New: a line of code or a table row longer than 4 lines of the screen counts as several, and a message whose text with its link addresses is longer than 24 such lines is folded too, because otherwise a message of a few very long lines or link addresses would not be folded and would load whole (R15).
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

## Q33. The alert for a long text to a contact whose app is older

Today: a text over one message is refused; Android and desktop show "Message is too large!", iOS "Error sending message" (part 1, section 1). Decided: to a contact whose app is older, a long text is sent as several ordinary messages, with an alert (D48). The alerts follow today's alerts: AlertManager in Android and desktop, with the name in bold, and the system alert in iOS, which has no bold.

| Option | What people get |
|---|---|
| A. Before sending: "Send as 3 messages?", "**alice** uses an older app version.", with Cancel and Send; Cancel keeps the text in the compose box. | The sender decides before the contact gets several messages. |
| B. After sending: "Sent as 3 messages", "**alice** uses an older app version.", with OK. | The text is sent at once; the sender learns of the split afterwards. |

Recommendation: A.

![The alert for a contact whose app is older](images/1-21-older-contact.svg)
