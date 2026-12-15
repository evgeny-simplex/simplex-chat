import re
import sqlite3
import sys
from collections import Counter

# Prints the display names of the generated groups that the session opens, chosen by their data, not by the order of
# generation: of the groups whose name search lists alone (unique among all chats and contained in no other chat's
# name), those with unread items and with an image where the app opens them; the most unread first, then by group id.
# Where the app opens a group with unread items:
#   window   the items the core returns (getGroupChatInitial_, Store/Messages.hs): the 100 before the last viewed item
#            (item_viewed, sent or received and read), that item, and the 100 after it; the first unread item in place
#            of the last viewed one when there is none (desktop's initial page, ChatPagination.INITIAL_COUNT = 100)
#   screen   where the app scrolls in the window (ChatView.kt, the list state): the 6 items after the newest item that
#            is not unread, which stands at the top, its image cut off above the screen; the 5 newest when that item
#            is the newest; the 6 oldest when every item is unread. The screenshots of check runs 49454615065 and
#            49458991918 showed 7-9 items of text on a screen and that top item cut off
#   scrolled the 50 items before the screen's first, which the session's three rounds of scrolling up show
# A group qualifies with an image on the screen. Items of the main chat only, as the core reads them
# (group_scope_tag IS NULL). Writes each chosen group's counts to <stats file>.
# Usage: python3 pick-chats.py <chat .db> <count> [<stats file>]

SCREEN = 6
SCROLLED = 50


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
cols = "chat_item_id, item_ts, item_status, msg_content_tag"


def images(items):
    return sum(1 for it in items if it[3] == "image")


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
    pivot = db.execute("SELECT " + cols + " FROM chat_items WHERE " + main + " AND item_viewed = 1 ORDER BY item_ts DESC, chat_item_id DESC LIMIT 1", (gid,)).fetchone()
    if pivot is None:
        pivot = db.execute("SELECT " + cols + " FROM chat_items WHERE " + main + " AND item_status = 'rcv_new' ORDER BY item_ts, chat_item_id LIMIT 1", (gid,)).fetchone()
    before = db.execute("SELECT " + cols + " FROM chat_items WHERE " + main + " AND (item_ts, chat_item_id) < (?, ?) ORDER BY item_ts DESC, chat_item_id DESC LIMIT 100", (gid, pivot[1], pivot[0])).fetchall()
    after = db.execute("SELECT " + cols + " FROM chat_items WHERE " + main + " AND (item_ts, chat_item_id) > (?, ?) ORDER BY item_ts, chat_item_id LIMIT 100", (gid, pivot[1], pivot[0])).fetchall()
    window = list(reversed(before)) + [pivot] + after
    viewed = [i for i, it in enumerate(window) if it[2] != "rcv_new"]
    if not viewed:
        top = 0
        screen = window[:SCREEN]
    elif viewed[-1] < len(window) - 1:
        top = viewed[-1]
        screen = window[top + 1:top + 1 + SCREEN]
    else:
        top = max(0, len(window) - SCREEN + 1)
        screen = window[top:]
    scrolled = window[max(0, top - SCROLLED):top]
    if images(screen) == 0:
        continue
    eligible.append((-unread, gid, name, unread, images(window), images(screen), images(scrolled), len(window), " ".join(it[3] or "-" for it in screen)))
picked = sorted(eligible)[:count]
print("\n".join(p[2] for p in picked))
if len(sys.argv) > 3:
    with open(sys.argv[3], "w") as f:
        f.write("group\tunread items\titems the core returns\timages in them\timages on the opening screen\timages in the 50 items scrolled up\topening screen's items, oldest first\n")
        for _, gid, name, unread, img_window, img_screen, img_scrolled, n, tags in picked:
            f.write("%s\t%d\t%d\t%d\t%d\t%d\t%s\n" % (name, unread, n, img_window, img_screen, img_scrolled, tags))
        f.write("eligible groups: %d\n" % len(eligible))
