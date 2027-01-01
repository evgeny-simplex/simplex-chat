import collections, re, sys

status = 0
for path in sys.argv[1:]:
    shared, local = collections.Counter(), collections.Counter()
    for line in open(path):
        m = re.match(r'^[0-9a-f]+ \([^)]*\) (.*) (\S*___stg_gc_slow_\S+)$', line.rstrip('\n'))
        if not m:
            continue
        kind, name = m.groups()
        if kind == 'non-external':
            local[name] += 1
        else:
            shared[name] += 1
    dup = [n for n, k in shared.items() if k > 1]
    print(f'{path}: {len(shared)} private-extern or weak names, {len(dup)} defined more than once {dup[:5]}; '
          f'{sum(local.values())} local copies of {len(local)} names, from objects merged by ld -r')
    if dup or not shared:
        status = 1
sys.exit(status)
