#!/usr/bin/env python3

import random
import sys

WIDTH = 360
SEED = 20261205

NAMES = "Alice Bob Carol Dave Erin Frank Grace Heidi Ivan Judy Mallory Niaj Olivia Peggy Rupert Sybil Trent Victor Walter Xavier Yvonne Zara Aaron Bella Caleb Diana Ethan Fiona George Hannah Isaac Julia Kevin Laura Marcus Nora Oscar Paula Quentin Rosa".split()
SURNAMES = "Brown Smith Jones Taylor Wilson Evans Thomas Roberts Walker Wright".split()
GROUPS = ["Hiking", "Books", "Atlas", "Neighbours"]
WORDS = "the a to and of in on for with at from about we you they it this that see meet trail lake summit tomorrow weekend photos map coffee train early late rain sun snow route boots water lunch camp bridge forest valley ridge path weather forecast group plan time start back home good great nice really maybe sure thanks ok yes no".split()
LINKS = ["https://simplex.chat", "https://simplex.chat/docs/guide/readme.html", "https://github.com/simplex-chat/simplex-chat", "https://en.wikipedia.org/wiki/Hiking"]
EMOJI_WIDTH = 2
IMAGE = 220
HIKING = {"Alice": 26, "Bob": 20, "Carol": 16, "Dave": 14, "Erin": 12, "Sam": 12}
OWNER = "Alice"
PHONE = "Sam"
DEPTHS = (50, 100, 200)
FREE = 1000
CORE = 2 * FREE


class Scenario:
    def __init__(self, name, width, mode, minimum, height=None, css=False):
        self.lines = [f"scenario {name} {width} {mode} {minimum}" + (f" {height}" if height is not None else "")]
        self.relations = []
        self.count = 0
        self.css = css
        self.rows = set()

    def rel(self, container, lhs, op, rhs, strength):
        self.relations.append(f"rel {container} {lhs} {op} {rhs} {strength}")

    def node(self, parent, kind, props):
        if self.css and parent in self.rows and "w" not in props and "shrink" not in props:
            props = {**props, "shrink": 1}
        fields = " ".join(f"{key.rstrip('_')}={value_text(value)}" for key, value in props.items())
        self.lines.append(f"{parent} {kind} {fields}".rstrip())
        self.count += 1
        if props.get("dir") == "row":
            self.rows.add(self.count - 1)
        return self.count - 1

    def fit(self):
        return {"basis": "fit"} if self.css else {}

    def box(self, parent, **props):
        return self.node(parent, "box", props)

    def text(self, parent, paragraphs, **props):
        return self.node(parent, "text", {"t": "/".join(".".join(map(str, p)) for p in paragraphs), **props})


def value_text(value):
    if isinstance(value, tuple):
        return ",".join(str(v) for v in value)
    return str(value)


class Texts:
    def __init__(self, rng):
        self.rng = rng

    def chance(self, p):
        return self.rng.random() < p

    def between(self, low, high):
        return low + int(self.rng.random() * (high - low + 1))

    def sentence(self, count):
        words = [len(self.rng.choice(WORDS)) for _ in range(count)]
        words[-1] += 1
        return words

    def sentences(self, count, low, high):
        return [w for _ in range(count) for w in self.sentence(self.between(low, high))]

    def message(self):
        r = self.rng.random()
        if r < 0.5:
            paragraphs = [self.sentence(self.between(2, 9))]
        elif r < 0.85:
            paragraphs = [self.sentences(self.between(2, 5), 6, 15)]
        else:
            paragraphs = []
            for i in range(self.between(3, 6)):
                if i > 0:
                    paragraphs.append([])
                paragraphs.append(self.sentences(self.between(3, 6), 8, 19))
        last = paragraphs[-1]
        if self.chance(0.15):
            last.append(EMOJI_WIDTH)
        if self.chance(0.03):
            last.append(len(self.rng.choice(WORDS)) + 1 + len(str(self.between(0, 99))) + 2)
        if self.chance(0.04):
            last.append(len(self.rng.choice(LINKS)))
        return truncated(paragraphs, 2500)


def truncated(paragraphs, limit):
    out = []
    used = 0
    for p in paragraphs:
        words = []
        for w in p:
            if used + w > limit:
                out.append(words)
                return out
            words.append(w)
            used += w + 1
        out.append(words)
    return out


def message_kind(rng):
    r = rng.random()
    if r < 0.13:
        return "image"
    if r < 0.19:
        return "voice"
    if r < 0.22:
        return "link"
    return "text"


def weighted(rng, weights):
    r = rng.random() * sum(weights.values())
    for key, weight in weights.items():
        r -= weight
        if r < 0:
            return key
    return next(iter(weights))


def meta(s, bubble, sent):
    m = s.box(bubble, dir="row", ai="center", gap=4, pos="abs", ins=("auto", 10, 6, "auto"))
    s.text(m, [[5]], lines=1)
    if sent:
        s.box(m, w=16, h=16)


def bubble_content(s, bubble, tx, kind, sent, quote):
    reserve = 9 if sent else 7
    text = None
    if quote is not None:
        q = s.box(bubble, p=(6, 12, 6, 12), gap=2)
        s.text(q, [[len(quote[0])]], lines=1)
        s.text(q, quote[1], lines=3)
    if kind == "image":
        s.box(bubble, w=IMAGE, ar=1.333)
        if tx.chance(0.3):
            body = s.box(bubble, p=(7, 12, 7, 12), maxw=IMAGE)
            s.text(body, [tx.sentence(tx.between(3, 8))], res=reserve, chg=1)
    elif kind == "voice":
        s.box(bubble, w=200, h=52)
    elif kind == "link":
        preview = s.box(bubble, w=IMAGE, gap=4)
        s.box(preview, ar=1.91)
        card = s.box(preview, p=(0, 12, 0, 12), gap=2)
        s.text(card, [tx.sentence(4)], lines=2)
        s.text(card, [tx.sentence(12)], lines=3)
        body = s.box(bubble, p=(7, 12, 7, 12), maxw=IMAGE)
        words = tx.sentence(tx.between(4, 9))
        words.append(len(tx.rng.choice(LINKS)))
        s.text(body, [words], res=reserve, chg=1)
    else:
        body = s.box(bubble, p=(7, 12, 7, 12))
        text = tx.message()
        s.text(body, text, res=reserve, chg=1)
    meta(s, bubble, sent)
    return text


class Chat:
    def __init__(self, rng):
        self.tx = Texts(rng)
        self.previous = None
        self.own = {}

    def row(self, s, root):
        tx = self.tx
        sender = weighted(tx.rng, HIKING)
        kind = message_kind(tx.rng)
        own = self.own.setdefault(sender, [])
        quote = None
        if len(own) > 3 and tx.chance(0.08):
            quote = (sender, own[len(own) - 1 - int(tx.rng.random() * min(len(own), 30))])
        sent = sender == PHONE
        first = sender != self.previous
        self.previous = sender
        if sent:
            row = s.box(root, dir="row", jc="end", p=(4 if first else 0, 12, 0, 75))
            bubble = s.box(row, shrink=1, maxw="84%", **s.fit())
        elif first:
            column = WIDTH - 8 - 75
            wrapper = s.box(root, ai="start", p=(8, 75, 0, 8))
            member = s.box(wrapper, gap=4, shrink=1, maxw=column)
            names = s.box(member, dir="row", jc="between", p=(0, 0, 2, 0))
            s.text(names, [[len(sender)]], lines=1, shrink=1, m=(0, 0, 0, 41))
            if sender == OWNER:
                s.text(names, [[5]], lines=1, m=(0, 10, 0, 15))
            item = s.box(member, dir="row", as_="start", ai="start")
            s.box(item, w=37, h=37)
            holder = s.box(item, shrink=1, p=(2, 0, 0, 4), maxw=column - 37, **s.fit())
            bubble = s.box(holder, as_="start", shrink=1, maxw=column - 37 - 4)
        else:
            row = s.box(root, dir="row", p=(0, 75, 0, 49))
            bubble = s.box(row, shrink=1, maxw="84%", **s.fit())
        text = bubble_content(s, bubble, tx, kind, sent, quote)
        if text is not None:
            own.append(text)


def chat_row(s, root, tx):
    group = tx.chance(0.1)
    if group:
        name = [len(tx.rng.choice(GROUPS))]
    else:
        name = [len(tx.rng.choice(NAMES))]
        if tx.chance(0.4):
            name.append(len(tx.rng.choice(SURNAMES)))
    r = tx.rng.random()
    kind = "image" if r < 0.06 else "voice" if r < 0.08 else "link" if r < 0.1 else "text"
    stamp = tx.rng.choice((5, 5, 3, 3, 3, 8, 8, 8, 8, 8))
    row = s.box(root, dir="row", ai="start", p=(8, 12, 8, 8))
    avatar = s.box(row, w=72, h=72, ai="center", jc="center")
    s.box(avatar, w=60, h=60)
    content = s.box(row, grow=1, shrink=1, basis=0, m=(0, 0, 0, 8))
    top = s.box(content, dir="row")
    title = s.box(top, grow=1, shrink=1, basis=0)
    s.text(title, [name], lines=1)
    s.text(top, [[stamp]], lines=1, m=(0, 0, 0, 8))
    bottom = s.box(content, dir="row", minh=46)
    preview = s.box(bottom, dir="row", grow=1, shrink=1, basis=0, p=(3, 0, 0, 0))
    if kind in ("image", "voice"):
        s.box(preview, w=36, h=36, m=(2, 8, 0, 0))
    words = tx.message()[0] if kind != "image" else tx.sentence(tx.between(3, 8)) if tx.chance(0.3) else [5]
    if group:
        words = [len(tx.rng.choice(NAMES)) + 1] + words
    if kind != "voice":
        s.text(preview, [words], lines=2, grow=1, shrink=1, chg=1)
    badges = s.box(bottom, minw=34, ai="end", m=(0, 0, 0, 8))
    if tx.chance(0.2):
        unread = tx.rng.choice((1, 1, 1, 1, 1, 1, 2, 2, 2, 3))
        badge = s.box(badges, minw=20, minh=20, p=(0, 4, 0, 4), ai="center", jc="center", m=(3, 0, 0, 0))
        s.text(badge, [[unread]], lines=1)


def rows(name, count, add_row, css=False):
    s = Scenario(name, WIDTH, "rows", "zero", css=css)
    root = s.box(-1, w=WIDTH)
    rng = random.Random(SEED)
    for _ in range(count):
        add_row(s, root, rng)
    return s


def chat_rows(name, count, css=False):
    chat = None

    def add(s, root, rng):
        nonlocal chat
        if chat is None:
            chat = Chat(rng)
        chat.row(s, root)

    return rows(name, count, add, css)


def list_rows(name, count, css=False):
    texts = None

    def add(s, root, rng):
        nonlocal texts
        if texts is None:
            texts = Texts(rng)
        chat_row(s, root, texts)

    return rows(name, count, add, css)


def deep(depth):
    s = Scenario(f"deep{depth}", "max", "whole", "auto")
    level = {"dir": "row", "grow": 1, "shrink": 1, "m": 10}
    root = s.box(-1, dir="row", shrink=1)
    parents = [root]
    for _ in range(depth):
        parent = parents[-1]
        parents.append(s.box(parent, **level))
        s.box(parent, **level)
        s.box(parent, **level)
    return s


def chain(s, parent, direction):
    link = s.box(parent, dir=direction, grow=1, shrink=1, m=10)
    s.box(parent, grow=1, shrink=1, minw=20, maxw=20, minh=20, maxh=20, m=10)
    s.box(parent, w=20, h=20, m=10)
    return link


def deep_rows(kind, depth, free):
    width = CORE + 100 * depth + free
    s = Scenario(f"{kind}{depth}", width, "whole", "zero")
    parent = s.box(-1, dir="row", w=width)
    for _ in range(depth):
        parent = chain(s, parent, "row")
    s.box(parent, w=CORE, h=20)
    return s


def deep_alternating(depth):
    directions = ["column" if d % 2 == 0 else "row" for d in range(depth)]
    width = height = CORE
    for direction in reversed(directions[:-1]):
        if direction == "column":
            width, height = max(width + 20, 40), height + 100
        else:
            width, height = width + 100, max(height + 20, 40)
    width, height = width + 100 + FREE, max(height + 20, 40) + FREE
    s = Scenario(f"deepalt{depth}", width, "whole", "zero", height)
    parent = s.box(-1, dir="row", w=width, h=height)
    for direction in directions:
        parent = chain(s, parent, direction)
    s.box(parent, w=CORE, h=CORE)
    return s


def deep_grid(depth):
    width = 44 * depth + FREE
    s = Scenario(f"deepgrid{depth}", width, "whole", "zero")
    parent = s.box(-1, w=width)
    for _ in range(depth):
        grid = s.box(parent, grid="max,1fr", gap=4, cell="0.1")
        s.text(grid, [[5]], lines=1, cell="0.0")
        parent = grid
    return s


def deep_solve(depth):
    width = 40 * depth + FREE
    s = Scenario(f"deepsolve{depth}", width, "whole", "zero")
    parent = s.box(-1, solve=1, w=width)
    for d in range(depth):
        inner = s.box(parent, solve=1) if d + 1 < depth else s.box(parent)
        side = s.box(parent, w=20, h=20)
        s.rel(parent, f"{inner}.l", "=", "10", "required")
        s.rel(parent, f"{inner}.t", "=", "10", "required")
        s.rel(parent, f"{side}.t", "=", "10", "required")
        s.rel(parent, f"{side}.l", ">=", f"{inner}.r+10", "required")
        s.rel(parent, f"{inner}.w", "=", f"{parent}.w+-40", "strong")
        parent = inner
    return s


def main():
    scenarios = [list_rows("list40", 40), list_rows("list785", 785), chat_rows("chat60", 60), chat_rows("chat1000", 1000)]
    scenarios += [list_rows("list40c", 40, True), list_rows("list785c", 785, True), chat_rows("chat60c", 60, True), chat_rows("chat1000c", 1000, True)]
    for depth in DEPTHS:
        scenarios += [deep(depth), deep_rows("deepgrow", depth, FREE), deep_rows("deepshrink", depth, -FREE), deep_alternating(depth), deep_grid(depth), deep_solve(depth)]
    for s in scenarios:
        sys.stdout.write("\n".join(s.lines + s.relations) + "\n")


main()
