#!/usr/bin/env python3

import sys

log, target = sys.argv[1], sys.argv[2]
with open(log, errors="replace") as f:
    lines = f.read().splitlines()
marker = f"(in target '{target}' from project"
for i, line in enumerate(lines):
    if line.startswith("Ld ") and marker in line:
        j = next(k for k in range(i + 1, min(i + 5, len(lines))) if lines[k].strip().startswith("cd "))
        print("#!/bin/bash")
        print(lines[j].strip())
        print(f'{lines[j + 1].strip()} "$@"')
        sys.exit(0)
sys.exit(f"no Ld line of target {target} in {log}")
