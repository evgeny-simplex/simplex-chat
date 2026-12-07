import collections
import struct
import sys
import zipfile

V1_SUFFIXES = ('.SF', '.RSA', '.DSA', '.EC')


def is_v1(name):
    return name == 'META-INF/MANIFEST.MF' or (name.startswith('META-INF/') and name.count('/') == 1 and name.endswith(V1_SUFFIXES))


def entries(path):
    out = []
    with zipfile.ZipFile(path) as z, open(path, 'rb') as f:
        for i in z.infolist():
            f.seek(i.header_offset)
            hdr = f.read(30)
            n, m = struct.unpack('<HH', hdr[26:30])
            f.seek(i.header_offset + 30 + n)
            extra = f.read(m)
            data = f.read(i.compress_size)
            out.append((i, extra, data))
    return out


def extra_kind(extra):
    if not extra:
        return 'none'
    if set(extra) == {0}:
        return 'zero bytes'
    if len(extra) >= 4 and struct.unpack('<H', extra[:2])[0] == 0xd935:
        return '0xd935'
    return 'other'


def fields(i):
    return (i.CRC, i.file_size, i.compress_type, i.compress_size, i.date_time, i.external_attr, i.internal_attr, i.create_system, i.create_version, i.extract_version, i.flag_bits, i.extra, i.comment)


a_path, b_path = sys.argv[1], sys.argv[2]
a = entries(a_path)
b = entries(b_path)
print(f'{a_path}: {len(a)} entries; {b_path}: {len(b)} entries')
for label, es in (('first', a), ('second', b)):
    v1 = [i.filename for i, _, _ in es if is_v1(i.filename)]
    kinds = collections.Counter(extra_kind(x) for i, x, _ in es if i.compress_type == 0)
    print(f'{label}: v1 signature files {v1}; local extra fields of stored entries {dict(kinds)}')
a = [e for e in a if not is_v1(e[0].filename)]
b = [e for e in b if not is_v1(e[0].filename)]
names_a = [i.filename for i, _, _ in a]
names_b = [i.filename for i, _, _ in b]
if names_a == names_b:
    print(f'entry names and order: equal, {len(names_a)} entries without v1 signature files')
else:
    print('entry names or order: differ')
    print('  only in first', sorted(set(names_a) - set(names_b))[:10])
    print('  only in second', sorted(set(names_b) - set(names_a))[:10])
    for k, (x, y) in enumerate(zip(names_a, names_b)):
        if x != y:
            print(f'  first order difference at {k}: {x} | {y}')
            break
bi = {i.filename: (i, x, d) for i, x, d in b}
diff_fields = collections.Counter()
diff_data = 0
diff_extra = 0
examples = []
for i, x, d in a:
    other = bi.get(i.filename)
    if other is None:
        continue
    j, y, e = other
    if fields(i) != fields(j):
        diff_fields[i.filename.split('/')[0]] += 1
        if len(examples) < 5:
            examples.append((i.filename, fields(i), fields(j)))
    if d != e:
        diff_data += 1
    if x != y:
        diff_extra += 1
print(f'entries with other central fields: {sum(diff_fields.values())} {dict(diff_fields)}')
for ex in examples:
    print('  ', ex)
print(f'entries with other compressed data: {diff_data}')
print(f'entries with other local extra fields: {diff_extra}')
