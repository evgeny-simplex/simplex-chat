import re
import sqlite3
import sys
from collections import Counter

# Prints the display names of the generated groups that the session opens, chosen by their data, not by the order of
# generation: of the groups whose name search lists alone (unique among all chats and contained in no other chat's
# name), those with unread items and with an image among the 100 items around the first unread one, which the app
# shows when the chat opens (50 before it, 50 from it; desktop's initial page, ChatPagination.INITIAL_COUNT); the
# most unread first, then by group id. Writes each chosen group's counts to <stats file>.
# Items of the main chat only, as the core counts them (group_scope_tag IS NULL, Store/Messages.hs).
# Usage: python3 pick-chats.py <chat .db> <count> [<stats file>]


def key(s):
    return re.sub(r"[^a-z0-9]", "", (s or "").lower())


db = sqlite3.connect(sys.argv[1])
count = int(sys.argv[2])
groups = db.execute("SELECT g.group_id, gp.display_name, gp.full_name FROM groups g JOIN group_profiles gp ON gp.group_profile_id = g.group_profile_id WHERE g.user_id = 1").fetchall()
contacts = db.execute("SELECT cp.display_name, cp.full_name FROM contacts c JOIN contact_profiles cp ON cp.contact_profile_id = c.contact_profile_id WHERE c.user_id = 1 AND c.is_user = 0").fetchall()
names = [key(n) for _, n, f in groups] + [key(n) for n, f in contacts]
fulls = [key(f) for _, _, f in groups] + [key(f) for _, f in contacts]
counts = Counter(names)
main = "user_id = 1 AND group_id = ? AND group_scope_tag IS NULL AND group_scope_group_member_id IS NULL"
eligible = []
for gid, name, full in groups:
    k = key(name)
    if name == "Live" or counts[k] > 1:
        continue
    if sum(k in n for n in names) > 1 or sum(k in f for f in fulls) > (1 if k in key(full) else 0):
        continue
    unread = db.execute("SELECT count(*) FROM chat_items WHERE " + main + " AND item_status = 'rcv_new'", (gid,)).fetchone()[0]
    if unread == 0:
        continue
    ts, iid = db.execute("SELECT item_ts, chat_item_id FROM chat_items WHERE " + main + " AND item_status = 'rcv_new' ORDER BY item_ts, chat_item_id LIMIT 1", (gid,)).fetchone()
    before = db.execute("SELECT msg_content_tag FROM chat_items WHERE " + main + " AND (item_ts < ? OR (item_ts = ? AND chat_item_id < ?)) ORDER BY item_ts DESC, chat_item_id DESC LIMIT 50", (gid, ts, ts, iid)).fetchall()
    after = db.execute("SELECT msg_content_tag FROM chat_items WHERE " + main + " AND (item_ts > ? OR (item_ts = ? AND chat_item_id >= ?)) ORDER BY item_ts, chat_item_id LIMIT 50", (gid, ts, ts, iid)).fetchall()
    images = sum(1 for (tag,) in before + after if tag == "image")
    if images == 0:
        continue
    total = db.execute("SELECT count(*) FROM chat_items WHERE " + main, (gid,)).fetchone()[0]
    eligible.append((-unread, gid, name, unread, images, total))
picked = sorted(eligible)[:count]
print("\n".join(name for _, _, name, _, _, _ in picked))
if len(sys.argv) > 3:
    with open(sys.argv[3], "w") as f:
        f.write("group\tunread items\timages among the 100 items around the first unread\titems\n")
        for _, gid, name, unread, images, total in picked:
            f.write("%s\t%d\t%d\t%d\n" % (name, unread, images, total))
        f.write("eligible groups: %d\n" % len(eligible))
