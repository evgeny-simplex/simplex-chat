# Code highlighting in messages

Part 1 of the plan, for people. Decisions: [2-decisions.md](2-decisions.md). Open questions: [questions.md](questions.md).

A rule with a question in its source is a proposal until that question is answered: it states the recommended option.

Paths: Kotlin `apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/`, iOS `apps/ios/`, core `src/Simplex/Chat/`.

## 1. Problem

In a Claude Code session group, code in Claude's answers is drawn in one colour on a grey card. Comments, keywords, strings and numbers are drawn alike, unlike in an editor or on GitHub. The owner asked for syntax highlighting (D1).

![Today and after](images/1-01-today-after.svg)

| What | Today | Code |
|---|---|---|
| A fenced block | The core parses ```` ``` ```` and `~~~` fences. The language is the first word after the opening fence. Code lines are not parsed for other markdown. | [Markdown.hs:88](../../src/Simplex/Chat/Markdown.hs#L88), [:98](../../src/Simplex/Chat/Markdown.hs#L98), [:251](../../src/Simplex/Chat/Markdown.hs#L251), [:674-683](../../src/Simplex/Chat/Markdown.hs#L674-L683), [:830-837](../../src/Simplex/Chat/Markdown.hs#L830-L837) |
| The language in the apps | Decoded with the block, unused by the views | Kotlin [model/ChatModel.kt:5619](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/model/ChatModel.kt#L5619); iOS [MsgContentView.swift:962](../../apps/ios/Shared/Views/Chat/ChatItem/MsgContentView.swift#L962) |
| The code card, Android and desktop | Monospace at 0.875 of the text size, unwrapped, scrolled sideways; padding 12 × 8; corners 12 × the roundness setting; a copy button on hover or tap; the card in the quote colour of a sent or received message | [views/chat/item/MarkdownBlocks.kt:71](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/MarkdownBlocks.kt#L71), [:134-137](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/MarkdownBlocks.kt#L134-L137), [:233-272](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/MarkdownBlocks.kt#L233-L272), [views/chat/item/FramedItemView.kt:528-529](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/FramedItemView.kt#L528-L529) |
| The code card, iOS | SF Mono at 0.875 of the text size; the same card; in the terminal layout as wide as the code | [MsgContentView.swift:962-966](../../apps/ios/Shared/Views/Chat/ChatItem/MsgContentView.swift#L962-L966), [:1123-1125](../../apps/ios/Shared/Views/Chat/ChatItem/MsgContentView.swift#L1123-L1125), [:1135-1170](../../apps/ios/Shared/Views/Chat/ChatItem/MsgContentView.swift#L1135-L1170), [FramedItemView.swift:439-440](../../apps/ios/Shared/Views/Chat/ChatItem/FramedItemView.swift#L439-L440) |
| Card colours of received messages | Light `#ececee`, dark `#373739`, SimpleX `#36394a`, black `#29292b`; user themes and wallpapers have their own | [ui/theme/Theme.kt:683-758](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/ui/theme/Theme.kt#L683-L758), [views/helpers/ChatWallpaper.kt:44-239](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/helpers/ChatWallpaper.kt#L44-L239) |
| Inline code, `like this` | Monospace at the text size, in the text colour, without a background | [Markdown.hs:407-415](../../src/Simplex/Chat/Markdown.hs#L407-L415); Kotlin [model/ChatModel.kt:5518](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/model/ChatModel.kt#L5518); iOS [MsgContentView.swift:659-661](../../apps/ios/Shared/Views/Chat/ChatItem/MsgContentView.swift#L659-L661) |
| The same card elsewhere | Message versions in item info, the profile description, the welcome message | Kotlin [views/chat/ChatItemInfoView.kt:67-68](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatItemInfoView.kt#L67-L68), [views/chat/item/TextItemView.kt:75-96](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt#L75-L96), [views/chat/group/WelcomeMessageView.kt:158](../../apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/group/WelcomeMessageView.kt#L158); iOS [ChatItemInfoView.swift:334](../../apps/ios/Shared/Views/Chat/ChatItemInfoView.swift#L334), [MsgContentView.swift:472](../../apps/ios/Shared/Views/Chat/ChatItem/MsgContentView.swift#L472), [GroupWelcomeView.swift:63](../../apps/ios/Shared/Views/Chat/Group/GroupWelcomeView.swift#L63) |
| Session groups | Created in the terminal layout; Claude's answers are posted as Claude wrote them | [hub.ts:1739](../../packages/simplex-chat-mcp/src/hub.ts#L1739), [:1148-1156](../../packages/simplex-chat-mcp/src/hub.ts#L1148-L1156), [:1871-1873](../../packages/simplex-chat-mcp/src/hub.ts#L1871-L1873) |
| Libraries | The Kotlin app's Markdown renderer draws Markdown files, and the iOS app's Ink parses operator conditions. A highlighter is new code or a new dependency in every option of Q3. | [common/build.gradle.kts:79-81](../../apps/multiplatform/common/build.gradle.kts#L79-L81), [SimpleX.xcodeproj/project.pbxproj:1605-1611](../../apps/ios/SimpleX.xcodeproj/project.pbxproj#L1605-L1611) |

Real use, from the transcripts of five Claude Code sessions on the owner's agent machine: 684 fenced blocks in Claude's answers, 477 of them (70%) without a tag, and about 33,000 inline code spans. The tags by count: [1-05](images/1-05-languages.svg).

## 2. User stories

| | Who, when | Outcome |
|---|---|---|
| U1 | The owner, reading Claude's answers in a session group, on desktop, Android or iOS, in a light or dark theme | Sees the structure of tagged code at a glance: comments, keywords, types, strings and numbers in their own colours |
| U2 | The owner, when Claude shows a change as a `diff` block | Sees added and removed lines in their own colours |
| U3 | Anyone who sends or receives tagged code in any chat | Sees it in the same colours, in both layouts, in sent and received messages |

## 3. Product surface

| Where | Today | After |
|---|---|---|
| A code block with a language tag, in a message, in the classic and terminal layouts | One colour | Its tokens in colours (R1; colours: D2; languages: Q3) |
| A code block without a tag | One colour | As today (R5; Q1) |
| Inline code | Monospace, one colour | As today (R5; Q1) |
| Message versions in item info, the profile description, the welcome message | The same card as in messages | The same as in messages (R3) |
| The card: its colour, corners, padding, font, size, sideways scroll and copy button | As in section 1 | Unchanged (R2) |
| The chat list, quotes, the compose box, notifications | Plain text | Unchanged |

On iOS, in GitHub's colours (D2):

![iOS](images/1-07-ios.svg)

The colour options of D2 are drawn in [1-03](images/1-03-colours-light.svg) and [1-04](images/1-04-colours-dark.svg); untagged code in [1-02](images/1-02-untagged.svg).

## 4. Flows

```mermaid
flowchart LR
  T["Message text"] --> F{"A fenced block?"}
  F -->|"no"| P["Drawn as today"]
  F -->|"yes"| L{"Its tag names a highlighted language? (Q3)"}
  L -->|"no tag (Q1), or another language"| C["Card in one colour, as today"]
  L -->|"yes"| H["Card with its tokens in colours of the light or dark theme (D2)"]
```

A live answer is parsed again on each update, as today; an open block is code to the end of the text received ([plans/2026-10-13-block-markdown.md:178](../2026-10-13-block-markdown.md#L178)). So colours are added as the text is received.

## 5. Principles and rules

| Rule | Stories | Source |
|---|---|---|
| R1. A fenced block whose tag names a highlighted language is drawn with its tokens in colours: comments, keywords, types, strings and numbers; in a `diff` block, its added, removed and header lines. | U1, U2, U3 | D1; classes and colours: D2; languages: Q3 |
| R2. Only the colour of the code changes. The card's colour, corners, padding, font, size, sideways scroll and copy button are unchanged; Copy copies the text without colours. | U1, U3 | D1 |
| R3. The code card is highlighted wherever it is drawn: messages in both layouts, sent and received, message versions in item info, the profile description and the welcome message. | U3 | D1; the card is drawn there by the same view (section 1) |
| R4. The colours depend on whether the theme is light or dark, so they are the same on every card colour of that kind, the user's own theme colours included. | U1, U3 | D2 |
| R5. A block without a tag, a block in a language that is not highlighted, and inline code are drawn as today. | U1 | Q1, Q3 |
| R6. The same rules on iOS, Android and desktop. | U1, U3 | D1 |

## 6. System design (Q3 A, recommended)

```mermaid
flowchart LR
  M["Message text"] --> P["Core: markdown parser<br/>fence and language, as today<br/>new: the token class of each code segment"]
  P -->|"formatted text and blocks, in the item's JSON"| K["Android and desktop<br/>colour of each class by the theme"]
  P -->|"formatted text and blocks, in the item's JSON"| I["iOS<br/>colour of each class by the theme"]
```

The message protocol is unchanged: the tokens are found from the text where the text is parsed today. The four options of Q3, with sizes: [1-06](images/1-06-build-options.svg).

## 7. Core types (Q3 A, recommended)

The classes of tokens, sent from the core to the apps, beside `BlockToken` in `src/Simplex/Chat/Markdown.hs`:

```haskell
data CodeToken
  = Comment
  | Keyword
  | TypeName
  | StringLiteral
  | NumberLiteral
  | AddedLine
  | RemovedLine
  | HunkHeader
```

How a code segment of the formatted text is marked with its class is decided in part 3.
