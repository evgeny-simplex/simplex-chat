#!/usr/bin/env python3

import asyncio
import json
import random
import re
import sys
import time

from websockets.asyncio.client import connect

PORT, NAMES, WORK, MINUTES = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4])
HISTORY = int(sys.argv[5]) if len(sys.argv) > 5 else 0
SESSION, BOARD, NAME = "1 · worksession", "mainboard", "rmbot"
SESSION_COMMANDS = [
    {"type": "command", "keyword": "pending", "label": "Pending actions"},
    {"type": "command", "keyword": "list", "label": "Chats and approvals"},
    {"type": "command", "keyword": "leave", "label": "Leave a chat", "params": "<chat ID>"},
    {"type": "command", "keyword": "goal", "label": "Set a goal for Claude", "params": ""},
    {"type": "command", "keyword": "login", "label": "Sign in to Claude"},
]
SESSION_PROFILE = {
    "displayName": SESSION,
    "fullName": "",
    "groupPreferences": {"history": {"enable": "on"}, "directMessages": {"enable": "off"}, "commands": SESSION_COMMANDS},
    "chatLayout": "terminal",
}
LINK = re.compile(r"^https://\S+/a#\S+$")
WORDS = "the parser reads each byte once and the view keeps the top of the row while the list follows new items".split()


def log(text):
    print(f"{time.strftime('%H:%M:%S')} {text}", flush=True)


def flag(name, value=""):
    with open(f"{WORK}/{name}", "w") as f:
        f.write(value)


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for v in value.values():
            yield from strings(v)
    elif isinstance(value, list):
        for v in value:
            yield from strings(v)


def small(text):
    return f"!- {text.replace('!', 'ǃ')}!"


def words(seed, count=9):
    rng = random.Random(seed)
    return " ".join(rng.choice(WORDS) for _ in range(count))


class Chat:
    def __init__(self, ws):
        self.ws = ws
        self.n = 0
        self.pending = {}
        self.contact = None
        self.joined = set()

    async def read(self):
        async for raw in self.ws:
            msg = json.loads(raw)
            resp = msg.get("resp") or {}
            corr = msg.get("corrId")
            if corr in self.pending:
                self.pending.pop(corr).set_result(resp)
                continue
            kind = resp.get("type")
            if kind == "contactConnected":
                self.contact = resp["contact"]["contactId"]
                log(f"event contactConnected {resp['contact']['localDisplayName']} {self.contact}")
            elif kind in ("joinedGroupMember", "connectedToGroupMember", "userJoinedGroup"):
                gid = (resp.get("groupInfo") or {}).get("groupId")
                self.joined.add(gid)
                log(f"event {kind} group {gid}")

    async def cmd(self, text, check=True):
        self.n += 1
        corr = str(self.n)
        fut = asyncio.get_running_loop().create_future()
        self.pending[corr] = fut
        await self.ws.send(json.dumps({"corrId": corr, "cmd": text}))
        resp = await asyncio.wait_for(fut, 120)
        kind = resp.get("type")
        if kind in ("chatCmdError", "chatError"):
            log(f"error {text[:160]} -> {json.dumps(resp)[:400]}")
            if check:
                raise RuntimeError(text[:80])
        return resp

    async def send(self, gid, text, priority=-1, live=False):
        msg = {"msgContent": {"type": "text", "text": text}, "mentions": {}, "priority": priority}
        resp = await self.cmd(f"/_send #{gid}{' live=on' if live else ''} json {json.dumps([msg])}")
        return resp["chatItems"][0]["chatItem"]["meta"]["itemId"]

    async def update(self, gid, item, text, priority=-1, live=False, as_new=False):
        msg = {"msgContent": {"type": "text", "text": text}, "mentions": {}, "priority": priority}
        flags = (" live=on" if live else "") + (" as_new=on" if as_new else "")
        return await self.cmd(f"/_update item #{gid} {item}{flags} json {json.dumps(msg)}", check=False)


def merge_name(link):
    with open(NAMES) as f:
        names = json.load(f)
    names[NAME] = {"simplexContact": [link]}
    with open(NAMES, "w") as f:
        json.dump(names, f)


async def wait(pred, secs, what):
    deadline = time.time() + secs
    while not pred():
        if time.time() > deadline:
            raise RuntimeError(f"timeout waiting for {what}")
        await asyncio.sleep(1)


STEPS = [
    "💻 Run the desktop tests",
    "📖 Read apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/ChatView.kt",
    "✏️ Edit apps/multiplatform/common/src/commonMain/kotlin/chat/simplex/common/views/chat/item/TextItemView.kt",
    "🔍 Grep readMoreTrace in apps/multiplatform/common/src",
    "💻 git -c core.commitGraph=false log --oneline -5",
    "🌐 Fetch https://github.com/simplex-chat/simplex-chat/pull/8629",
    "📖 Read packages/simplex-chat-mcp/src/hub.ts",
    "🤖 Agent: Review the fold link",
]


def duration(seconds):
    return f"{seconds:.1f} s" if seconds < 10 else f"{int(seconds)} s" if seconds < 60 else f"{int(seconds) // 60} min {int(seconds) % 60} s"


def step_line(turn, k, seconds=None):
    text = STEPS[(turn * 3 + k) % len(STEPS)]
    return small(text if seconds is None else f"{text} {duration(seconds)}")


def narration(turn, lines):
    rng = random.Random(turn * 7)
    return "\n".join(f"{'Next' if k == 0 else 'Then'} I check {rng.choice(['the fold', 'the click', 'the row key', 'the live update'])}: {words(turn * 31 + k, 10)}." for k in range(lines))


def answer(turn, lines):
    rng = random.Random(turn * 13)
    body = [f"## Turn {turn}: what the trace shows", "", f"The **fold link** click reaches `detectGesture` in turn {turn}, {words(turn * 41, 8)}."]
    while len(body) < lines - 6:
        kind = rng.random()
        if kind < 0.45:
            body.append(f"- `ChatView.kt:{2400 + rng.randrange(300)}` {words(rng.randrange(10_000), 9)}")
        elif kind < 0.75:
            body.append(f"{words(rng.randrange(10_000), 16)}, see https://github.com/simplex-chat/simplex-chat/pull/{8600 + rng.randrange(60)}.")
        else:
            body += ["```kotlin", f"val readMore: () -> Unit = remember(item.id) {{ extendedItems.value += item.id }} // {turn}", "```"]
    body += ["", "**Next:** " + words(turn * 43, 12) + "."]
    return "\n".join(body)


def done_line(turn):
    return small(f"Done in {duration(30 + turn % 200)} · week: {20 + turn % 60}% · 673K tokens in context")


def card_text(turn, state, steps=0):
    title = f"🤖 Explore · trace the fold link click {turn}"
    if state == "ended":
        return small(f"{title} · ✅ {2 + turn % 5}:{turn % 60:02d} · {steps} steps · 16K tokens") + "\n" + small(f"The click reaches the fold in turn {turn}")
    return small(title) + "\n" + small(f"{steps} steps · since 10:{turn % 60:02d} UTC · last: 📖 Read ChatView.kt" if steps else f"since 10:{turn % 60:02d} UTC")


async def stream(c, gid, item, text, chunks, live_priority=-1):
    lines = text.split("\n")
    for n in range(1, chunks + 1):
        part = "\n".join(lines[: max(1, len(lines) * n // chunks)])
        await c.update(gid, item, part, priority=live_priority, live=True)
        await asyncio.sleep(3)


async def session_turn(c, gid, turn, cards):
    rng = random.Random(turn)
    opening = await c.send(gid, "", live=True)
    for card in cards:
        card["turns"] += 1
        ended = card["turns"] >= 2
        await c.update(gid, card["item"], card_text(card["turn"], "ended" if ended else "working", 4 * card["turns"]), live=not ended, as_new=True)
    cards[:] = [card for card in cards if card["turns"] < 2]
    if turn % 3 == 0:
        cards.append({"turn": turn, "turns": 0, "item": await c.send(gid, card_text(turn, "working"), live=True)})
    said = narration(turn, rng.randint(2, 11))
    await stream(c, gid, opening, said, rng.randint(1, 3))
    for k in range(rng.randint(2, 6)):
        if k == 0:
            await c.update(gid, opening, said)
        seconds = rng.choice([0.4, 1.2, 2.0, 3.5, 7.1, 14.0, 32.0])
        if seconds > 10:
            step = await c.send(gid, step_line(turn, k), live=True)
            await asyncio.sleep(10)
            await c.update(gid, step, step_line(turn, k, seconds))
        else:
            await asyncio.sleep(seconds)
            await c.send(gid, step_line(turn, k, seconds))
    final = answer(turn, rng.randint(12, 48))
    reply = await c.send(gid, final.split("\n")[0], live=True)
    await stream(c, gid, reply, final, rng.randint(2, 5))
    await c.update(gid, reply, final + "\n" + done_line(turn), priority=1)
    log(f"turn {turn}: opening {opening}, answer {reply}, cards {[card['item'] for card in cards]}")


async def session(c, gid, deadline):
    turn = 1000
    cards = []
    while time.time() < deadline:
        turn += 1
        try:
            await session_turn(c, gid, turn, cards)
        except Exception as e:
            log(f"turn {turn} failed: {e!r}")
            cards = []
        await asyncio.sleep(random.Random(turn).uniform(4, 15))


async def history(c, gid, turns):
    for turn in range(1, turns + 1):
        rng = random.Random(turn)
        await c.send(gid, narration(turn, rng.randint(2, 11)))
        for k in range(rng.randint(2, 4)):
            await c.send(gid, step_line(turn, k, rng.choice([0.4, 2.0, 7.1, 14.0])))
        if turn % 4 == 0:
            await c.send(gid, card_text(turn, "ended", 12))
        await c.send(gid, answer(turn, rng.randint(12, 48)) + "\n" + done_line(turn), priority=1)
    log(f"history: {turns} turns posted")


async def boards(c, gid, deadline):
    names = ["simplex-chat", "mcp-board", "webrtc"]
    states = [("🟢", "working"), ("🟠", "waiting for you, 2 approvals"), ("🔴", "idle"), ("🤖", "agents working")]

    def board(k, tick):
        sign, state = states[(tick + k) % len(states)]
        return f"{sign} {k + 1} · {names[k]}: {state}\n" + small(f"alice@example.com · week: {30 + tick % 50}% · tick {tick}")

    items = [await c.send(gid, board(k, 0)) for k in range(3)]
    summary = await c.send(gid, "3 sessions 🟠 🟢 🔴")
    tick = 0
    while time.time() < deadline:
        tick += 1
        k = tick % 3
        move = tick % 15 == 0
        await c.update(gid, items[k], board(k, tick), priority=1 if move else -1, as_new=move)
        if move:
            await c.update(gid, summary, f"3 sessions · tick {tick}", as_new=True)
        await asyncio.sleep(1)


async def main():
    for _ in range(120):
        try:
            ws = await connect(f"ws://127.0.0.1:{PORT}", max_size=None)
            break
        except OSError:
            await asyncio.sleep(1)
    else:
        raise RuntimeError("no chat server")
    c = Chat(ws)
    reader = asyncio.create_task(c.read())
    await c.cmd("/_profile 1 " + json.dumps({"displayName": NAME, "fullName": "", "peerType": "agent"}))
    resp = await c.cmd("/ad")
    link = next(s for s in strings(resp) if LINK.match(s))
    await c.cmd("/auto_accept on")
    if NAMES != "-":
        merge_name(link)
        await c.cmd(f"/_set domain 1 {NAME}.testing")
    flag("address", link)
    log(f"address {link}")
    await wait(lambda: c.contact is not None, 900, "the app's contact")
    flag("connected", str(c.contact))
    session_group = (await c.cmd("/_group 1 " + json.dumps(SESSION_PROFILE)))["groupInfo"]
    await c.cmd(f"/_set custom #{session_group['groupId']} " + json.dumps({"simplexMcpSession": {"session": 1}}))
    log(f"session group layout {session_group['groupProfile'].get('chatLayout')}")
    gids = [session_group["groupId"], (await c.cmd(f"/g {BOARD}"))["groupInfo"]["groupId"]]
    for gid in gids:
        await c.cmd(f"/_add #{gid} {c.contact} member")
    flag("invited", " ".join(map(str, gids)))
    log(f"groups {gids} invited")
    await wait(lambda: all(g in c.joined for g in gids), 900, "the app joining both groups")
    flag("joined")
    if HISTORY > 0:
        await asyncio.sleep(20)
        await history(c, gids[0], HISTORY)
    flag("history")
    deadline = time.time() + MINUTES * 60
    await asyncio.gather(session(c, gids[0], deadline), boards(c, gids[1], deadline))
    flag("done")
    reader.cancel()


asyncio.run(main())
