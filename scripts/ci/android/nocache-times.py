import re
import sys
import time

log_path = sys.argv[1]
start = time.time()
first = {}
last = {}
with open(log_path, "w", errors="replace") as log:
    for line in sys.stdin:
        now = time.time() - start
        log.write(f"{now:9.1f} {line}")
        m = re.match(r"([^\s>]+)> ", line)
        if m:
            name = m.group(1)
            first.setdefault(name, now)
            last[name] = now
        elif not line.startswith(" "):
            print(f"{now / 60:6.1f} min {line}", end="", flush=True)

print(f"\n{'derivation':60} {'start':>8} {'end':>8} {'minutes':>8}")
for name in sorted(first, key=first.get):
    print(f"{name:60} {first[name] / 60:8.1f} {last[name] / 60:8.1f} {(last[name] - first[name]) / 60:8.1f}")
