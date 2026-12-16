#!/usr/bin/env python3

import sys

path, needle, limit = sys.argv[1], sys.argv[2], int(sys.argv[3])
blocks, block = [], []
for line in open(path, encoding="utf-8", errors="replace"):
    if line.startswith('"') and block:
        blocks.append(block)
        block = []
    block.append(line.rstrip("\n"))
if block:
    blocks.append(block)
shown = 0
for b in blocks:
    if any(needle in line for line in b[1:]):
        print("\n".join(b[:40]))
        print("----")
        shown += 1
        if shown >= limit:
            break
print(f"{len(blocks)} blocks, {sum(1 for b in blocks if any(needle in l for l in b[1:]))} with {needle!r}")
