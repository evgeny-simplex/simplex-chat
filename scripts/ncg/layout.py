import bisect, struct, sys

PREFIX = '__stg_gc_slow_'
NOP = 0xd503201f


class Skip(Exception):
    pass


class Image:
    def __init__(self, path):
        self.path = path
        self.b = open(path, 'rb').read()
        magic = self.b[:4]
        if magic == b'\xcf\xfa\xed\xfe':
            self.macho()
        elif magic == b'\x7fELF':
            self.elf()
        else:
            raise Skip(f'{path}: neither Mach-O nor ELF')

    def macho(self):
        b = self.b
        self.kind = 'macho'
        self.object = struct.unpack_from('<I', b, 12)[0] == 1
        ncmds, = struct.unpack_from('<I', b, 16)
        p, index, self.secs, symtab = 32, 0, [], None
        for _ in range(ncmds):
            cmd, size = struct.unpack_from('<II', b, p)
            if cmd == 0x19:
                nsects, = struct.unpack_from('<I', b, p + 64)
                q = p + 72
                for _ in range(nsects):
                    index += 1
                    sect = b[q:q + 16].rstrip(b'\0').decode()
                    seg = b[q + 16:q + 32].rstrip(b'\0').decode()
                    addr, ssize = struct.unpack_from('<QQ', b, q + 32)
                    off, = struct.unpack_from('<I', b, q + 48)
                    reloff, nreloc, flags = struct.unpack_from('<III', b, q + 56)
                    zerofill = flags & 0xff in (1, 12, 18)
                    self.secs.append((f'{seg},{sect}', index, addr, ssize, None if zerofill else off))
                    if seg == '__TEXT' and sect == '__text':
                        self.textrelocs = [struct.unpack_from('<iI', b, reloff + 8 * k) for k in range(nreloc)]
                    q += 80
            elif cmd == 0x2:
                symtab = struct.unpack_from('<IIII', b, p + 8)
            p += size
        text = next((s for s in self.secs if s[0] == '__TEXT,__text'), None)
        if text is None or text[4] is None:
            raise Skip(f'{self.path}: no __text')
        self.text = text
        self.syms = []
        self.names = []
        if symtab:
            symoff, nsyms, stroff, _ = symtab
            for i in range(nsyms):
                strx, ntype, nsect, ndesc, value = struct.unpack_from('<IBBHQ', b, symoff + 16 * i)
                end = b.index(b'\0', stroff + strx)
                name = b[stroff + strx:end].decode(errors='replace')
                self.names.append(name)
                if ntype & 0xe0 or ntype & 0x0e != 0x0e or nsect != text[1]:
                    continue
                self.syms.append((value, name, bool(ndesc & 0x0200)))
        self.finish()

    def copy_branch_sites(self):
        for address, info in getattr(self, 'textrelocs', []):
            if info >> 28 == 2 and (info >> 27) & 1 and self.names[info & 0xffffff].lstrip('_').startswith(PREFIX.lstrip('_')):
                yield self.taddr + address

    def elf(self):
        b = self.b
        self.kind = 'elf'
        self.object = struct.unpack_from('<H', b, 16)[0] == 1
        shoff, = struct.unpack_from('<Q', b, 0x28)
        shentsize, shnum, shstrndx = struct.unpack_from('<HHH', b, 0x3a)
        raw = [struct.unpack_from('<IIQQQQIIQQ', b, shoff + i * shentsize) for i in range(shnum)]
        strtab = raw[shstrndx][4]
        self.secs = []
        for i, s in enumerate(raw):
            name = b[strtab + s[0]:b.index(b'\0', strtab + s[0])].decode()
            self.secs.append((name, i, s[3], s[5], None if s[1] == 8 else s[4]))
        self.text = next((s for s in self.secs if s[0] == '.text'), None)
        if self.text is None or self.text[4] is None:
            raise Skip(f'{self.path}: no .text')
        self.syms = []
        for i, s in enumerate(raw):
            if s[1] not in (2, 11):
                continue
            link = raw[s[6]][4]
            for k in range(s[5] // 24):
                stname, info, other, shndx, value, size = struct.unpack_from('<IBBHQQ', b, s[4] + 24 * k)
                if shndx != self.text[1] or info & 0xf not in (0, 1, 2):
                    continue
                name = b[link + stname:b.index(b'\0', link + stname)].decode(errors='replace')
                if name.startswith('$'):
                    continue
                self.syms.append((value, name, False))
        self.finish()

    def finish(self):
        self.syms = sorted(set(self.syms))
        self.bounds = sorted({a for a, n, alt in self.syms if not alt and not (self.kind == 'macho' and n.endswith('_info'))})
        self.copies = {a: n for a, n, _ in self.syms if n.lstrip('_').startswith(PREFIX.lstrip('_'))}
        name, _, addr, size, off = self.text
        self.taddr, self.tsize = addr, size
        self.words = struct.unpack_from(f'<{size // 4}I', self.b, off)

    def word(self, addr):
        return self.words[(addr - self.taddr) // 4]

    def read64(self, addr):
        for name, _, a, size, off in self.secs:
            if off is not None and a <= addr and addr + 8 <= a + size:
                return struct.unpack_from('<q', self.b, off + addr - a)[0]
        return None

    def region(self, addr):
        i = bisect.bisect_right(self.bounds, addr)
        lo = self.bounds[i - 1] if i else self.taddr
        hi = self.bounds[i] if i < len(self.bounds) else self.taddr + self.tsize
        return lo, hi


def sext(v, bits):
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


def branch_target(addr, w):
    if w & 0xfc000000 == 0x14000000:
        return addr + 4 * sext(w & 0x3ffffff, 26)
    return None


def reads_only(w):
    return (w & 0x3a000000 == 0x38000000 and not w & 0x00c00000
            or w & 0x3e000000 == 0x28000000 and not w & 0x00400000
            or w & 0x7e000000 in (0x34000000, 0x36000000)
            or w & 0xff000010 == 0x54000000
            or w & 0x7c000000 == 0x14000000
            or w & 0xfe000000 == 0xd6000000)


def writer(img, start, reg, lo):
    a = start - 4
    while a >= max(lo, start - 4 * 256):
        w = img.word(a)
        if w & 31 == reg and not reads_only(w):
            return a, w
        a -= 4
    return None, None


def table_address(img, start, reg, lo, depth=0):
    a, w = writer(img, start, reg, lo)
    if a is None or depth > 4:
        return None
    if w & 0xffc00000 == 0x91000000 and (w >> 5) & 31 == reg:
        b, v = writer(img, a, reg, lo)
        if b is not None and v & 0x9f000000 == 0x90000000:
            imm21 = ((v >> 5) & 0x7ffff) << 2 | (v >> 29) & 3
            return (b & ~0xfff) + (sext(imm21, 21) << 12) + ((w >> 10) & 0xfff)
        return None
    if w & 0xffc00000 == 0xf9400000 and (w >> 5) & 31 == 31:
        slot = (w >> 10) & 0xfff
        s = a - 4
        while s >= max(lo, a - 4 * 256):
            v = img.word(s)
            if v & 0xffc003e0 == 0xf90003e0 and (v >> 10) & 0xfff == slot:
                return table_address(img, s, v & 31, lo, depth + 1)
            s -= 4
    return None


def switches(img):
    for i in range(3, len(img.words)):
        w = img.words[i]
        if w & 0xfffffc1f != 0xd61f0000:
            continue
        t = (w >> 5) & 31
        add2, ldr = img.words[i - 1], img.words[i - 2]
        if add2 & 0xff200000 != 0x8b000000 or add2 & 31 != t or (add2 >> 5) & 31 != t or (add2 >> 10) & 0x3f:
            continue
        tab = (add2 >> 16) & 31
        if ldr & 0xfffffc00 != 0xf9400000 or ldr & 31 != t:
            continue
        src = (ldr >> 5) & 31
        first = i - 2
        if src == t:
            add1 = img.words[i - 3]
            if add1 & 0xff200000 != 0x8b000000 or add1 & 31 != t or tab not in ((add1 >> 5) & 31, (add1 >> 16) & 31):
                continue
            first = i - 3
        elif src != tab:
            continue
        addr = img.taddr + 4 * i
        yield addr, img.taddr + 4 * first, tab


def check_image(img):
    to_copy = 0
    for i, w in enumerate(img.words):
        t = branch_target(img.taddr + 4 * i, w)
        if t is not None and t in img.copies:
            to_copy += 1
    found = table_in = first_ok = first_bad = unresolved = 0
    bad = []
    for addr, first, reg in switches(img):
        found += 1
        lo, hi = img.region(addr)
        tab = table_address(img, first, reg, lo)
        if tab is None:
            unresolved += 1
            continue
        if img.kind == 'macho' and lo <= tab < hi:
            table_in += 1
        entry = None
        for k in range(16):
            e = img.read64(tab + 8 * k)
            if e is None:
                break
            if e != 0:
                entry = e
                break
        if entry is not None and lo <= tab + entry < hi:
            first_ok += 1
        else:
            first_bad += 1
            if len(bad) < 5:
                bad.append((hex(addr), hex(tab), None if entry is None else hex(entry & (2 ** 64 - 1)), hex(lo), hex(hi)))
    where = f', table inside it {table_in}' if img.kind == 'macho' else ''
    print(f'{img.path}: {len(img.copies)} copies, {to_copy} b land on a copy; {found} jump-table dispatches, {unresolved} table addresses not found; '
          f'first entry inside the dispatching procedure {first_ok}, outside {first_bad}{where}')
    for item in bad:
        print('   outside: dispatch, table, entry, procedure', item)
    return first_bad


def check_object(img):
    ok = bad = 0
    examples = []
    for a in sorted(img.copies):
        lo, hi = img.region(a)
        words = [img.word(x) for x in range(a, hi, 4)]
        while words and words[-1] in (NOP, 0):
            words.pop()
        if words and branch_target(0, words[-1]) is not None and sum(branch_target(0, w) is not None for w in words) == 1:
            ok += 1
        else:
            bad += 1
            if len(examples) < 5:
                examples.append((img.copies[a], len(words)))
    starts = {}
    for a, n, alt in img.syms:
        if a in img.bounds and (a not in starts or n.lstrip('_').startswith('dsp_')):
            starts[a] = n
    outside = 0
    for site in img.copy_branch_sites():
        lo, _ = img.region(site)
        if not starts.get(lo, '').lstrip('_').startswith('dsp_'):
            outside += 1
            if len(examples) < 5:
                examples.append(('branch to a copy in a procedure without dsp', starts.get(lo), hex(site)))
    return ok, bad, outside, examples


mode, paths = sys.argv[1], sys.argv[2:]
failures = 0
if mode == 'image':
    for p in paths:
        try:
            img = Image(p)
        except Skip as e:
            print('skipped:', e)
            continue
        failures += check_image(img) > 0
else:
    ok = bad = outside = skipped = 0
    examples = []
    for p in paths:
        try:
            img = Image(p)
        except Skip:
            skipped += 1
            continue
        if img.kind != 'macho':
            continue
        o, b_, out, e = check_object(img)
        ok, bad, outside = ok + o, bad + b_, outside + out
        examples += [(p,) + x for x in e][:5 - len(examples)]
    print(f'{len(paths)} objects ({skipped} without code): {ok} copies whose atom holds only the copy, {bad} with more; '
          f'{outside} branches to copies from procedures without a dsp symbol')
    for x in examples:
        print('   found:', x)
    failures = bad + outside
sys.exit(1 if failures else 0)
