# Long texts as one message: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Answered, in [2-decisions.md](2-decisions.md): Q1 to Q11; Q20, which grouped Q12, Q15 and Q19 (D29); Q21, which grouped Q14 and Q17 (D30); Q16 (D31); Q22, the text for older apps (D32). Open: Q24, the edits for older apps, which was the open part of Q22; Q25, the text for older apps after a code block.

## Q24. Edits for older apps

Today: an older app does not show a message of an unknown type (`Library/Subscriber.hs:617, 1142`), so it cannot apply an edit sent as splices. It applies an ordinary edit, which contains the whole text (`Library/Subscriber.hs:2127-2128, 2376-2382`).

Decided: older apps show part 1 and "... (long message, upgrade the app)" in small font (D32). An edit of a text of more than one part is sent as splices, or as the whole text when the splices do not fit in one message or are longer than the new text (D27). After an edit sent as splices, older apps keep showing the beginning as it was.

| Option | What people get |
|---|---|
| Without D. Older apps keep the old beginning until an edit with the whole text. | No extra messages. In older apps, the beginning of an edited long message can be out of date. |
| D. After each edit sent as splices, the sender also sends an ordinary edit of the beginning, which older apps apply and new apps ignore. | Older apps show the current beginning. Each such edit costs one more message of up to 15 KB, to every recipient. |

Recommendation: without D.

## Q25. The text for older apps after a code block

Today: apps from 7.1 draw block markdown, and a code block that is not closed runs to the end of the text (`Markdown.hs:674-683`), so a line inside it is drawn as code, with its marks. Apps 6.5 to 7.0 parse each line on its own, so they draw the line small whatever part 1 contains (part 1, section 6).

Decided: the head's text is part 1, a newline and the line "... (long message, upgrade the app)" in small-text markdown, and new cores remove the line (D18, D32). A log pasted in a code block and longer than part 1 makes part 1 end inside the block.

| Option | What people get |
|---|---|
| A. When part 1 ends inside an open code block, the sender's core adds a line that closes the block before the small line, and new cores remove it together with the small line. | Apps 7.1 draw the line small and grey. Apps before 7.1 show an extra `` ``` `` line before it. |
| B. As now. Mockup [1-04](images/1-04-older-app.svg), column 2. | In apps 7.1, the line after a long log in a code block is shown as code, with its marks. |

Recommendation: A.
