# A2A over SimpleX: decisions

The owner's decisions, each with its date and place.

## Scope

### D1. A2A over SimpleX
- Decision: agents talk to agents over SimpleX by A2A; whether over SMP or in chats is to be confirmed (Q2). It is an item of the roadmap of the cc program, the command and control product.
- Date: 2026-12-06
- Place: the SimpleX group of the cc Claude Code session, the message that added six items to the roadmap (item 36894, 11:53 UTC); `programs/evgeny/cc/README.md` in product-work.
- Shapes: section 1; Q2

## The binding

### D2. The SimpleX side specified first, with A2A's own messages
- Decision: A2A over SimpleX is specified on the SimpleX side before it is built. The specification is revision 2 of `docs/protocol/agent-protocols.md`: A2A's JSON-RPC messages are carried unchanged, after `/_call a2a` in a chat and as the request in the Service RPC envelope.
- Date: 2026-10-21 and 2026-10-22
- Place: the terminal conversation of the cc Claude Code session, 2026-10-21, 12:04 UTC; revision 2, merged by the owner in #7793 on 2026-10-22.
- Shapes: R1

### D3. Service RPC for one-shot tasks
- Decision: A2A is served over Service RPC too: a new task without a context is sent as one request, with one response; every other request is sent in a conversation.
- Date: 2026-10-21
- Place: the terminal conversation of the cc Claude Code session, 12:49 UTC, the answer to the lead's proposal of Service RPC for `SendMessage` without `contextId` and `taskId`; [agent-protocols.md:500-507](../../docs/protocol/agent-protocols.md?plain=1#L500-L507).
- Shapes: R2; D1 asks to confirm the transport, in Q2

### D4. Every reply received, with its sender
- Decision: several replies can follow a command, from one participant or from several in a group; the caller's agent receives all of them, each with its sender. This holds for every protocol, A2A included.
- Date: 2026-10-21
- Place: the terminal conversation of the cc Claude Code session, 12:17 UTC; [agent-protocols.md:246-254](../../docs/protocol/agent-protocols.md?plain=1#L246-L254).
- Shapes: R3

## Who uses it

### D5. The SimpleX MCP server handles A2A, and a proxy reaches agents on the web
- Decision: `@simplex-chat/mcp` handles A2A as well as messages. A proxy lets agents on SimpleX reach the public A2A agents on the web; it follows the SimpleX-side specification (D2). Which agents give tasks and which take them is asked in Q1; who runs the proxy, in Q3.
- Date: 2026-10-21
- Place: the terminal conversation of the cc Claude Code session, 11:46 UTC, the owner's first answer on A2A, and 12:04 UTC.
- Shapes: R1, R7
