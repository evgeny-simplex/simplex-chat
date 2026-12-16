#!/usr/bin/env python3

import hashlib
import os
import re
import sys
import zipfile


def apk_report(path):
    with zipfile.ZipFile(path) as z:
        infos = z.infolist()
        dex = sorted((i for i in infos if re.fullmatch(r"classes\d*\.dex", i.filename)), key=lambda i: i.filename)
        libs = [i for i in infos if i.filename.startswith("lib/")]
        digest = hashlib.sha256()
        marker = None
        for i in dex:
            data = z.read(i.filename)
            digest.update(data)
            if marker is None:
                m = re.search(rb"~~R8\{[^}]*\}", data)
                marker = m.group(0).decode() if m else None
    size = os.path.getsize(path)
    print(f"{path}")
    print(f"  apk bytes: {size}")
    print(f"  dex files: {len(dex)}, uncompressed {sum(i.file_size for i in dex)}, compressed {sum(i.compress_size for i in dex)}")
    print(f"  dex sha256: {digest.hexdigest()}")
    print(f"  lib entries: {len(libs)}, uncompressed {sum(i.file_size for i in libs)}, compressed {sum(i.compress_size for i in libs)}")
    print(f"  other entries compressed: {sum(i.compress_size for i in infos if i not in dex and i not in libs)}")
    print(f"  R8 marker: {marker}")


def mapping_report(path):
    renamed = total = app_renamed = app_total = 0
    header = []
    app_kept = []
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for raw in f:
            digest.update(raw)
            line = raw.decode("utf-8", "replace").rstrip("\n")
            if line.startswith("#") and len(header) < 12:
                header.append(line)
            m = re.fullmatch(r"(\S+) -> (\S+):", line)
            if m:
                total += 1
                same = m.group(1) == m.group(2)
                renamed += not same
                if m.group(1).startswith("chat.simplex."):
                    app_total += 1
                    app_renamed += not same
                    if same:
                        app_kept.append(m.group(1))
    print(f"{path}")
    print(f"  sha256: {digest.hexdigest()}")
    for h in header:
        print(f"  {h}")
    print(f"  classes renamed: {renamed} of {total}; app classes (chat.simplex.*) renamed: {app_renamed} of {app_total}")
    print(f"  app classes with kept names: {' '.join(app_kept)}")


for arg in sys.argv[1:]:
    if arg.endswith(".apk"):
        apk_report(arg)
    else:
        mapping_report(arg)
