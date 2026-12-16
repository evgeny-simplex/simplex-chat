import collections
import re
import sys

KEPT = ('.text', '.rodata', '.data', '.init_array', '.fini_array', '.eh_frame', '.gcc_except_table', '.tdata')
ARCHIVE = re.compile(r'^libHS(.+?)-([0-9]+(?:\.[0-9]+)*)(?:-[A-Za-z0-9_]+)*\.a$')


def label(source):
    m = re.match(r'^(.*)\((.*)\)$', source)
    path = m.group(1) if m else source
    if '-tmp/' in path:
        return 'local:' + path.split('-tmp/', 1)[1].rsplit('.', 1)[0].replace('/', '.')
    base = path.rsplit('/', 1)[-1]
    a = ARCHIVE.match(base)
    return a.group(1) if a else base


def parse(lines):
    sizes = collections.Counter()
    started = False
    pending = None
    single = re.compile(r'^ (\S+)\s+0x[0-9a-f]+\s+0x([0-9a-f]+)\s+(\S.*)$')
    alone = re.compile(r'^ (\S+)$')
    rest = re.compile(r'^\s+0x[0-9a-f]+\s+0x([0-9a-f]+)\s+(\S.*)$')
    for line in lines:
        line = line.rstrip('\n')
        if not started:
            started = line.startswith('Linker script and memory map')
            continue
        if pending is not None:
            m = rest.match(line)
            if m:
                add(sizes, pending, int(m.group(1), 16), m.group(2))
            pending = None
            continue
        m = single.match(line)
        if m and not m.group(1).startswith('*'):
            add(sizes, m.group(1), int(m.group(2), 16), m.group(3))
            continue
        m = alone.match(line)
        if m and not m.group(1).startswith('*'):
            pending = m.group(1)
    return sizes


def add(sizes, section, size, source):
    if size and section.startswith(KEPT):
        sizes[label(source.strip())] += size


exe = sys.argv[1]
sizes = parse(open(sys.argv[2], errors='replace'))
for name, size in sizes.most_common():
    print('MAP %s %s %d' % (exe, name, size))
print('MAPTOTAL %s %d' % (exe, sum(sizes.values())))
