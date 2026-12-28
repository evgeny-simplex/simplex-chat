import statistics
import sys
from collections import defaultdict

SHOWING = {"row", "full", "preview", "anim"}


def launches(path):
    records = []
    with open(path, encoding="utf-8", errors="replace") as lines:
        for line in lines:
            fields = line.rstrip("\n").removeprefix("EXPERIMENT ").split("\t")
            records.append(fields)
            if fields[0] == "END":
                yield records
                records = []
    if records:
        yield records


def check(records, errors):
    device = {fields[1]: fields[2] if len(fields) > 2 else "" for fields in records if fields[0] == "DEVICE"}
    name = device.get("memory") or device.get("operations", "?")
    if records[-1][0] != "END":
        errors.append(f"{name}: no END line after {len(records)} lines")
    if "aborted" in device:
        errors.append(f"{name}: aborted: {device['aborted']}")
    errors += [f"{name}: {key}: {value}" for key, value in device.items() if key.startswith("failure:")]
    memory = [fields for fields in records if fields[0] == "MEMORY"]
    if device.get("memory"):
        if not memory or not memory[0][4].isdigit() or int(memory[0][4]) <= 0:
            errors.append(f"{name}: no peak memory")
        return [f"| memory | {' / '.join(memory[0][1:4])} | {int(memory[0][4]) / 1048576:.1f} MiB |"] if memory else []
    samples = defaultdict(list)
    sizes = defaultdict(set)
    for fields in records:
        if fields[0] == "SAMPLE" and fields[10] == "0":
            samples[(fields[4], fields[5], fields[7])].append(fields)
            sizes[(fields[4], fields[5])].add((fields[18], fields[19]))
    groups = {(fields[2], fields[3]) for fields in records if fields[0] == "GROUP"}
    for operation, source in sorted(groups):
        if not any(key[:2] == (operation, source) for key in samples):
            errors.append(f"{name}: no samples of {operation}/{source}")
    for (operation, source), shown in sorted(sizes.items()):
        if operation in SHOWING and len(shown) != 1:
            errors.append(f"{name}: the sides of {operation}/{source} show different sizes: {sorted(shown)}")
    rows = []
    for (operation, source, side), group in sorted(samples.items()):
        wall = [int(fields[11]) / 1e6 for fields in group]
        cpu = lambda column: statistics.mean(int(fields[column]) for fields in group) / 1e6
        rows.append(
            f"| {operation} | {source} | {side} | {len(group)} | {statistics.median(wall):.2f} | {cpu(12):.2f} | {cpu(13):.2f} | {cpu(14):.2f} | {group[0][18]}x{group[0][19]} |"
        )
    return rows


def main():
    errors = []
    tables = [check(records, errors) for records in launches(sys.argv[1])]
    print("### Picture experiment in the simulator\n")
    print("Times of a functional check with the simulator's core built at -O0, not measurements.\n")
    print("| operation | source | side | n | median wall ms | thread CPU ms | process CPU ms | worker CPU ms | output |")
    print("|---|---|---|---|---|---|---|---|---|")
    for table in tables:
        for row in table:
            if not row.startswith("| memory"):
                print(row)
    print("\n| | measurement | peak |\n|---|---|---|")
    for table in tables:
        for row in table:
            if row.startswith("| memory"):
                print(row)
    if not tables:
        errors.append("no EXPERIMENT lines")
    for error in errors:
        print(f"\n- error: {error}")
    sys.exit(1 if errors else 0)


main()
