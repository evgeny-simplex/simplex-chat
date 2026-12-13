import re
import sqlite3
import sys
from collections import Counter

# Prints the display names of the generated groups that the session opens: the most recent by chat_ts whose name is
# unique among all chats and contained in no other chat's name, so that searching for it lists that group alone.
# Usage: python3 pick-chats.py <chat .db> <count>


def key(s):
    return re.sub(r"[^a-z0-9]", "", (s or "").lower())


db = sqlite3.connect(sys.argv[1])
count = int(sys.argv[2])
groups = db.execute("SELECT gp.display_name, gp.full_name, g.chat_ts FROM groups g JOIN group_profiles gp ON gp.group_profile_id = g.group_profile_id WHERE g.user_id = 1").fetchall()
contacts = db.execute("SELECT cp.display_name, cp.full_name FROM contacts c JOIN contact_profiles cp ON cp.contact_profile_id = c.contact_profile_id WHERE c.user_id = 1 AND c.is_user = 0").fetchall()
names = [key(n) for n, f, _ in groups] + [key(n) for n, f in contacts]
fulls = [key(f) for _, f, _ in groups] + [key(f) for _, f in contacts]
counts = Counter(names)
picked = []
for name, full, _ in sorted(groups, key=lambda r: r[2], reverse=True):
    k = key(name)
    if name == "Live" or counts[k] > 1:
        continue
    if sum(k in n for n in names) > 1 or sum(k in f for f in fulls) > (1 if k in key(full) else 0):
        continue
    picked.append(name)
    if len(picked) == count:
        break
print("\n".join(picked))
