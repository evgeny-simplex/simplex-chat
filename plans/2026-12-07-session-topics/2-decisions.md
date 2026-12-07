# Each session is a topic inside one group: decisions

The owner's decisions, each with the words it follows. Earlier pages are cited by their date; their stored answers and comments were read in this session's record.

## Scope

### D1. Claude Code sessions move into sessions of the Main group
- Decision: 0.3.0 shipped with a group per Claude Code session; the plugin moves to sessions of the Main group, "Claude Control", once the apps support sessions in groups. The roadmap step: "Each session is a topic inside one group, not a group of its own".
- Dates: 2026-11-07, D10 (b); 2026-11-11, the roadmap; 2026-12-06, the goal; 2026-12-07, the step started.
- Places: the 0.3.0 plan page, D10, recorded as decision 15 of [plans/2026-11-07-mcp-claude-code-channel.md](../2026-11-07-mcp-claude-code-channel.md); the SimpleX group of the Claude Code session, items 162 (2026-11-11 22:32 UTC) and 38729 (2026-12-06 22:58 UTC); `programs/evgeny/cc/0001_claude_plugin.md` in product-work.
- Words: on D10, "yes, sessions require a lot of UX work, kick a separate subagent to build a UX proposal as an artefact. We ship plugin long before sessions are built. Not the reason not to kick them off"; in the roadmap list, "sessions, as we documented"; the goal, "Work through the roadmap in programs/evgeny/cc/README.md (simplexchat/product-work)."
- Shapes: U1, U2, R1, R7

## Sessions in groups

### D2. A session is a part of its group, as a chat with admins is
- Decision: a session is a scope of the group: members read it over their existing connections, with one member list and one set of roles. A separate linked group and reply threads were the rejected options.
- Dates: 2026-11-07, 22:00 and 23:57 UTC; 2026-11-13.
- Places: the owner's words from the users' chat, pasted into the 0.3.0 conversation; the group sessions page, D1 (a); the plans page, the note on threads Q8.
- Words: "should we call them "sessions"? that is, subgroups, not supergroups / I think it's generally a more useful feature, for many use cases / I certainly want it too / [...] and sessions are instantly useful sub-conversations that are potentially short-lived, can be open or by invitation, and can be referenced in the main chat somehow"; "session is a feature any group can use - it's a persistent substructure attached to a group that is long term. Threads are attached per message and are short term."
- Shapes: R8, Q1

### D3. Access by role, with no list of members per session
- Decision: who reads a session follows the member's role; a session has no list of its own members; the group's `sessions` preference sets who creates sessions. The owner's notes on the list of sessions, names and history are tentative ("probably", "maybe") and are asked in Q3.
- Dates: 2026-11-08, 00:02 UTC; 2026-11-13.
- Places: the group sessions page, the comment on D1; the plans page, the note on threads Q7.
- Words: "I don't think we want separate set of roles, and list of members in sessions. I'd link availability to join to role, not to list of members. As otherwise model gets complex. Linking session scope to role makes it somewhat similar to chats with admins, but symmetric (as chats with admins require two different scopes, effectively, for the same chat). Session preference defines who can create sessions. An interesting question is where the list of sessions "lives" and how it is communicated on joins. We probably should limit session list to what fits in one message, and limit session names, and not allow any extended information. But session itself should include last message somehow, so maybe history should include one last message in all available sessions until we have history navigation in new public groups?"; "access to session can only be role-based, it's in the plan. Which means we can't have roster per session, but we can limit some sessions to moderators or to admin."
- Shapes: R3, R8, Q2

### D4. No sessions in direct chats
- Decision: sessions exist in groups only.
- Date: 2026-11-13
- Place: the plans page, threads Q6 (b).
- Words: "I don't think sessions are needed in DMs tbh, user-agent interaction seems to be group activity, and threads are not particularly useful in DMs. Chat scopes exist only in groups as machinery, adding them to contacts is a lot of work to no gain."
- Shapes: R8

### D5. The apps call them "Sessions"
- Decision: the feature's name in the apps is "Sessions". The page noted the words "App session", "Session code" and the Session messenger beside it.
- Date: 2026-11-07, 23:57 UTC
- Place: the group sessions page, D11 (a).
- Words: the choice (a), after the owner's "should we call them "sessions"?"
- Shapes: R8, Q4

### D6. A member below a session's role sees neither the session nor its messages
- Decision: applies to sessions with a lowest role above member (Q2 B).
- Date: 2026-11-13
- Place: the plans page, threads Q10 (a).
- Words: the choice (a).
- Shapes: Q2

## Claude Control

### D7. Everyone in Claude Control reads every session; rights follow the member's role
- Decision: a person invited to Claude Control takes part in every session; their role there is their role in the sessions, as the inviter set it; rights follow that role, not the way the person joined.
- Dates: 2026-11-08; 2026-11-13.
- Places: the 0.3.0 UX page, R6 and UX-G4; the plans page, threads Q9 (b) and the note on threads Q11.
- Words: "If I invite somebody to hub I want them to join all group"; "There should be no difference with session rights depending on how member of session group joined"; "I think it's reasonable to keep roles in the hub for sessions - e.g., if I added somebody to hub as member, he would join to sessions as member. If as admin - as admin. etc. Role is decided by inviter, so there is no problem carrying it over."; "Initial role in session is assigned based on role in control chat. Rights in session follow role in session."
- Shapes: U3, R3, R4

### D8. The board of sessions stays in the main chat, for now
- Decision: Claude Control keeps its board, one message per running session, while sessions move inside the group.
- Date: 2026-11-13
- Place: the plans page, threads Q8 (b); the plan on branch `ep/mcp-threads`, section 3, records option (b) as "the session list message stays".
- Words: "we will decide. There is an argument that "agent sessions" become sessions in control chat, and there is effectively one group per plugin with all sessions in it. But yes, interestingly it prevents the possibility to add members per session.... Weird. I am not sure."
- Shapes: R6
