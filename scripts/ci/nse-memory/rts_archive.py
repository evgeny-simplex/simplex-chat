import struct

LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x2


def members(data):
    p = 8
    while p + 60 <= len(data):
        name = data[p:p + 16].decode("ascii", "replace").strip()
        size = int(data[p + 48:p + 58].decode().strip())
        body = p + 60
        if name.startswith("#1/"):
            n = int(name[3:])
            name = data[body:body + n].rstrip(b"\0").decode("ascii", "replace")
            body += n
        yield name, body
        p = p + 60 + size + (size & 1)


def symbols(data, base, symoff, nsyms, stroff):
    names = []
    for i in range(nsyms):
        strx = struct.unpack_from("<I", data, base + symoff + 16 * i)[0]
        end = data.index(b"\0", base + stroff + strx)
        names.append(data[base + stroff + strx:end].decode())
    return names


def text_section(data, base):
    _, _, _, _, ncmds, _, _, _ = struct.unpack_from("<IiiIIIII", data, base)
    p = base + 32
    text = symtab = None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, p)
        if cmd == LC_SEGMENT_64:
            nsects = struct.unpack_from("<I", data, p + 64)[0]
            for s in range(nsects):
                q = p + 72 + 80 * s
                sect = data[q:q + 16].rstrip(b"\0").decode()
                seg = data[q + 16:q + 32].rstrip(b"\0").decode()
                if (seg, sect) == ("__TEXT", "__text"):
                    offset, _, reloff, nreloc = struct.unpack_from("<IIII", data, q + 48)
                    text_size = struct.unpack_from("<Q", data, q + 40)[0]
                    text = (offset, reloff, nreloc, text_size)
        elif cmd == LC_SYMTAB:
            symtab = struct.unpack_from("<IIII", data, p + 8)
        p += size
    return text, symtab
