# Long texts as one message: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered, in [2-decisions.md](2-decisions.md): Q1 to Q11; Q20, which grouped Q12, Q15 and Q19 (D29); Q21, which grouped Q14 and Q17 (D30); Q16 (D31); the text of Q22 (D32). Open: the edits for older apps of Q22.

## Q22. Edits for older apps

Today: an older app does not show a message of an unknown type (`Library/Subscriber.hs:617, 1142`), so it cannot apply an edit sent as splices. It applies an ordinary edit, which contains the whole text (`Library/Subscriber.hs:2127-2128, 2376-2382`).

Decided: older apps show part 1 and "... (long message, upgrade the app)" in small font (D32). An edit of a text of more than one part is sent as splices, or as the whole text when the splices do not fit in one message or are longer than the new text (D27). After an edit sent as splices, older apps keep showing the beginning as it was.

| Option | What people get |
|---|---|
| Without D. Older apps keep the old beginning until an edit with the whole text. | No extra messages. In older apps, the beginning of an edited long message can be out of date. |
| D. After each edit sent as splices, the sender also sends an ordinary edit of the beginning, which older apps apply and new apps ignore. | Older apps show the current beginning. Each such edit costs one more message of up to 15 KB, to every recipient. |

Recommendation: without D.
