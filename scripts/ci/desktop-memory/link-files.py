import os
import sqlite3
import sys

# Gives every image item of the chat database a file in the app's files folder: a hardlink to one of the photos of
# media.sh, chosen by the file id, with the item's file size set to the photo's, which the app requires of a loaded file
# (fileReady in Files.kt).
# Usage: python3 link-files.py <chat .db> <media dir> <photo count> <app files dir>

db_path, media_dir, count, files_dir = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
photos = [os.path.join(media_dir, "image-%d.jpg" % (i + 1)) for i in range(count)]
sizes = [os.path.getsize(p) for p in photos]
db = sqlite3.connect(db_path, isolation_level=None)
rows = db.execute("SELECT file_id, file_path FROM files WHERE file_path LIKE '%.jpg'").fetchall()
updates = []
for file_id, file_path in rows:
    k = file_id % count
    os.link(photos[k], os.path.join(files_dir, file_path))
    updates.append((sizes[k], file_id))
db.execute("BEGIN")
db.executemany("UPDATE files SET file_size = ? WHERE file_id = ?", updates)
db.execute("COMMIT")
db.close()
print("linked %d image files to %d photos of %s bytes" % (len(rows), count, ", ".join(map(str, sizes))))
