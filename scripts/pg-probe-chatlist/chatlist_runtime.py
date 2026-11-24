import datetime
import hashlib
import json

SUPPORT = "user_id = 1 AND group_id = 17 AND group_scope_tag = 'member_support' AND group_scope_group_member_id = {support_member}"
PIVOT_SETS = {
    "g17_main": ("user_id = 1 AND group_id = 17 AND group_scope_tag IS NULL AND group_scope_group_member_id IS NULL", "item_ts"),
    "g17_link": ("user_id = 1 AND group_id = 17 AND has_link = 1", "item_ts"),
    "g17_image": ("user_id = 1 AND group_id = 17 AND msg_content_tag = 'image'", "item_ts"),
    "g17_support": (SUPPORT, "item_ts"),
    "c42": ("user_id = 1 AND contact_id = 42", "created_at"),
    "c42_link": ("user_id = 1 AND contact_id = 42 AND has_link = 1", "created_at"),
    "c42_image": ("user_id = 1 AND contact_id = 42 AND msg_content_tag = 'image'", "created_at"),
    "nf1": ("user_id = 1 AND note_folder_id = 1", "created_at"),
    "nf1_link": ("user_id = 1 AND note_folder_id = 1 AND has_link = 1", "created_at"),
    "nf1_image": ("user_id = 1 AND note_folder_id = 1 AND msg_content_tag = 'image'", "created_at"),
    "all": ("user_id = 1", "item_ts"),
}
VIEWED = ("g17_main", "g17_support", "c42")
INACTIVE = "('removed', 'left', 'deleted', 'unknown')"


def resolve_refs(query):
    refs = {}
    refs["support_member"] = query(
        "SELECT group_scope_group_member_id FROM chat_items WHERE user_id = 1 AND group_id = 17 AND group_scope_tag = 'member_support' "
        "AND group_scope_group_member_id IS NOT NULL GROUP BY group_scope_group_member_id ORDER BY COUNT(*) DESC, group_scope_group_member_id LIMIT 1")[0][0]
    refs["membership_g17"] = query("SELECT group_member_id FROM group_members WHERE group_id = 17 AND member_category = 'user'")[0][0]
    refs["cleanup_group"] = query(
        "SELECT group_id FROM group_members WHERE user_id = 1 AND group_id <> 17 AND member_category <> 'user' AND member_status IN %s "
        "GROUP BY group_id ORDER BY COUNT(*) DESC, group_id LIMIT 1" % INACTIVE)[0][0]
    assert query("SELECT COUNT(*) FROM group_members WHERE group_id = 17 AND group_member_id = 1234")[0][0] == 1
    counts = {}
    for name, (cond, f) in PIVOT_SETS.items():
        c = cond.format(**refs)
        n = query("SELECT COUNT(*) FROM chat_items WHERE " + c)[0][0]
        counts[name] = n
        if n == 0:
            continue
        for pos, order, offset in (("newest", "DESC", 0), ("oldest", "ASC", 0), ("middle", "ASC", n // 2)):
            ts, iid = query("SELECT %s, chat_item_id FROM chat_items WHERE %s ORDER BY %s %s, chat_item_id %s LIMIT 1 OFFSET %d" % (f, c, f, order, order, offset))[0]
            refs["%s.%s.ts" % (name, pos)] = ts
            refs["%s.%s.id" % (name, pos)] = iid
        if name in VIEWED:
            ts, iid = query("SELECT %s, chat_item_id FROM chat_items WHERE %s AND item_viewed = 1 ORDER BY %s DESC, chat_item_id DESC LIMIT 1" % (f, c, f))[0]
            refs["%s.viewed.ts" % name] = ts
            refs["%s.viewed.id" % name] = iid
    refs["spare_messages"] = [r[0] for r in query(
        "SELECT message_id FROM messages m WHERE NOT EXISTS (SELECT 1 FROM chat_items i WHERE i.created_by_msg_id = m.message_id) ORDER BY message_id LIMIT 2000")]
    assert len(refs["spare_messages"]) == 2000
    return refs, counts


def ts_text(v):
    if isinstance(v, datetime.datetime):
        return v.astimezone(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f") + "Z"
    return v


def refs_json(refs):
    return {k: (ts_text(v) if isinstance(v, datetime.datetime) else v) for k, v in refs.items() if k != "spare_messages"}


def value(spec, refs, dialect):
    kind = spec[0]
    if kind == "int":
        return ("int", spec[1])
    if kind == "text":
        return ("text", spec[1])
    if kind == "ts":
        return ("ts", spec[1] + ("Z" if dialect == "pg" else ""))
    if kind == "null":
        return ("null", None)
    if kind == "ref":
        v = refs[spec[1]]
        if isinstance(v, datetime.datetime):
            return ("ts", ts_text(v))
        if isinstance(v, str):
            return ("ts", v)
        return ("int", v)
    raise ValueError(spec)


def literal(v):
    kind, x = v
    if kind == "null" or x is None:
        return "NULL"
    if kind == "int":
        return str(int(x))
    if kind == "blob":
        return "'\\x%s'" % x.hex()
    return "'" + str(x).replace("'", "''") + "'"


def substitute(sql, values):
    out = []
    k = 0
    in_str = False
    for ch in sql:
        if ch == "'":
            in_str = not in_str
            out.append(ch)
        elif ch == "?" and not in_str:
            out.append(literal(values[k]))
            k += 1
        else:
            out.append(ch)
    assert k == len(values), (k, len(values))
    return "".join(out)


def insert_rows(rows, refs, dialect):
    chat, n = rows["chat"], rows["n"]
    spare = refs["spare_messages"][:1000] if chat == "group" else refs["spare_messages"][1000:2000]
    assert len(spare) == n
    out = []
    for k, msg_id in enumerate(spare):
        ts = ("ts", "2026-11-24 00:%02d:%02d.%06d" % (k // 60 % 60, k % 60, k) + ("Z" if dialect == "pg" else ""))
        text = "meeting tomorrow %d" % k
        content = json.dumps({"type": "rcvMsgContent", "msgContent": {"type": "text", "text": text}}, separators=(",", ":"))
        shared = ("blob", hashlib.blake2b(b"chatlist-insert" + chat.encode() + k.to_bytes(4, "little"), digest_size=12).digest())
        ids = [("int", 1), ("int", msg_id)]
        if chat == "group":
            ids += [("null", None), ("int", 17), ("int", 1234), ("null", None), ("null", None), ("null", None)]
        else:
            ids += [("int", 42), ("null", None), ("null", None), ("null", None), ("null", None), ("null", None)]
        meta = [("int", 0), ts, ("text", content), ("text", "rcvMsgContent"), ("text", text), ("text", "rcv_new"), ("text", "text"), shared,
                ("null", None), ("int", 1 if chat == "group" else 0), ts, ts, ("null", None), ("int", 0), ("int", 0), ("int", 0), ("int", 0), ("int", 0), ("null", None),
                ("null", None), ("null", None), ("null", None), ("null", None), ("null", None), ("null", None)]
        quote = [("null", None)] * 5
        fwd = [("null", None)] * 11
        out.append(ids + meta + quote + fwd)
    return out


def sqlite_param(v):
    kind, x = v
    return x


def executable(part, refs, dialect):
    if "rows" in part:
        rows = insert_rows(part["rows"], refs, dialect)
        assert all(len(r) == part["sqlite"].count("?") for r in rows)
    else:
        rows = [[value(p, refs, dialect) for p in part["params"]]]
    if dialect == "sqlite":
        return {"sql": part["sqlite"], "rows": [[sqlite_param(v) for v in r] for r in rows]}
    return {"sql": [substitute(part["pg"], r) for r in rows]}


def rows_digest(rows):
    return hashlib.sha256(repr([tuple(ts_text(x) for x in r) for r in rows]).encode()).hexdigest()
