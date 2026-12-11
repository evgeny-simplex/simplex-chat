#!/usr/bin/env python3

import sys

RTS_HEAP_BASE = 0x4200000000
MIB = 1 << 20


def mappings(path: str) -> list[tuple[int, int, str, str]]:
    result = []
    for line in open(path):
        fields = line.split(maxsplit=5)
        if len(fields) < 5:
            continue
        start, end = (int(a, 16) for a in fields[0].split("-"))
        result.append((start, end, fields[1], fields[5].strip() if len(fields) > 5 else ""))
    return result


def describe(start: int, end: int, perms: str, name: str) -> str:
    return f"{start:#014x}-{end:#014x} {perms} {(end - start) / MIB:12.1f} MiB {name or '[anonymous]'}"


def main() -> None:
    maps = mappings(sys.argv[1])
    print(f"{len(maps)} mappings")
    core = [m for m in maps if m[3].endswith("libsimplex.so")]
    print(f"libsimplex.so: {len(core)} mappings")
    for m in core:
        print("  " + describe(*m))
    reserved = sorted((m for m in maps if m[2].startswith("---") and m[1] - m[0] >= 64 * MIB), key=lambda m: m[0] - m[1])
    print(f"PROT_NONE mappings of 64 MiB or more: {len(reserved)}")
    for m in reserved:
        print("  " + describe(*m))
    at_base = [m for m in maps if m[0] <= RTS_HEAP_BASE < m[1]]
    print(f"mapping at {RTS_HEAP_BASE:#x}: " + (describe(*at_base[0]) if at_base else "none"))


main()
