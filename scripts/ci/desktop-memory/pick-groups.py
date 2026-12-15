import sqlite3
import sys

# Prints the IDs of the user's groups with the most chat items, most first, without the group Live, each with its
# number of items.
# Usage: python3 pick-groups.py <chat .db> <count>

db = sqlite3.connect(sys.argv[1])
rows = db.execute(
    "SELECT g.group_id, COUNT(*) FROM groups g JOIN group_profiles gp ON gp.group_profile_id = g.group_profile_id "
    "JOIN chat_items i ON i.group_id = g.group_id WHERE g.user_id = 1 AND gp.display_name != 'Live' "
    "GROUP BY g.group_id ORDER BY COUNT(*) DESC LIMIT ?",
    (int(sys.argv[2]),),
).fetchall()
print("\n".join("%d %d" % r for r in rows))
