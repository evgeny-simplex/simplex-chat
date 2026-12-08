# Long texts as one message: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered, in [2-decisions.md](2-decisions.md): Q1 to Q11; Q20, which grouped Q12, Q15 and Q19 (D29); Q21, which grouped Q14 and Q17 (D30); Q16 (D31); Q22 (D32); Q24 (D34); Q25 (D35). Open: Q26, found while part 3 was written.

## Q26. The alert when a channel relay is older

Today: a text over one message is refused with "Message is too large!" on Android and desktop (`model/SimpleXAPI.kt:1284-1294`) and "Error sending message" on iOS (`Shared/Model/SimpleXAPI.swift:587-601`). A relay of an older version does not forward events of an unknown type (`Library/Subscriber.hs:1142`), so it would forward the head of a long post and drop its parts.

Decided: a long post is refused while a relay of the channel is older, with the relay's name (R9, D9). The text of the alert is not decided.

| Option | What people get |
|---|---|
| A. An alert "Long message not sent", "Relay <name> of this channel uses an older version.", with "OK". Mockup [1-09](images/1-09-relay-alert.svg). | The owner sees why, and which relay. |
| B. Today's alert for a long text, "Message is too large!". | No new text; the owner does not learn that the relay is the cause. |

Recommendation: A.
