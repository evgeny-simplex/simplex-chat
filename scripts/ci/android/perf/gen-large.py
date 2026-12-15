import base64
import datetime
import hashlib
import json
import os
import random
import sqlite3
import struct
import sys
import time
import urllib.parse
import zlib

SEED = 8314
N_CONTACTS = 500
N_GROUPS = 300
BIG_GROUPS = [5, 17, 33, 61, 89, 117, 145, 173, 201, 229]
BIG_GROUP_MEMBERS = 300
TOTAL_ITEMS = 1_000_000
GROUP_ITEMS = 900_000
LOCAL_ITEMS = 2_000
DIRECT_ITEMS = TOTAL_ITEMS - GROUP_ITEMS - LOCAL_ITEMS
MAX_CHAT_ITEMS = 20_000
UNREAD_SHARE = 0.03
SILENT_SHARE = 0.30
HIGH_SHARE = 0.03
ORIGINAL_TS_ITEMS = 300
VIA_MEMBERS = 200
DELIVERY_TASKS = 5_000
SPARE_MESSAGES = 30_000
SPARE_MESSAGE_ID0 = 5_000_001
PROFILE_IMAGE_SHARE = 0.6
GROUP_IMAGE_SHARE = 0.7
PREVIEW_ITEMS = 50

TYPICAL_CONTACT = 42
TYPICAL_GROUP = 17
TYPICAL_MEMBER = 1234
TYPICAL_UNKNOWN_MEMBER = 1300
TYPICAL_TASK = 3141
TYPICAL_MEMBER_ID = bytes.fromhex("0b5a3f1c9d7e2a4b6c8d0e1f")
TYPICAL_QUOTED_SHARED_MSG_ID = bytes.fromhex("a1b2c3d4e5f60718293a4b5c")
TYPICAL_BUSINESS_XCONTACT_ID = bytes.fromhex("5c4b3a2918f7e6d5c4b3a291")
TYPICAL_CONTACT_PROFILE = 777
GROUP17_MEMBER_ID0 = 1100

EPOCH = datetime.datetime(1970, 1, 1)
NOW_US = int((datetime.datetime(2026, 11, 23, 12, 0, 0) - EPOCH).total_seconds() * 1_000_000)
DAY_US = 86_400 * 1_000_000
START_US = NOW_US - 730 * DAY_US
RECENT_MSG_US = NOW_US - 30 * DAY_US

HEAD_ONLY = {
    "chat_items": {"item_priority", "item_original_ts"},
    "group_members": {"member_via"},
    "delivery_tasks": {"update_notification"},
}

NAMES = [
    "alice", "bob", "carol", "dave", "eve", "frank", "grace", "heidi", "ivan", "judy",
    "mallory", "natalia", "olivia", "peggy", "quentin", "rupert", "sybil", "trent", "ursula", "victor",
    "walter", "xavier", "yvonne", "zoe", "alina", "kalina", "salim", "khalid", "malik", "dalia",
    "amir", "bianca", "chen", "dmitri", "elena", "farid", "giulia", "hana", "igor", "jana",
    "kenji", "lena", "marco", "nadia", "oscar", "priya", "rosa", "sven", "tara", "uma",
]
WORDS = [
    "hello", "meeting", "tomorrow", "photo", "thanks", "great", "release", "build", "server", "group",
    "message", "link", "file", "news", "update", "please", "check", "review", "coffee", "weekend",
    "travel", "music", "code", "privacy", "simplex", "network", "relay", "channel", "admin", "question",
]
GROUP_WORDS = [
    "italian", "food", "privacy", "dev", "music", "cali", "salinas", "books", "chess", "hiking",
    "news", "crypto", "linux", "android", "ios", "design", "art", "photo", "travel", "family",
]


def ts(us):
    t = EPOCH + datetime.timedelta(microseconds=us)
    s = t.strftime("%Y-%m-%d %H:%M:%S")
    return s if t.microsecond == 0 else s + (".%06d" % t.microsecond).rstrip("0")


def b64url(b):
    return base64.urlsafe_b64encode(b).decode()


def contact_link(b):
    dh = b64url(bytes.fromhex("302a300506032b656e032100") + b[:32])
    queue = "smp://%s@smp%d.simplex.im/%s#/?v=1-4&dh=%s&q=c" % (b64url(b[32:64]), b[64] % 9 + 1, b64url(b[65:89]), urllib.parse.quote(dh, safe=""))
    return ("simplex:/contact#/?v=6-8&smp=" + urllib.parse.quote(queue, safe="")).encode()


def msg_body(shared, text):
    return json.dumps({"v": "1-23", "msgId": b64url(shared), "event": "x.msg.new", "params": {"content": {"type": "text", "text": text}}}, separators=(",", ":")).encode()


def png_data_uri(rng, w):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    rows = b"".join(b"\x00" + rng.randbytes(3 * w) for _ in range(w))
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, w, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")
    return "data:image/png;base64," + base64.b64encode(png).decode()


def allocate(rng, n, total, forced, weights_mult):
    counts = {}
    remaining = total - sum(forced.values())
    free = [i for i in range(n) if i not in forced]
    w = {i: rng.lognormvariate(0.0, 1.6) * weights_mult(i) for i in free}
    capped = set()
    for _ in range(50):
        active = [i for i in free if i not in capped]
        rem = remaining - sum(counts.get(i, 0) for i in capped)
        sw = sum(w[i] for i in active)
        changed = False
        for i in active:
            c = max(1, int(round(rem * w[i] / sw)))
            if c >= MAX_CHAT_ITEMS:
                c = MAX_CHAT_ITEMS
                capped.add(i)
                changed = True
            counts[i] = c
        if not changed:
            break
    diff = remaining - sum(counts[i] for i in free)
    order = sorted([i for i in free if i not in capped], key=lambda i: -counts[i])
    k = 0
    while diff != 0:
        i = order[k % len(order)]
        step = 1 if diff > 0 else -1
        if 1 <= counts[i] + step <= MAX_CHAT_ITEMS:
            counts[i] += step
            diff -= step
        k += 1
    counts.update(forced)
    assert sum(counts.values()) == total
    return counts


def build(rng):
    t0 = time.time()
    d = {}
    now_s = ts(NOW_US)
    created_s = ts(START_US - 10 * DAY_US)

    ldn_counter = {}
    display_names = []

    def new_ldn(base):
        n = ldn_counter.get(base, 0)
        ldn_counter[base] = n + 1
        ldn = base if n == 0 else "%s_%d" % (base, n)
        display_names.append((1, ldn, base, n, created_s, created_s))
        return ldn

    contact_profiles = []
    img_rng = random.Random(SEED + 1)

    def new_profile(pid, name, short_descr=None):
        image = png_data_uri(img_rng, img_rng.randint(48, 54)) if pid == 1 or img_rng.random() < PROFILE_IMAGE_SHARE else None
        contact_profiles.append((pid, name.capitalize(), name.capitalize() + " " + rng.choice(NAMES).capitalize(), "{}", created_s, created_s, 1, "", short_descr, image))

    user_ldn = new_ldn("alice")
    new_profile(1, "alice")
    users =[(1, 1, user_ldn, 1, created_s, created_s, 1, 1, 0, 0, 0)]

    contacts = []
    contact_ids = list(range(2, 2 + N_CONTACTS))
    contact_name = {}
    profile_id = 1
    contact_profile_of = {}
    for cid in contact_ids:
        profile_id += 1
        name = rng.choice(NAMES)
        new_profile(profile_id, name, rng.choice([None, None, "about " + rng.choice(WORDS)]))
        ldn = new_ldn(name)
        contact_name[cid] = ldn
        contact_profile_of[cid] = profile_id
    contact_meta = {}
    for cid in contact_ids:
        r = rng.random()
        enable_ntfs = None if r < 0.8 else (1 if r < 0.9 else 0)
        deleted = 1 if rng.random() < 0.02 else 0
        favorite = 1 if rng.random() < 0.05 else 0
        unread_chat = 1 if rng.random() < 0.01 else 0
        contact_meta[cid] = (enable_ntfs, deleted, favorite, unread_chat)

    groups_meta = {}
    group_ids = list(range(1, 1 + N_GROUPS))
    group_profiles = []
    group_ldn = {}
    for gid in group_ids:
        name = rng.choice(GROUP_WORDS) + "_" + rng.choice(GROUP_WORDS)
        ldn = new_ldn(name)
        group_ldn[gid] = ldn
        image = png_data_uri(img_rng, img_rng.randint(48, 54)) if img_rng.random() < GROUP_IMAGE_SHARE else None
        group_profiles.append((gid, name, name.replace("_", " ").title(), "{}", created_s, created_s, 1, "Group about " + rng.choice(WORDS), None, image))
        r = rng.random()
        enable_ntfs = None if r < 0.6 else (1 if r < 0.75 else (0 if r < 0.9 else 2))
        favorite = 1 if rng.random() < 0.05 else 0
        user_role = "owner" if rng.random() < 0.1 else ("admin" if rng.random() < 0.15 else "member")
        if gid in BIG_GROUPS:
            user_role = "admin"
        groups_meta[gid] = {"enable_ntfs": enable_ntfs, "favorite": favorite, "user_role": user_role}

    gm_rows = []
    group_members_of = {}
    membership_of = {}
    member_ids_used = set()
    next_gm = [1]

    def alloc_gm(gid, k):
        if gid == TYPICAL_GROUP:
            return GROUP17_MEMBER_ID0 + k
        while GROUP17_MEMBER_ID0 <= next_gm[0] <= GROUP17_MEMBER_ID0 + BIG_GROUP_MEMBERS:
            next_gm[0] = GROUP17_MEMBER_ID0 + BIG_GROUP_MEMBERS + 1
        v = next_gm[0]
        next_gm[0] += 1
        return v

    def rand_member_id():
        while True:
            b = rng.randbytes(12)
            if b not in member_ids_used and b != TYPICAL_MEMBER_ID:
                member_ids_used.add(b)
                return b

    statuses = [("connected", 0.86), ("announced", 0.03), ("introduced", 0.02), ("intro-inv", 0.01), ("removed", 0.04), ("left", 0.03), ("unknown", 0.01)]

    def pick_status():
        r = rng.random()
        acc = 0.0
        for s, p in statuses:
            acc += p
            if r < acc:
                return s
        return "connected"

    group_order = [TYPICAL_GROUP] + [g for g in group_ids if g != TYPICAL_GROUP]
    for gid in group_order:
        n = BIG_GROUP_MEMBERS if gid in BIG_GROUPS else rng.randint(5, 30)
        user_index = rng.randint(0, 2) if gid != TYPICAL_GROUP else 1
        rows = []
        idx = 0
        for k in range(n + 1):
            gmid = alloc_gm(gid, k)
            if k == user_index:
                membership_of[gid] = gmid
                rows.append({
                    "group_member_id": gmid, "group_id": gid, "member_id": rand_member_id(),
                    "member_role": groups_meta[gid]["user_role"], "member_category": "user", "member_status": "connected",
                    "local_display_name": user_ldn, "contact_profile_id": 1, "contact_id": 1, "index_in_group": idx,
                    "removed_at": None, "invited_by_group_member_id": None, "invited_via_group_member_id": None, "relay_link": None,
                })
            else:
                if gid == TYPICAL_GROUP and gmid == TYPICAL_MEMBER:
                    member_id = TYPICAL_MEMBER_ID
                    status = "connected"
                elif gid == TYPICAL_GROUP and gmid == TYPICAL_UNKNOWN_MEMBER:
                    member_id = rand_member_id()
                    status = "unknown"
                else:
                    member_id = rand_member_id()
                    status = pick_status()
                if rng.random() < 0.15:
                    cid = rng.choice(contact_ids)
                    ldn = contact_name[cid]
                    cpid = contact_profile_of[cid]
                else:
                    cid = None
                    profile_id += 1
                    name = rng.choice(NAMES)
                    new_profile(profile_id, name)
                    ldn = new_ldn(name)
                    cpid = profile_id
                r = rng.random()
                role = "owner" if (k == 0 and rng.random() < 0.5) else ("admin" if r < 0.02 else ("moderator" if r < 0.04 else ("observer" if r < 0.06 else "member")))
                category = "host" if k == 0 else ("pre" if k < user_index else "post")
                removed_at = ts(NOW_US - rng.randint(2, 300) * DAY_US) if status == "removed" else None
                rows.append({
                    "group_member_id": gmid, "group_id": gid, "member_id": member_id,
                    "member_role": role, "member_category": category, "member_status": status,
                    "local_display_name": ldn, "contact_profile_id": cpid, "contact_id": cid, "index_in_group": idx,
                    "removed_at": removed_at, "invited_by_group_member_id": None, "invited_via_group_member_id": None, "relay_link": None,
                })
            idx += 1
        group_members_of[gid] = [r["group_member_id"] for r in rows if r["member_category"] != "user"]
        for r in rows:
            if r["member_category"] != "user" and rng.random() < 0.2:
                r["invited_by_group_member_id"] = rng.choice(group_members_of[gid])
        if gid == TYPICAL_GROUP:
            for r in rows[200:203]:
                r["invited_via_group_member_id"] = TYPICAL_MEMBER
        gm_rows.extend(rows)

    channel_groups = [g for g in group_ids if g not in BIG_GROUPS][:5]
    by_gid_rows = {}
    for r in gm_rows:
        by_gid_rows.setdefault(r["group_id"], []).append(r)
    for gid in channel_groups:
        for r in by_gid_rows[gid][1:3]:
            if r["member_category"] != "user":
                r["member_role"] = "relay"
                r["relay_link"] = ("https://smp%d.simplex.im/r#%s" % (rng.randint(1, 9), b64url(hashlib.sha256(rng.randbytes(8)).digest()).rstrip("="))).encode()
        groups_meta[gid]["use_relays"] = 1
    for r in gm_rows:
        if not groups_meta[r["group_id"]].get("use_relays"):
            r["removed_at"] = None

    for r in gm_rows:
        r["member_via"] = None
    candidates = [r for r in gm_rows if r["member_category"] != "user"]
    via_rows = rng.sample(candidates, VIA_MEMBERS)
    member_id_of = {r["group_member_id"]: r["member_id"] for r in gm_rows}
    for i, r in enumerate(via_rows):
        if i % 2 == 0:
            r["member_via"] = member_id_of[membership_of[r["group_id"]]]
        else:
            others = [g for g in group_members_of[r["group_id"]] if g != r["group_member_id"]]
            r["member_via"] = member_id_of[rng.choice(others)]

    gm_cols =["group_member_id", "group_id", "member_id", "member_role", "member_category", "member_status", "user_id",
               "local_display_name", "contact_profile_id", "contact_id", "created_at", "updated_at", "show_messages",
               "invited_by_group_member_id", "peer_chat_min_version", "peer_chat_max_version", "index_in_group",
               "removed_at", "invited_via_group_member_id", "relay_link", "member_pub_key", "member_via"]
    gm_tuples = []
    for r in gm_rows:
        gm_tuples.append((r["group_member_id"], r["group_id"], r["member_id"], r["member_role"], r["member_category"], r["member_status"], 1,
                          r["local_display_name"], r["contact_profile_id"], r["contact_id"], created_s, created_s, 1,
                          r["invited_by_group_member_id"], 1, 16, r["index_in_group"],
                          r["removed_at"], r["invited_via_group_member_id"], r["relay_link"], bytes.fromhex("302a300506032b6570032100") + rng.randbytes(32), r["member_via"]))
    print("members", len(gm_tuples), "profiles", len(contact_profiles), "t", round(time.time() - t0, 1), flush=True)

    # chats and item counts
    direct_counts = allocate(rng, N_CONTACTS, DIRECT_ITEMS, {TYPICAL_CONTACT - 2: 5000}, lambda i: 1.0)
    big_idx = {g - 1 for g in BIG_GROUPS}
    group_counts = allocate(rng, N_GROUPS, GROUP_ITEMS, {TYPICAL_GROUP - 1: MAX_CHAT_ITEMS}, lambda i: 8.0 if i in big_idx else 1.0)
    chats = []
    for i in range(N_CONTACTS):
        chats.append(("d", contact_ids[i], direct_counts[i]))
    for i in range(N_GROUPS):
        chats.append(("g", group_ids[i], group_counts[i]))
    chats.append(("l", 1, LOCAL_ITEMS))

    text_pool = []
    for _ in range(5000):
        n = max(1, min(60, int(rng.lognormvariate(2.3, 0.8))))
        text_pool.append(" ".join(rng.choice(WORDS) for _ in range(n)))

    tag_choices = [("text", 0.80), ("image", 0.07), ("link", 0.05), ("file", 0.02), ("voice", 0.03), ("video", 0.02), ("report", 0.002)]

    def pick_tag(allow_report):
        r = rng.random()
        acc = 0.0
        for t, p in tag_choices:
            if t == "report" and not allow_report:
                continue
            acc += p
            if r < acc:
                return t
        return "text"

    items = []
    for kind, cid, n in chats:
        span_start = START_US + int(rng.random() * 600 * DAY_US)
        span_end = NOW_US - int(rng.expovariate(1.0 / (5 * DAY_US)))
        if span_end <= span_start:
            span_end = span_start + DAY_US
        if kind == "g" and cid == TYPICAL_GROUP:
            span_start, span_end = START_US, NOW_US - 60 * 1_000_000
        if kind == "d" and cid == TYPICAL_CONTACT:
            span_start, span_end = START_US + 100 * DAY_US, NOW_US - 3600 * 1_000_000
        tss = sorted(rng.randint(span_start, span_end) for _ in range(n))
        if kind == "g":
            senders = group_members_of[cid]
            weights = [1.0 / ((k + 1) ** 1.1) for k in range(len(senders))]
            if cid == TYPICAL_GROUP:
                senders = [TYPICAL_MEMBER] + [s for s in senders if s != TYPICAL_MEMBER]
            sender_list = rng.choices(senders, weights=weights[: len(senders)], k=n)
            admin = groups_meta[cid]["user_role"] in ("admin", "owner")
        for k, t_us in enumerate(tss):
            it = {"kind": kind, "chat": cid, "ts": t_us}
            if kind == "l":
                it["sent"] = 1
                it["event"] = False
            elif kind == "d":
                it["sent"] = 1 if rng.random() < 0.4 else 0
                it["event"] = rng.random() < 0.01
            else:
                it["sent"] = 1 if rng.random() < 0.08 else 0
                it["event"] = (not it["sent"]) and rng.random() < 0.03
                it["member"] = None if it["sent"] else sender_list[k]
                scope = None
                if admin and rng.random() < 0.005:
                    scope = rng.choice(group_members_of[cid])
                    if not it["sent"]:
                        it["member"] = scope
                it["scope"] = scope
            it["tag"] = None if it["event"] else pick_tag(kind == "g" and not it["sent"])
            items.append(it)
    if True:
        g17 = [it for it in items if it["kind"] == "g" and it["chat"] == TYPICAL_GROUP]
        for it in rng.sample(g17, 100):
            it["scope"] = TYPICAL_MEMBER
            if not it["sent"]:
                it["member"] = TYPICAL_MEMBER
    full_delete_items = int(os.environ.get("FULL_DELETE_ITEMS", "0"))
    fd_group = fd_member = fd_relay = None
    if full_delete_items:
        received = {}
        for it in items:
            if it["kind"] == "g" and it["member"] is not None and it.get("scope") is None:
                received.setdefault(it["chat"], []).append(it)
        fd_group = max((g for g in received if groups_meta[g]["user_role"] == "owner"), key=lambda g: len(received[g]))
        fd_rows = [r for r in gm_rows if r["group_id"] == fd_group and r["member_category"] != "user"]
        fd_member = next(r["group_member_id"] for r in fd_rows if r["member_status"] == "connected" and r["member_role"] == "member")
        for it in received[fd_group][-full_delete_items:]:
            it["member"] = fd_member
        relays = {r["group_member_id"] for r in fd_rows if r["group_member_id"] != fd_member}
        relays = set(sorted(relays)[:2])
        fd_relay = min(relays)
        gm_tuples = [t[:3] + ("relay",) + t[4:19] + (("https://smp1.simplex.im/r#%s" % b64url(hashlib.sha256(b"relay %d" % t[0]).digest()).rstrip("=")).encode(),) + t[20:] if t[0] in relays else t for t in gm_tuples]
        groups_meta[fd_group]["use_relays"] = 1
        fd_items = sum(1 for it in items if it["kind"] == "g" and it["chat"] == fd_group and it["member"] == fd_member)
        print("full delete: group", fd_group, "member", fd_member, "items", fd_items, "relays", sorted(relays), flush=True)
    authors = {it["member"] for it in items if it["kind"] == "g" and it["member"] is not None}
    gm_tuples = [t if t[17] is None or t[0] not in authors else t[:17] + (None,) + t[18:] for t in gm_tuples]
    print("removed members with removed_at", sum(t[17] is not None for t in gm_tuples), flush=True)
    print("items generated", len(items), "t", round(time.time() - t0, 1), flush=True)

    # unread: last k received non-event items per chat
    per_chat = {}
    for it in items:
        if it["kind"] != "l" and not it["sent"] and not it["event"]:
            per_chat.setdefault((it["kind"], it["chat"]), []).append(it)
    target = int(TOTAL_ITEMS * UNREAD_SHARE)
    wts = {}
    for key, lst in per_chat.items():
        if key == ("d", TYPICAL_CONTACT) or key == ("g", TYPICAL_GROUP):
            r = 0.6
        else:
            r = 0.0 if rng.random() < 0.6 else rng.uniform(0.2, 1.0)
        wts[key] = len(lst) * r
    sw = sum(wts.values())
    unread_k = {key: min(len(per_chat[key]), int(round(target * w / sw))) for key, w in wts.items()}
    diff = target - sum(unread_k.values())
    keys = sorted(unread_k, key=lambda k: -wts[k])
    j = 0
    while diff != 0:
        key = keys[j % len(keys)]
        if diff > 0 and unread_k[key] < len(per_chat[key]):
            unread_k[key] += 1
            diff -= 1
        elif diff < 0 and unread_k[key] > 0:
            unread_k[key] -= 1
            diff += 1
        j += 1
    for key, lst in per_chat.items():
        lst.sort(key=lambda it: it["ts"])
        k = unread_k[key]
        for it in lst[len(lst) - k:] if k else []:
            it["unread"] = True

    items.sort(key=lambda it: (it["ts"], it["kind"], it["chat"]))
    print("items sorted", "t", round(time.time() - t0, 1), flush=True)

    # original ts
    group_rcv = [i for i, it in enumerate(items) if it["kind"] == "g" and not it["sent"] and not it["event"]]
    g17_rcv = [i for i in group_rcv if items[i]["chat"] == TYPICAL_GROUP]
    orig_idx = set(rng.sample(g17_rcv, 20)) | set(rng.sample(group_rcv, ORIGINAL_TS_ITEMS - 20))
    while len(orig_idx) < ORIGINAL_TS_ITEMS:
        orig_idx.add(rng.choice(group_rcv))

    contact_conn = {}
    conn_rows = []
    conn_id = 0
    for cid in contact_ids:
        conn_id += 1
        contact_conn[cid] = conn_id
        conn_rows.append((conn_id, rng.randbytes(16), 0, "ready", "contact", cid, None, created_s, 1, created_s, 1, 16, 0))
    member_conn = {}
    for r in gm_rows:
        if r["member_category"] != "user" and r["member_status"] in ("connected", "announced", "introduced", "intro-inv") and rng.random() < 0.7:
            conn_id += 1
            member_conn[r["group_member_id"]] = conn_id
            conn_rows.append((conn_id, rng.randbytes(16), 0, "ready", "member", None, r["group_member_id"], created_s, 1, created_s, 1, 16, 0))

    chat_total = {}
    for it in items:
        key = (it["kind"], it["chat"])
        chat_total[key] = chat_total.get(key, 0) + 1
    chat_seen = {}
    tiny_image = png_data_uri(img_rng, 1)

    messages = []
    ci_messages = []
    ci_rows = []
    files = []
    last_ts = {}
    msg_id = 0
    file_id = 0
    chat_item_id = 0
    sent_member_left = 500
    quote_done = False
    for i, it in enumerate(items):
        chat_item_id += 1
        kind = it["kind"]
        sent = it["sent"]
        t_us = it["ts"]
        t_s = ts(t_us)
        shared = rng.randbytes(12)
        if not quote_done and kind == "g" and it["chat"] == TYPICAL_GROUP and it.get("member") == TYPICAL_MEMBER and not sent:
            shared = TYPICAL_QUOTED_SHARED_MSG_ID
            quote_done = True
        tag = it["tag"]
        key = (kind, it["chat"])
        chat_seen[key] = chat_seen.get(key, 0) + 1
        recent = chat_seen[key] > chat_total[key] - PREVIEW_ITEMS
        unread = it.get("unread", False)
        if kind == "l":
            status = "snd_new"
            ct_tag = "sndMsgContent"
        elif sent:
            status = "snd_rcvd ok complete" if rng.random() < 0.7 else "snd_sent complete"
            ct_tag = "sndMsgContent" if not it["event"] else "sndGroupEvent"
        else:
            status = "rcv_new" if unread else "rcv_read"
            ct_tag = ("rcvGroupEvent" if kind == "g" else "rcvDirectEvent") if it["event"] else "rcvMsgContent"
        text = text_pool[rng.randrange(len(text_pool))]
        if it["event"]:
            if kind == "g":
                event = {"memberConnected": {}}
            else:
                ct_tag = "sndConnEvent" if sent else "rcvConnEvent"
                event = {"pqEnabled": {"enabled": True}}
            content = json.dumps({ct_tag: {ct_tag: event}}, separators=(",", ":"))
            text = "connected"
        else:
            mc = {"type": tag if tag != "report" else "report", "text": text}
            if tag in ("image", "video", "link"):
                image = png_data_uri(img_rng, img_rng.randint(40, 56)) if recent else tiny_image
                if tag == "link":
                    mc["preview"] = {"uri": "https://example.com/%d" % chat_item_id, "title": text[:40], "description": text, "image": image}
                else:
                    mc["image"] = image
            if tag in ("video", "voice"):
                mc["duration"] = img_rng.randint(1, 300)
            if tag == "report":
                mc["reason"] = "spam"
            content = json.dumps({ct_tag: {"msgContent": mc}}, separators=(",", ":"))
        priority = 0
        if not sent and not it["event"] and kind != "l":
            r = rng.random()
            if r < SILENT_SHARE:
                priority = -1
            elif kind == "g" and r < SILENT_SHARE + HIGH_SHARE:
                priority = 1
        contact_id = it["chat"] if kind == "d" else None
        group_id = it["chat"] if kind == "g" else None
        note_folder_id = 1 if kind == "l" else None
        gmid = it.get("member") if kind == "g" else None
        if kind == "g" and sent and sent_member_left > 0 and rng.random() < 0.01:
            gmid = membership_of[group_id]
            sent_member_left -= 1
        scope = it.get("scope") if kind == "g" else None
        scope_tag = "member_support" if scope is not None else None
        user_mention = 1 if (kind == "g" and not sent and not it["event"] and rng.random() < 0.01) else 0
        has_link = 1 if (tag == "link" or (tag == "text" and rng.random() < 0.03)) else 0
        item_viewed = 1 if (not it["event"] and (sent or not unread)) else 0
        item_deleted = 1 if rng.random() < 0.01 else 0
        include_in_history = 1 if (kind == "g" and not it["event"]) else 0
        created_by = None
        fd_item = fd_member is not None and gmid == fd_member and group_id == fd_group and not it["event"]
        if fd_item:
            msg_id += 1
            created_by = msg_id
            messages.append((msg_id, 0, "x.msg.new", msg_body(shared, text), now_s, now_s, None, group_id, shared, gmid, t_s, fd_relay))
            ci_messages.append((chat_item_id, msg_id, t_s, t_s))
        elif t_us >= RECENT_MSG_US and kind != "l":
            msg_id += 1
            created_by = msg_id
            messages.append((msg_id, sent, "x.msg.new", msg_body(shared, text), t_s, t_s,
                             contact_conn.get(contact_id) if kind == "d" else None, group_id, shared, gmid if (kind == "g" and not sent) else None, t_s, None))
        orig_ts = None
        item_ts_s = t_s
        if i in orig_idx:
            orig_ts = t_s
            item_ts_s = ts(min(NOW_US - 1_000_000, t_us + rng.randint(3600, 30 * 86400) * 1_000_000))
        ci_rows.append((chat_item_id, 1, contact_id, group_id, gmid, created_by, sent, item_ts_s, item_deleted, content, text, t_s, t_s,
                        status, shared, ct_tag, note_folder_id, tag, include_in_history, user_mention, scope_tag, scope,
                        has_link, item_viewed, priority, orig_ts, fd_relay if fd_item else None))
        last_ts[key] = max(last_ts.get(key, ""), item_ts_s)
        if tag in ("image", "file", "voice", "video"):
            file_id += 1
            ext = {"image": "jpg", "file": "pdf", "voice": "m4a", "video": "mp4"}[tag]
            files.append((file_id, contact_id, group_id, "file_%d.%s" % (file_id, ext), rng.randint(10_000, 20_000_000), 8192, t_s, 1,
                          chat_item_id, t_s, "snd_complete" if sent else "rcv_complete", "xftp", "file_%d.%s" % (file_id, ext)))
    assert quote_done
    print("rows built", len(ci_rows), "messages", len(messages), "item messages", len(ci_messages), "files", len(files), "t", round(time.time() - t0, 1), flush=True)

    spare = []
    for k in range(SPARE_MESSAGES):
        mid = SPARE_MESSAGE_ID0 + k
        shared = rng.randbytes(12)
        spare.append((mid, 0, "x.msg.new", msg_body(shared, text_pool[k % len(text_pool)]), now_s, now_s, None, TYPICAL_GROUP, shared, TYPICAL_MEMBER, now_s, None))
    messages.extend(spare)

    group_msgs = {}
    for m in messages[:msg_id]:
        if m[7] is not None and m[9] is not None:
            group_msgs.setdefault(m[7], []).append((m[0], m[9]))
    admin_groups = [g for g in group_ids if groups_meta[g]["user_role"] in ("admin", "owner") and g in group_msgs]
    big_admin = [g for g in BIG_GROUPS if g in group_msgs]
    tasks = []
    for tid in range(1, DELIVERY_TASKS + 1):
        gid = rng.choice(big_admin) if rng.random() < 0.7 else rng.choice(admin_groups)
        mid, sender = rng.choice(group_msgs[gid])
        r = rng.random()
        status = "processed" if r < 0.95 else "error"
        if rng.random() < 0.95:
            ws, tagj, incl, sup = "group", "delivery_job", rng.choice([0, 1]), None
        else:
            ws, tagj, incl, sup = "member_support", None, None, rng.choice(group_members_of[gid])
        upd = 1 if rng.random() < 0.05 else 0
        t_s = ts(NOW_US - rng.randint(0, 7 * 86400) * 1_000_000)
        tasks.append((tid, gid, ws, tagj, incl, sup, sender, mid, 0, status, 1 if status == "error" else 0, t_s, t_s, upd))

    contacts_rows = [(1, 1, 1, user_ldn, 1, created_s, created_s, None, 0, 0, "{}", created_s, 0, 0, "active")]
    for cid in contact_ids:
        en, deleted, fav, ur = contact_meta[cid]
        chat_ts = last_ts.get(("d", cid), created_s)
        contacts_rows.append((cid, contact_profile_of[cid], 1, contact_name[cid], 0, created_s, created_s, en, ur, 1, "{}", chat_ts, deleted, fav, "active"))

    pred = {"rejected": 0, "removed": 0, "left": 0, "deleted": 0, "unknown": 0, "invited": 0, "pending_approval": 0, "pending_review": 0,
            "introduced": 1, "intro-inv": 1, "accepted": 1, "announced": 1, "connected": 1, "complete": 1, "creator": 1}
    summary = {}
    max_idx = {}
    for r in gm_rows:
        if pred.get(r["member_status"], 0) == 1:
            summary[r["group_id"]] = summary.get(r["group_id"], 0) + 1
        max_idx[r["group_id"]] = max(max_idx.get(r["group_id"], 0), r["index_in_group"])
    groups_rows = []
    for gid in group_ids:
        m = groups_meta[gid]
        bx = TYPICAL_BUSINESS_XCONTACT_ID if gid == 250 else None
        bchat = "business" if gid == 250 else None
        groups_rows.append((gid, 1, group_ldn[gid], gid, created_s, created_s, m["enable_ntfs"], 0, last_ts.get(("g", gid), created_s), m["favorite"],
                            bx, bchat, summary.get(gid, 0), max_idx[gid] + 1, m.get("use_relays", 0), 0, ""))

    ucl = [(1, contact_link(rng.randbytes(200)), "", created_s, 1, created_s, None, None)]
    owned = [g for g in group_ids if groups_meta[g]["user_role"] in ("admin", "owner")][:60]
    for k, gid in enumerate(owned):
        b = rng.randbytes(200)
        ucl.append((k + 2, contact_link(b), "gl_%d" % gid, created_s, 1, created_s, gid, b[89:105]))
    link_rng = random.Random(SEED + 2)
    for gid in group_ids:
        if groups_meta[gid].get("use_relays") and groups_meta[gid]["user_role"] == "owner" and gid not in owned:
            b = link_rng.randbytes(105)
            ucl.append((len(ucl) + 1, contact_link(b), "gl_%d" % gid, created_s, 1, created_s, gid, b[89:105]))
    conn_rows = [r + (None,) for r in conn_rows]
    for u in ucl:
        if u[6] is not None:
            conn_id += 1
            conn_rows.append((conn_id, rng.randbytes(16), 0, "new", "user_contact", None, None, created_s, 1, created_s, 1, 16, 0, u[0]))

    regs = []
    for k, gid in enumerate(owned[:40]):
        owner = group_members_of[gid][0]
        cid = contact_ids[k % len(contact_ids)]
        regs.append((k + 1, gid, k + 1, cid, owner, "active", k % 2, created_s, created_s))

    d["users"] = (["user_id", "contact_id", "local_display_name", "active_user", "created_at", "updated_at", "agent_user_id", "show_ntfs", "send_rcpts_contacts", "send_rcpts_small_groups", "active_order"], users)
    d["display_names"] = (["user_id", "local_display_name", "ldn_base", "ldn_suffix", "created_at", "updated_at"], display_names)
    d["contact_profiles"] = (["contact_profile_id", "display_name", "full_name", "properties", "created_at", "updated_at", "user_id", "local_alias", "short_descr", "image"], contact_profiles)
    d["contacts"] = (["contact_id", "contact_profile_id", "user_id", "local_display_name", "is_user", "created_at", "updated_at", "enable_ntfs", "unread_chat", "contact_used", "user_preferences", "chat_ts", "deleted", "favorite", "contact_status"], contacts_rows)
    d["note_folders"] = (["note_folder_id", "user_id", "created_at", "updated_at", "chat_ts", "favorite", "unread_chat"], [(1, 1, created_s, created_s, last_ts.get(("l", 1), created_s), 0, 0)])
    d["group_profiles"] = (["group_profile_id", "display_name", "full_name", "properties", "created_at", "updated_at", "user_id", "description", "short_descr", "image", "preferences"],
                           [p + ('{"fullDelete":{"enable":"on"}}' if p[0] == fd_group else None,) for p in group_profiles])
    d["groups"] = (["group_id", "user_id", "local_display_name", "group_profile_id", "created_at", "updated_at", "enable_ntfs", "unread_chat", "chat_ts", "favorite", "business_xcontact_id", "business_chat", "summary_current_members_count", "member_index", "use_relays", "creating_in_progress", "local_alias"], groups_rows)
    d["group_members"] = (gm_cols, gm_tuples)
    d["connections"] = (["connection_id", "agent_conn_id", "conn_level", "conn_status", "conn_type", "contact_id", "group_member_id", "created_at", "user_id", "updated_at", "peer_chat_min_version", "peer_chat_max_version", "to_subscribe", "user_contact_link_id"], conn_rows)
    d["messages"] = (["message_id", "msg_sent", "chat_msg_event", "msg_body", "created_at", "updated_at", "connection_id", "group_id", "shared_msg_id", "author_group_member_id", "broker_ts", "forwarded_by_group_member_id"], messages)
    d["chat_items"] = (["chat_item_id", "user_id", "contact_id", "group_id", "group_member_id", "created_by_msg_id", "item_sent", "item_ts", "item_deleted", "item_content", "item_text", "created_at", "updated_at",
                        "item_status", "shared_msg_id", "item_content_tag", "note_folder_id", "msg_content_tag", "include_in_history", "user_mention", "group_scope_tag", "group_scope_group_member_id",
                        "has_link", "item_viewed", "item_priority", "item_original_ts", "forwarded_by_group_member_id"], ci_rows)
    d["chat_item_messages"] = (["chat_item_id", "message_id", "created_at", "updated_at"], ci_messages)
    d["files"] = (["file_id", "contact_id", "group_id", "file_name", "file_size", "chunk_size", "created_at", "user_id", "chat_item_id", "updated_at", "ci_file_status", "protocol", "file_path"], files)
    d["delivery_tasks"] = (["delivery_task_id", "group_id", "worker_scope", "job_scope_spec_tag", "job_scope_include_pending", "job_scope_support_gm_id", "sender_group_member_id", "message_id", "message_from_channel", "task_status", "failed", "created_at", "updated_at", "update_notification"], tasks)
    d["group_member_status_predicates"] = (["member_status", "current_member"], sorted(pred.items()))
    d["connections_sync"] = (["connections_sync_id", "should_sync", "last_sync_ts"], [(1, 1, None)])
    d["user_contact_links"] = (["user_contact_link_id", "conn_req_contact", "local_display_name", "created_at", "user_id", "updated_at", "group_id", "group_link_id"], ucl)
    d["sx_directory_group_regs"] = (["group_reg_id", "group_id", "user_group_reg_id", "contact_id", "owner_member_id", "group_reg_status", "group_promoted", "created_at", "updated_at"], regs)
    print("data ready t", round(time.time() - t0, 1), flush=True)
    return d


DIRECTORY_SQL = """
CREATE TABLE sx_directory_group_regs(
  group_reg_id INTEGER PRIMARY KEY AUTOINCREMENT,
  group_id INTEGER NOT NULL REFERENCES groups ON UPDATE RESTRICT ON DELETE CASCADE,
  user_group_reg_id INTEGER NOT NULL,
  contact_id INTEGER NOT NULL REFERENCES contacts(contact_id) ON UPDATE RESTRICT ON DELETE CASCADE,
  owner_member_id INTEGER REFERENCES group_members(group_member_id) ON UPDATE RESTRICT ON DELETE CASCADE,
  group_reg_status TEXT NOT NULL,
  group_promoted INTEGER NOT NULL,
  created_at TEXT NOT NULL DEFAULT(datetime('now')),
  updated_at TEXT NOT NULL DEFAULT(datetime('now'))
);
"""
DIRECTORY_INDEXES = [
    "CREATE UNIQUE INDEX idx_sx_directory_group_regs_group_id ON sx_directory_group_regs(group_id);",
    "CREATE UNIQUE INDEX idx_sx_directory_group_regs_owner_member_id ON sx_directory_group_regs(owner_member_id);",
    "CREATE UNIQUE INDEX idx_sx_directory_group_regs_owner_contact_id_user_group_reg_id ON sx_directory_group_regs(contact_id, user_group_reg_id);",
]


def split_schema(path):
    stmts = []
    buf = ""
    for line in open(path):
        buf += line
        if sqlite3.complete_statement(buf):
            stmts.append(buf.strip())
            buf = ""
    assert buf.strip() == "", buf
    tables, indexes, triggers = [], [], []
    for s in stmts:
        head = s.split("(")[0].upper()
        if head.startswith("CREATE TABLE SQLITE_SEQUENCE"):
            continue
        if s.upper().startswith("CREATE TABLE"):
            tables.append(s)
        elif s.upper().startswith("CREATE INDEX") or s.upper().startswith("CREATE UNIQUE INDEX"):
            indexes.append(s)
        elif s.upper().startswith("CREATE TRIGGER"):
            triggers.append(s)
        else:
            raise SystemExit("unknown statement: " + s[:80])
    return tables, indexes, triggers


def write_db(path, schema_path, data, variant, migrations=()):
    if os.path.exists(path):
        os.remove(path)
    t0 = time.time()
    db = sqlite3.connect(path, isolation_level=None)
    db.execute("PRAGMA auto_vacuum = FULL")
    db.execute("PRAGMA foreign_keys = OFF")
    tables, indexes, triggers = split_schema(schema_path)
    db.execute("BEGIN")
    for s in tables:
        db.execute(s)
    db.execute(DIRECTORY_SQL)
    db.executemany("INSERT INTO migrations (name, ts) VALUES (?, ?)", ((m, ts(START_US)) for m in migrations))
    db.execute("COMMIT")
    dropped = {}
    db.execute("BEGIN")
    for table, (cols, rows) in data.items():
        have = [r[1] for r in db.execute("PRAGMA table_info(%s)" % table)]
        missing = [c for c in cols if c not in have]
        if variant == "master":
            assert set(missing) == HEAD_ONLY.get(table, set()), (table, missing)
        elif variant == "app":
            assert set(missing) <= HEAD_ONLY.get(table, set()), (table, missing)
        else:
            assert missing == [], (table, missing)
        keep = [i for i, c in enumerate(cols) if c in have]
        dropped[table] = missing
        sql = "INSERT INTO %s (%s) VALUES (%s)" % (table, ", ".join(cols[i] for i in keep), ", ".join("?" for _ in keep))
        if len(keep) == len(cols):
            db.executemany(sql, rows)
        else:
            db.executemany(sql, (tuple(r[i] for i in keep) for r in rows))
    db.execute("COMMIT")
    print(variant, "rows inserted t", round(time.time() - t0, 1), flush=True)
    for s in indexes + DIRECTORY_INDEXES:
        db.execute(s)
    for s in triggers:
        db.execute(s)
    print(variant, "indexes and triggers t", round(time.time() - t0, 1), flush=True)
    av = db.execute("PRAGMA auto_vacuum").fetchone()[0]
    ic = db.execute("PRAGMA integrity_check").fetchall()
    db.close()
    return {"dropped_columns": dropped, "auto_vacuum": av, "integrity_check": ic[:3], "indexes": len(indexes), "triggers": len(triggers), "seconds": round(time.time() - t0, 1)}


def main():
    rng = random.Random(SEED)
    data = build(rng)
    digest = hashlib.sha256()
    for table in sorted(data):
        cols, rows = data[table]
        digest.update(table.encode())
        digest.update(repr(cols).encode())
        for r in rows:
            digest.update(repr(r).encode())
    info = {"seed": SEED, "data_sha256": digest.hexdigest(), "row_counts": {t: len(v[1]) for t, v in data.items()}}
    print(json.dumps(info), flush=True)
    if sys.argv[1] == "app":
        path = sys.argv[2]
        info["app"] = write_db(path, sys.argv[3], data, "app", open(sys.argv[4]).read().split())
        db = sqlite3.connect(path, isolation_level=None)
        db.execute("UPDATE connections_sync SET should_sync = 0, last_sync_ts = ?", (ts(NOW_US),))
        db.close()
        print(json.dumps(info, default=str))
        return
    out_dir = sys.argv[1]
    master_schema = sys.argv[2]
    head_schema = sys.argv[3]
    info["master"] = write_db(os.path.join(out_dir, "master.db"), master_schema, data, "master")
    info["head"] = write_db(os.path.join(out_dir, "head.db"), head_schema, data, "head")
    with open(os.path.join(out_dir, "gen-info.json"), "w") as f:
        json.dump(info, f, indent=1, default=str)
    print(json.dumps(info, default=str))


if __name__ == "__main__":
    main()
