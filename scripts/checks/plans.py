import json
import sys

shown = [
    "base", "bytestring", "containers", "deepseq", "directory", "filepath", "process", "template-haskell",
    "text", "time", "unix", "Cabal", "constraints", "network-transport", "postgresql-simple", "android-support",
    "simplexmq", "crypton", "QuickCheck", "memory", "basement",
]

for path in sys.argv[1:]:
    plan = json.load(open(path))
    units = plan["install-plan"]
    versions = {}
    for u in units:
        name = u["pkg-name"]
        kind = "installed" if u["type"] == "pre-existing" else u.get("pkg-src", {}).get("type", u["type"])
        versions.setdefault(name, set()).add(f'{u["pkg-version"]} ({kind})')
    print(f'== {path}: compiler {plan["compiler-id"]}, {len(versions)} packages')
    for name in shown:
        if name in versions:
            print(f'  {name}: {", ".join(sorted(versions[name]))}')
