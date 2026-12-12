# Code highlighting and diffs of Claude's edits: specification

Part 3, for the agents who implement the work. Written so far: R7, which waits for nothing (1-people.md, section 6). Highlighting waits for Q6 (D6), and the diffs for long messages (D12).

Paths: plugin `packages/simplex-chat-mcp/`.

## 6. Changes by module

### R7. Claude names the language of its code blocks

`src/session.ts`, `channelInstructions`: a third line in the paragraph on the posts of a turn and of `reply`:

```
The text of your turn is posted to the group as you write it.
`reply` sends them a file, or a message that quotes a message of the group.
In your answers, write the language name after the opening backticks of every fenced code block, for example ```haskell or ```sh; use ```text for program output, logs, file trees and anything that is not code.
```

The third line is the sentence of the measurement in 1-people.md, section 1: with it, Claude tagged 31 of 31 blocks.

The channel instructions reach Claude only through the session server of the Claude Code plugin, after the instructions of the tools (`startSession`). The instructions of `serve` are unchanged.

Docs:
- `REFERENCE.md`, "Prompts and answers": a line after the one on Claude's live text: Claude is asked, in the plugin's instructions, to write the language after the opening backticks of each code block, as ```` ```sh ```` or ```` ```haskell ````, and ```` ```text ```` for output and other text that is not code.
- `spec/api.md`, 4.5 Channel, the list of the channel instructions: the language of each code block, after the posts of a turn and of `reply`.
- `spec/architecture.md`, the row of `channelInstructions`: the line on code blocks.

## 7. Tests

| Rule | Test |
|---|---|
| R7 | `test/unit/session.test.ts`, "is a channel: …": the instructions contain the paragraph on the posts of a turn and of `reply` with its third line, the sentence above. |

## 8. Order of work

1. Pull request `mcp: Claude names the language of its code blocks`, branch `ep/plugin-code-tags` from master: the line, its test, REFERENCE.md and the spec. The reduced build runs `scripts/ci/scope-tests.sh mcp` for the change.
