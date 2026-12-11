#!/usr/bin/env python3

import json
import sys
from pathlib import Path


def packages(path: Path) -> dict[str, list[tuple[str, str, str]]]:
    plan = json.loads(path.read_text())
    result: dict[str, set[tuple[str, str, str]]] = {}
    for unit in plan["install-plan"]:
        flags = " ".join(f"{'+' if v else '-'}{k}" for k, v in sorted(unit.get("flags", {}).items()))
        kind = unit["type"] if unit["type"] == "pre-existing" else unit.get("pkg-src", {}).get("type", unit["type"])
        result.setdefault(unit["pkg-name"], set()).add((unit["pkg-version"], kind, flags))
    return {name: sorted(units) for name, units in result.items()}


def main() -> None:
    root = Path(sys.argv[1])
    for config in sys.argv[2:]:
        old = packages(root / f"plan-{config}-9.14.1.json")
        new = packages(root / f"plan-{config}-9.14.2.json")
        print(f"== {config}: {len(old)} packages with GHC 9.14.1, {len(new)} with GHC 9.14.2")
        for name in sorted(old.keys() | new.keys()):
            before, after = old.get(name), new.get(name)
            if before != after:
                print(f"{name}: {before or 'absent'} -> {after or 'absent'}")


main()
