import json
import sys

WATCHED = [
    "base",
    "bytestring",
    "containers",
    "text",
    "directory",
    "filepath",
    "unix",
    "process",
    "aeson",
    "crypton",
    "ram",
    "tls",
    "cborg",
    "serialise",
    "zip",
    "vault",
    "QuickCheck",
    "template-haskell",
    "deepseq",
    "simplexmq",
]

failed = False
for path in sys.argv[1:]:
    with open(path) as f:
        plan = json.load(f)
    pkgs = {}
    for u in plan["install-plan"]:
        src = u.get("pkg-src", {}).get("type", u["type"])
        pkgs[u["pkg-name"]] = (u["pkg-version"], src)
    print(f"== {path}: compiler {plan['compiler-id']}, {len(pkgs)} packages")
    for name in WATCHED:
        if name in pkgs:
            print(f"  {name} {pkgs[name][0]} ({pkgs[name][1]})")
    for name in ["memory", "basement"]:
        if name in pkgs:
            print(f"  FAIL: {name} {pkgs[name][0]} is in the plan")
            failed = True
    for name in ["cborg", "serialise"]:
        if name in pkgs and pkgs[name][1] != "source-repo":
            print(f"  FAIL: {name} is from {pkgs[name][1]}, not from git")
            failed = True

sys.exit(1 if failed else 0)
