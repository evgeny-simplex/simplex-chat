#!/usr/bin/env python3
import hashlib
import sys


def members(path):
    with open(path, "rb") as f:
        data = f.read()
    if not data.startswith(b"!<arch>\n"):
        return
    pos = 8
    names = b""
    index = 0
    while pos + 60 <= len(data):
        header = data[pos:pos + 60]
        name = header[0:16].decode("latin-1").rstrip()
        mtime = header[16:28].decode().strip()
        uid = header[28:34].decode().strip()
        gid = header[34:40].decode().strip()
        mode = header[40:48].decode().strip()
        size = int(header[48:58].decode().strip())
        body = data[pos + 60:pos + 60 + size]
        if name == "//":
            names = body
        elif name.startswith("/") and name[1:].isdigit():
            start = int(name[1:])
            end = names.find(b"/\n", start)
            name = names[start:end].decode("latin-1")
        elif name.startswith("#1/"):
            n = int(name[3:])
            name = body[:n].decode("latin-1").rstrip("\0")
            body = body[n:]
        yield index, name, mtime, uid, gid, mode, len(body), hashlib.sha256(body).hexdigest()
        index += 1
        pos += 60 + size + (size % 2)


for archive in sys.argv[1:]:
    for m in members(archive):
        print(archive, *m)
