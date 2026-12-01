import json
import sys


def load(path):
    with open(path) as f:
        units = json.load(f)["install-plan"]
    ids = {u["id"] for u in units}
    tests = any(
        u["pkg-name"] == "simplex-chat"
        and (u.get("component-name") == "test:simplex-chat-test" or "test:simplex-chat-test" in u.get("components", {}))
        for u in units
    )
    return ids, tests


a_path, b_path = sys.argv[1], sys.argv[2]
(a, a_tests), (b, b_tests) = load(a_path), load(b_path)
print(f"== {a_path}: {len(a)} units, test suite: {a_tests}")
print(f"== {b_path}: {len(b)} units, test suite: {b_tests}")
for i in sorted(a - b):
    print(f"  only in {a_path}: {i}")
for i in sorted(b - a):
    print(f"  only in {b_path}: {i}")
same = a == b and a_tests and b_tests
print("  same units, test suite in both" if same else "  FAIL: the units differ, or a plan has no test suite")
sys.exit(0 if same else 1)
