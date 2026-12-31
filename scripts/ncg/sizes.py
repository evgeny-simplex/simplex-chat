import array, collections, json, os, struct, sys


def sections(b):
    shoff, = struct.unpack_from('<Q', b, 0x28)
    shentsize, shnum, shstrndx = struct.unpack_from('<HHH', b, 0x3a)
    if shoff == 0:
        return {}
    secs = [struct.unpack_from('<IIQQQQIIQQ', b, shoff + i * shentsize) for i in range(shnum)]
    if shnum == 0:
        return {}
    st = secs[shstrndx][4]
    out = []
    for s in secs:
        n = b[st + s[0]:b.index(b'\0', st + s[0])].decode('latin1')
        out.append((n, s))
    return out


def group(name, flags, typ):
    if typ == 8:
        return 'bss'
    if not flags & 2:
        return None
    if flags & 4:
        return 'text'
    if flags & 1:
        return 'data'
    return 'rodata'


def ar_members(data):
    pos = 8
    while pos + 60 <= len(data):
        hdr = data[pos:pos + 60]
        size = int(hdr[48:58].decode().strip())
        body = data[pos + 60:pos + 60 + size]
        pos += 60 + size + (pos + 60 + size) % 2
        if body[:4] == b'\x7fELF':
            yield body


def sx(v, bits):
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


def patterns(b, off, size):
    w = array.array('I')
    w.frombytes(b[off:off + size - size % 4])
    c = collections.Counter()
    n = len(w)
    for i in range(n):
        x = w[i]
        if (x & 0x9F000000) == 0x90000000 and i + 2 < n:
            rd = x & 31
            same = 0x91000000 | rd | (rd << 5)
            if (w[i + 1] & 0xFFC003FF) == same and (w[i + 2] & 0xFFC003FF) == same:
                c['adrp; add; add #k'] += 1
        elif (x & 0x7F800000) == 0x52800000 and i + 1 < n:
            t = x & 31
            y = w[i + 1]
            if (y & 0x7F20001F) == 0x6B00001F and ((y >> 16) & 31) == t and ((y >> 10) & 63) == 0 and ((x >> 5) & 0xFFFF) <= 4095:
                c['mov #imm; cmp reg'] += 1
        elif (x & 0xFFE0FFE0) == 0xAA0003E0:
            c['mov reg'] += 1
        elif x == 0xD503201F:
            c['nop'] += 1
        elif x == 0:
            c['zero word'] += 1
    return c


def elf_report(path):
    b = open(path, 'rb').read()
    r = {'file': len(b)}
    for n, s in sections(b):
        g = group(n, s[2], s[1])
        if g:
            r[g] = r.get(g, 0) + s[5]
        if n == '.text':
            r['.text'] = s[5]
            r['patterns'] = dict(patterns(b, s[4], s[5]))
    return r


def archives_report(roots):
    tot = collections.Counter()
    count = 0
    for root in roots:
        for d, _, fs in os.walk(root):
            for f in fs:
                if f.endswith('.a') and f.startswith('libHS'):
                    count += 1
                    data = open(os.path.join(d, f), 'rb').read()
                    for body in ar_members(data):
                        for n, s in sections(body):
                            g = group(n, s[2], s[1])
                            if g:
                                tot[g] += s[5]
    return dict(tot, archives=count)


def main():
    out = {'elf': {}, 'archives': {}}
    args = sys.argv[1:]
    i = args.index('--archives') if '--archives' in args else len(args)
    for p in args[:i]:
        out['elf'][os.path.basename(p)] = elf_report(p)
    if i < len(args):
        out['archives'] = archives_report(args[i + 1:])
    json.dump(out, sys.stdout, indent=1, sort_keys=True)
    print()


main()
