# Each session is a topic inside one group: open questions

Paths as in [1-people.md](1-people.md). Each question starts with what master does today; the recommended option is first. Q1 and Q2 are principles; Q3 and Q4 follow from them.

Decided: Claude Code sessions move into sessions of Claude Control (D1); a session is a part of its group, as a chat with admins is (D2); access by role, with no list of members per session (D3); none in direct chats (D4); the apps call them "Sessions" (D5); everyone in Claude Control takes part in every session, with the rights of their role there (D7); the board stays (D8).

## Q1. What this step builds

Today: each Claude Code session has a group of its own (`src/hub.ts:1628-1646`). The core has one kind of part in a group, the chat with admins (`Messages.hs:119`); it appears in about 100 lines of 8 core modules. The `sessions` preference is reserved and hidden (`Types/Preferences.hs:284-299`).

On 13 November the owner asked to plan, design and build threads, channel comments and sessions together, from how agents use them (plans page, threads Q4); that plan is on branch `ep/mcp-threads` and was never merged. On 15 November the owner described threads and pinned messages as ways to make up for the missing record of the work's state (item 3090). The roadmap names sessions only. On 3 December the owner removed submembers from #8314, because a new dimension in an already complex part of the core costs more over time than it gives (item 31606).

| Option | What people get |
|---|---|
| A. Sessions only, as a part of a group in the core and the apps. Mockup [1-03](images/1-03-what-is-built.svg), left. | Claude Control is one row in the chat list; each Claude Code session is a session in it, with its own messages and count; nothing to join. A member whose app has no sessions sees the main chat of Claude Control and none of the sessions until they update. Size: core about 600 lines and 400 test lines, each app about 500, the plugin about 400 and 400 test lines; #5797 built the parts machinery that sessions reuse (core 2,267 lines, tests 633, apps 4,079). Every later change of group messages is made for one more kind of part, as it is for chats with admins. |
| B. Sessions, threads and channel comments together, as the plan of 13 November. Mockup [1-03](images/1-03-what-is-built.svg), middle. | A, and replies under any message in threads, and comments under channel posts. That plan's estimate: core 12 days, apps 12 days, the plugin 4 days, and 3 to 5 days to bring `f/channel-comments` (last changed 2026-05-27) up to master. |
| C. The plugin only: no change in the core or the apps. Every Claude Code session posts in the one chat of Claude Control; each post of Claude starts with its session's name; a prompt goes to the session of the message it replies to. Mockup [1-03](images/1-03-what-is-built.svg), right. | The posts of sessions are interleaved: in the last 14 days on this machine, 62% of Claude's posts fell in 10-minute spans shared with another session, 28% in shared minutes ([1-02](images/1-02-real-use.svg)). One count for all sessions. Every prompt is a reply. Older apps show it the same. |

Recommendation: A. It is the roadmap step, in the form the owner chose on 7 November (D2), and it adds one more kind to the existing parts of groups in the core, not a new dimension.

## Q2. Who reads a session

Today: everyone in Claude Control can `/join` any session's group, as an admin (`src/hub.ts:1682-1693`); owners are invited to every one (`src/hub.ts:1643`, `:1696-1700`); observers can't `/join` (`REFERENCE.md:577`); an admin can add a person to one session's group only (`REFERENCE.md:630`). Decided: access by role, with no list of members per session, and a session can be limited to a higher role (D3); everyone in Claude Control takes part in every session, with the rights of their role there (D7). On 13 November the owner noted that one group for all Claude Code sessions rules out adding a person to one session only, and left that open (plans page, threads Q8).

| Option | What people get |
|---|---|
| A. Every member of a group reads every session of it. Mockup [1-04](images/1-04-who-reads.svg), left. | In Claude Control: a new member sees all sessions at once; members prompt and owners and admins approve (today `/join` makes everyone an admin); observers read every session (today none); a person can't be given one session only: whoever is invited to Claude Control reads all sessions. |
| B. Each session has a lowest role that reads it, such as moderators or admins (D3); members below it see neither the session nor its messages (D6). Mockup [1-04](images/1-04-who-reads.svg), right. | In Claude Control the plugin opens every session to every member, so people get A there; other groups can keep a session to admins. More core work: the role kept with each session, its messages sent by role, and its history sent to a member promoted to that role. |

Recommendation: A. In Claude Control, people get the same with B, whose added work is for other groups only.

## Q3. What a session is for members: counts, alerts and history

Today, for chats with admins: the group's count in the chat list includes its main chat only (`Store/Messages.hs:931`), and a flag marks new messages in chats with members (`views/chatlist/ChatPreviewView.kt:395-396`). A new member gets the last 100 items of the main chat (`Store/Messages.hs:3812-3836`). On 8 November the owner suggested that, until groups have navigation in their history, a new member get the last message of each session they can read (group sessions page, the comment on D1).

| Option | What people get |
|---|---|
| A. Like chats inside the group. Claude Control's count includes its sessions' new messages, under today's rules: silent ones in the gray outline, important ones with the bell. Alerts follow each message's priority and the group's notification setting. A new member gets the list of sessions with the last message of each. Mockup [1-05](images/1-05-counts-and-history.svg), left. | The chat list shows all new work in all sessions in one count; Claude's steps stay silent and each turn's end alerts, as today. A session can't be muted alone. A new member sees where each session stands. |
| B. Like chats with admins. The count includes the main chat only; a flag marks new messages in sessions. A new member gets the main chat's history only. Mockup [1-05](images/1-05-counts-and-history.svg), right. | In Claude Control, whose main chat contains the board, the count rarely changes, and the flag shows only that something is new somewhere. A new member sees empty sessions until the next posts. |

Recommendation: A.

## Q4. Where members find and open sessions

Today, chats with members are reached from a bar "N chats with members", shown while they have new messages (`views/chat/ChatView.kt:1681-1754`), and from group info; a tap on either opens their list (`views/chat/group/MemberSupportView.kt`), and a tap on a row opens that chat. The list of sessions is a new element; its name is "Sessions" (D5). Mockup [1-06](images/1-06-where-opened.svg): A in two panels, then B, C and D.

| Option | What people get |
|---|---|
| A. The bar of chats with members, for sessions: "Sessions: 8 · 15 new", shown while the group has sessions. A tap opens the list of sessions, newest first, each with its count and last message; a tap on a row opens the session as a chat titled with its name. | Two taps to any session; the main chat stays the group's first screen. The bar, the list and the chat view are those of chats with members, on both platforms. |
| B. Tabs above the chat: the main chat, then a tab per session with its count. | One tap to switch; with 8 sessions the tabs scroll sideways and names are cut on a phone. A new tab strip on both platforms. |
| C. The group opens on the list of its sessions, with the main chat as the first row, as forum groups do in other messengers. | One tap to any session; the main chat and its board are one tap further. A new first screen for groups with sessions. |
| D. Each session's message on the board opens the session; no list. | One tap from the board, in Claude Control only. Claude deletes the board message of a stopped session after 23 hours (`src/main-group.ts:195`), and with it the way to open the session. |

Recommendation: A. It reuses what the apps already have for chats with members; B and C add new screens; with D, stopped sessions can't be opened.
