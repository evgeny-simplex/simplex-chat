import re, subprocess, sys

PREFIX = '___stg_gc_slow_'
BRANCH = re.compile(r'^([0-9a-f]+)\s+b\s+0x([0-9a-f]+)\s*$')


def run(*args):
    return subprocess.run(args, capture_output=True, text=True, errors='replace').stdout


def copies(path):
    starts = {}
    for line in run('nm', '-n', path).splitlines():
        parts = line.split()
        if len(parts) == 3 and parts[2].startswith(PREFIX) and parts[1] in 'tTwW':
            starts[int(parts[0], 16)] = parts[2]
    return starts


def branches(path, starts):
    total = to_start = 0
    for line in run('otool', '-tv', path).splitlines():
        m = BRANCH.match(line)
        if m:
            total += 1
            to_start += int(m.group(2), 16) in starts
    return total, to_start


def relocations(path):
    return sum(PREFIX in line for line in run('otool', '-rv', path).splitlines())


kind, paths = sys.argv[1], sys.argv[2:]
if kind == 'image':
    for path in paths:
        starts = copies(path)
        total, to_start = branches(path, starts)
        print(f'{path}: {len(starts)} copies, {total} b instructions, {to_start} land on a copy')
else:
    defined = total = unrelocated = relocated = 0
    for path in paths:
        starts = copies(path)
        t, u = branches(path, starts)
        defined += len(starts)
        total += t
        unrelocated += u
        relocated += relocations(path)
    print(f'{len(paths)} objects: {defined} copies, {total} b instructions, {relocated} relocations to copies, {unrelocated} b resolved to a local copy without a relocation')
