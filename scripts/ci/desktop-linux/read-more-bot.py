#!/usr/bin/env python3

import asyncio
import json
import random
import re
import sys
import time

from websockets.asyncio.client import connect

PORT, NAMES, WORK, MINUTES = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4])
SESSION, BOARD, NAME = "worksession", "mainboard", "rmbot"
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
                self.contact = resp["contact"]["localDisplayName"]
                log(f"event contactConnected {self.contact}")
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


def agent_text(turn, steps):
    return small(f"🤖 Explore · task {turn}") + "\n" + small(f"{steps} steps · last: 📖 Read file{steps}.kt" if steps else "since 10:12 UTC")


async def session_turn(c, gid, turn, agent):
    live = await c.send(gid, "", live=True)
    if agent is not None and turn % 4 == 0:
        await c.cmd(f"/_delete item #{gid} {agent} broadcast", check=False)
        log(f"deleted agent message {agent}")
        agent = None
    if agent is None:
        agent = await c.send(gid, agent_text(turn, 0))
    count = random.Random(turn).randint(12, 40)
    lines = []
    for i in range(count):
        lines.append(f"Turn {turn}, line {i + 1}: {words(turn * 100 + i)}")
        await c.update(gid, live, "\n".join(lines), live=True)
        if i % 3 == 2:
            await c.send(gid, small(f"💻 Run step {turn}.{i + 1} 2.0 s"))
        if i % 2 == 1:
            await c.update(gid, agent, agent_text(turn, i + 1), as_new=True)
        await asyncio.sleep(1)
    done = "\n".join(lines) + "\n" + small(f"Done in {count} s · 16K output tokens · 673K tokens in context")
    await c.update(gid, live, done, priority=1)
    if turn % 3 == 0:
        await c.send(gid, "\n".join(f"Answer {turn}, paragraph line {k + 1}: {words(turn * 1000 + k, 12)}" for k in range(40)), priority=1)
    log(f"turn {turn}: {count} lines, live item {live}, agent item {agent}")
    return agent


async def session(c, gid, deadline):
    turn = 0
    agent = None
    while time.time() < deadline:
        turn += 1
        try:
            agent = await session_turn(c, gid, turn, agent)
        except Exception as e:
            log(f"turn {turn} failed: {e!r}")
            agent = None
        await asyncio.sleep(3)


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
    resp = await c.cmd("/ad")
    link = next(s for s in strings(resp) if LINK.match(s))
    await c.cmd("/auto_accept on")
    merge_name(link)
    await c.cmd(f"/_set domain 1 {NAME}.testing")
    flag("address", link)
    log(f"address {link}")
    await wait(lambda: c.contact is not None, 900, "the app's contact")
    flag("connected", c.contact)
    gids = []
    for name in (SESSION, BOARD):
        resp = await c.cmd(f"/g {name}")
        gids.append(resp["groupInfo"]["groupId"])
        await c.cmd(f"/a {name} {c.contact} member")
    flag("invited", " ".join(map(str, gids)))
    log(f"groups {gids} invited")
    await wait(lambda: all(g in c.joined for g in gids), 900, "the app joining both groups")
    flag("joined")
    deadline = time.time() + MINUTES * 60
    await asyncio.gather(session(c, gids[0], deadline), boards(c, gids[1], deadline))
    flag("done")
    reader.cancel()


asyncio.run(main())
