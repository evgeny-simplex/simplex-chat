# Long texts as one message: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered, in [2-decisions.md](2-decisions.md): Q1 to Q11; Q20, which grouped Q12, Q15 and Q19 (D29); Q21, which grouped Q14 and Q17 (D30); Q16 (D31); Q22 (D32); Q24 (D34); Q25 (D35). Open: Q26, found while part 3 was written and reviewed; Q29, found in the review of the Read more plan.

## Q26. The new texts

Today:
- A text over one message is refused with "Message is too large!" on Android and desktop (`model/SimpleXAPI.kt:1284-1294`) and "Error sending message" on iOS (`Shared/Model/SimpleXAPI.swift:587-601`). A relay of an older version does not forward events of an unknown type (`Library/Subscriber.hs:1142`), so it would forward the head of a long post and drop its parts.
- "Developer options" lists toggles such as "Show internal errors" and "Confirm database upgrades" (Kotlin `views/usersettings/DeveloperView.kt:42-64`, iOS `Shared/Views/UserSettings/DeveloperView.swift:56-70`).
- The terminal app shows a message's text with marks after it, such as " (signed)" (`View.hs:410-417`), and does not show the updates of a live message until it is sent (`View.hs:875`).

Decided: a long post, or an edit of one, is refused while a relay of the channel is older, with the relay's name (R9, D9); sending in parts is turned on with developer tools and a further toggle (D5, D19); the terminal app shows long messages (R16). The texts are not decided.

The new texts:
- The alert when a relay is older, in both apps: title "Long message not sent", text "Relay <name> of this channel uses an older version.", button "OK"; with several relays, their names, separated by commas. Mockup [1-09](images/1-09-relay-alert.svg).
- The toggle in "Developer options", in both apps: "Send long messages in parts". Mockup [1-11](images/1-11-new-texts.svg).
- The terminal app: a message whose parts are on their way is shown with " (part 1 of 5)" after its text, and shown again whole when no part is on its way; a lost part is "[part 3 skipped]" in its place; a message whose edit was lost ends with " (edit skipped)". Mockup [1-11](images/1-11-new-texts.svg).

| Option | What people get |
|---|---|
| A. The texts above. | The owner sees why a post is refused, and which relay; testers find the toggle by its effect; terminal users see what is incomplete. |
| B. The texts above, with today's alert for a long text, "Message is too large!", in place of the relay alert. | One new text fewer; the owner does not learn that the relay is the cause. |

Recommendation: A.

## Q29. The time of a folded message with a lost part

Today: the time of a message is drawn at the bottom of its bubble, at the end of its last line, where the text reserves room for it (Kotlin `views/chat/item/TextItemView.kt:221, 228`, iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:225-231`).

Decided: the Read more plan draws "Read more" on a line of its own below line 16, with the time on that line (its D3); this plan shows the dots and the signs of lost parts after "Read more" in a folded message (D29), each sign on a line of its own (R14). With dots only, both are on the "Read more" line with the time. With a lost part after the fold, the two decisions place the time differently.

| Option | What people get |
|---|---|
| A. The time on the last line: after the signs, with the expand icon, as for every message today. Mockup [1-12](images/1-12-folded-time.svg), A. | The time stays at the bottom of the bubble; it is on the "Read more" line except when a lost part follows the fold. |
| B. The time on the "Read more" line, the signs below it. Mockup [1-12](images/1-12-folded-time.svg), B. | Both decisions as written; the time is not at the bottom of the bubble, a new place for it. |
| C. The signs before "Read more", which stays the last line, with the time. Mockup [1-12](images/1-12-folded-time.svg), C. | The Read more plan as written; a lost part looks as if it were at the cut, and D29's order changes. |

Recommendation: A.
