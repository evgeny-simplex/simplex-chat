# Code highlighting in messages: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first.

Decided: code in messages is highlighted, in all three apps (D1). Only the colour of the code changes; the card is unchanged (R2).

## Q1. Code without a language tag, and inline code

Today: a fenced block and inline code are drawn in one colour, the text colour (`src/Simplex/Chat/Markdown.hs:407-415, 830-837`; Kotlin `views/chat/item/MarkdownBlocks.kt:134-137`, `model/ChatModel.kt:5518`; iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:659-661, 962-966`). The plugin posts Claude's answers as Claude wrote them (`packages/simplex-chat-mcp/src/hub.ts:1871-1873`).

In five Claude Code sessions on the owner's agent machine, 477 of 684 fenced blocks (70%) have no tag. In a sample of 40 of them: 17 shell commands, 3 other code, 20 output or plain text. The 207 tagged blocks are mostly code that Claude writes, as `haskell`, `ts` or `json` ([1-05](images/1-05-languages.svg)). Inline code spans: about 33,000.

| Option | What people get |
|---|---|
| A. Only tagged blocks are coloured. Untagged blocks and inline code are drawn as today. Mockup [1-02](images/1-02-untagged.svg), row A. | Output and plain text are never coloured as code. Commands in untagged blocks are drawn in one colour. |
| B. As A, and the plugin asks Claude to tag every block, with `text` for output. Mockup [1-02](images/1-02-untagged.svg), row B. | In session groups, commands are coloured too, and output stays one colour. One sentence is added to the plugin's instructions for Claude; Claude can still omit a tag. Other senders: as A. |
| C. The apps guess the language of an untagged block. Mockup [1-02](images/1-02-untagged.svg), row C. | Untagged commands are coloured. Output and plain text are sometimes coloured as code, as numbers and words in the mockup. A guesser is added to the code. |

Recommendation: A. Most code that Claude writes is tagged, and colours add little to a one-line command.

## Q2. The colours

Today: one colour. Each option colours these classes of tokens: comments, keywords, types, strings, numbers, and in a `diff` block its added, removed and header lines; option D only some of them. Options A, B and D have one set of colours for light themes and one for dark themes (R4).

The lowest contrast of a class on the eight default card colours (light, dark, SimpleX and black themes, sent and received), against 4.5:1 for normal text:

| Option | What people get | Lowest contrast |
|---|---|---|
| A. GitHub's colours: its code colours, and its green and red of added and removed lines. Mockups [1-03](images/1-03-colours-light.svg) and [1-04](images/1-04-colours-dark.svg), panel A; iOS [1-07](images/1-07-ios.svg). | The colours of code on GitHub, where the owner reviews code. Strings are dark blue in light themes, close to black. | 3.4:1, removed lines on dark cards; comments 3.7:1, dimmer by design |
| B. The colours of the SimpleX website's code (Prism, `website/src/css/prism-light.min.css` and `prism-dark.min.css`): its light theme and its dark "Tomorrow" theme. Panel B. | The look of the website's docs. Strings and added lines are light green in light themes; added lines are dark green in dark themes. | 2.2:1, added lines on dark cards; strings 2.9:1 on light cards |
| C. The colours of SimpleX coloured text, as `!1 red!`, `!2 green!`, `!3 blue!` (Kotlin `model/ChatModel.kt:5743-5752`): the same in light and dark themes on Android and desktop. Panel C. | The app's own colours. Strings, numbers and added lines are hard to read on light cards. | 1.4:1, numbers on light cards |
| D. GitHub's colours for comments and diff lines only; the rest of the code in the text colour. Panel D. | A quieter card: comments are dimmed, diffs are readable, and code is otherwise as today. | 3.4:1, as A |

Recommendation: A.

## Q3. The languages

Today: the language is parsed and unused (`src/Simplex/Chat/Markdown.hs:830-837`; Kotlin `model/ChatModel.kt:5619`; iOS `Shared/Views/Chat/ChatItem/MsgContentView.swift:962`).

Of the 684 fenced blocks, 207 have a tag; the tags by count: [1-05](images/1-05-languages.svg).

| Option | What people get |
|---|---|
| A. 8 languages: shell, Haskell, TypeScript and JavaScript, JSON, diff, Swift, Kotlin, YAML: the languages of SimpleX's own code, and diff. | 193 of the 207 tagged blocks are coloured. Code in other languages is drawn in one colour until its language is added. |
| B. A, and 12 common languages: Python, Go, Rust, Java, C, C++, C#, PHP, Ruby, SQL, HTML, CSS. | 201 of 207 here, and code in the common languages that people send each other. With each language, its keywords and its comment and string rules are added to the maintained code. |
| C. A library of about 190 languages. In the core, `skylighting` 0.16: 195 syntax modules, 1.7 MB of compressed source; it requires GHC 9.6, and CI also builds the core with GHC 8.10.7 (`.github/workflows/build.yml:948`), so an older version is needed. | Nearly every tag is coloured. The core of every app is larger by the library; its size is measured before it is chosen. |

Recommendation: A. A language is added when it is asked for.

## Q4. Where the tokens are found

Today: the core parses the fence and its language (`src/Simplex/Chat/Markdown.hs:674-683, 830-837`); the apps draw the card.

| Option | What people get |
|---|---|
| A. The core finds the tokens of each code line where it parses the message today, and the apps colour each class by the theme. Mockup [1-06](images/1-06-where.svg), left. | The same colours and languages on iOS, Android and desktop. A language is added once. The apps receive more segments for messages with code. |
| B. Each app finds the tokens: a Kotlin tokenizer for Android and desktop, a Swift tokenizer for iOS. Mockup [1-06](images/1-06-where.svg), right. | Two tokenizers, which can differ in languages and colours. The Kotlin library `highlights` 1.0.0 has 17 languages, without Haskell, JSON, YAML and diff; iOS needs another library or its own code. The core is unchanged. |

Recommendation: A.
