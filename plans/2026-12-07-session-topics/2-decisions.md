# Each session is a topic inside one group: decisions

The owner's decisions, each with its date and place. Earlier pages are cited by their date and question.

## Scope

### D1. Claude Code sessions move into sessions of the Main group
- Decision: 0.3.0 shipped with a group per Claude Code session; the plugin moves to sessions of the Main group, Claude Control, once the apps support sessions in groups. It is the roadmap step on sessions as topics inside one group, which the owner put on the plugin's roadmap and set as a goal of this session.
- Dates: 2026-11-07, the plugin ships before sessions exist; 2026-11-11, the roadmap; 2026-12-06, the goal; 2026-12-07, the step started.
- Places: the 0.3.0 plan page, D10 (b), recorded as decision 15 of [plans/2026-11-07-mcp-claude-code-channel.md](../2026-11-07-mcp-claude-code-channel.md); the SimpleX group of the Claude Code session, items 162 (2026-11-11 22:32 UTC) and 38729 (2026-12-06 22:58 UTC); `programs/evgeny/cc/0001_claude_plugin.md` in product-work.
- Shapes: U1, U2, R1, R7

## Sessions in groups

### D2. A session is a part of its group, as a chat with admins is
- Decision: sessions are a feature any group can use: a long-term part of the group, with its own messages, read over the members' existing connections, with the group's one member list and one set of roles. A separate linked group per session and reply threads under a message were rejected as forms of a session.
- Dates: 2026-11-07, 22:00 and 23:57 UTC; 2026-11-13.
- Places: the 0.3.0 conversation, the owner's note from the users' chat; the group sessions page, D1 (a); the plans page, the note on threads Q8.
- Shapes: R8, Q1

### D3. Access by role, with no list of members per session
- Decision: who reads a session follows the member's role; a session has no list of its own members; a session can be limited to a higher role, such as moderators or admins; the group's `sessions` preference sets who creates sessions. The owner's suggestions on the size of the list of sessions, the length of names and the history of sessions were not decisions; they are asked in Q3.
- Dates: 2026-11-08, 00:02 UTC; 2026-11-13.
- Places: the group sessions page, the comment on D1; the plans page, the note on threads Q7.
- Shapes: R3, R8, Q2

### D4. No sessions in direct chats
- Decision: sessions exist in groups only; chats with an agent are group chats, and scopes for contacts would cost much for no gain.
- Date: 2026-11-13
- Place: the plans page, threads Q6 (b).
- Shapes: R8

### D5. The apps call them "Sessions"
- Decision: the feature's name in the apps is "Sessions", chosen with the other uses of the word in the apps and the name of another messenger in view.
- Date: 2026-11-07, 23:57 UTC
- Place: the group sessions page, D11 (a).
- Shapes: R8, Q4

### D6. A member below a session's role sees neither the session nor its messages
- Decision: applies to sessions limited to a higher role (Q2 B).
- Date: 2026-11-13
- Place: the plans page, threads Q10 (a).
- Shapes: Q2

## Claude Control

### D7. Everyone in Claude Control reads every session; rights follow the member's role
- Decision: a person invited to Claude Control takes part in every session; their role in the sessions is their role in Claude Control, as the inviter set it; rights follow that role, not the way the person joined.
- Dates: 2026-11-08; 2026-11-13.
- Places: the 0.3.0 UX page, R6 and UX-G4; the plans page, threads Q9 (b) and the note on threads Q11.
- Shapes: U3, R3, R4

### D8. The board of sessions stays in the main chat, for now
- Decision: Claude Control keeps its board, one message per running session, while sessions move inside the group; how subagents map onto sessions is left for later.
- Date: 2026-11-13
- Place: the plans page, threads Q8 (b), as the plan on branch `ep/mcp-threads` records that option in its section 3.
- Shapes: R6
