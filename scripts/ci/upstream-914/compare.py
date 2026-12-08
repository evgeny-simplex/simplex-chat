import json
import os
import sys

out = sys.argv[1]
names = [arg.split("=", 1)[0] for arg in sys.argv[2:]]


def load(name):
    try:
        with open(os.path.join(out, name + ".json")) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


base = load(names[0])
for name in names[1:]:
    drvs = load(name)
    print(f"{name} against {names[0]}:")
    if base is None or drvs is None:
        print("  not evaluated")
        continue
    for target in sorted(base):
        compilers = sorted(base[target])
        changed = [c for c in compilers if drvs.get(target, {}).get(c) != base[target][c]]
        errors = [c for c in compilers if drvs.get(target, {}).get(c) == "error" or base[target][c] == "error"]
        line = f"  {target}: changed {' '.join(changed) or 'none'}"
        if errors:
            line += f"; errors {' '.join(errors)}"
        print(line)
