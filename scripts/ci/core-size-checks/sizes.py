#!/usr/bin/env python3

import os
import sys
import zipfile

for apk in sys.argv[1:]:
    size = os.path.getsize(apk)
    with zipfile.ZipFile(apk) as z:
        libs = [i for i in z.infolist() if i.filename.startswith("lib/") and i.filename.endswith(".so")]
        total = sum(i.file_size for i in z.infolist())
    print(f"{os.path.basename(apk)}: APK {size:,}, contents {total:,} uncompressed")
    for i in libs:
        kind = "deflated" if i.compress_type == zipfile.ZIP_DEFLATED else "stored"
        print(f"  {i.filename}: {i.file_size:,}, {i.compress_size:,} {kind}")
    extracted = sum(i.file_size for i in libs)
    print(f"  APK with its native libraries extracted: {size + extracted:,}")
