#!/usr/bin/env python3

import gzip
import re
import struct
import sys
from collections import Counter, defaultdict

MH_MAGIC_64 = 0xFEEDFACF
MH_SUBSECTIONS_VIA_SYMBOLS = 0x2000
LC_SEGMENT_64 = 0x19
LC_SYMTAB = 0x2
N_STAB = 0xE0
N_TYPE = 0x0E
N_SECT = 0x0E
N_ALT_ENTRY = 0x0200

MAP_OBJECT = re.compile(r"^\[\s*(\d+)\]\s+(.*)$")
MAP_SYMBOL = re.compile(r"^(0x[0-9A-Fa-f]+|<<dead>>)\s+(0x[0-9A-Fa-f]+)\s+\[\s*(\d+)\]\s+(.*)$")
MEMBER = re.compile(r"\(([^()]+\.o)\)$")


def members(data):
    if data[:8] != b"!<arch>\n":
        raise ValueError("not an ar archive")
    pos = 8
    while pos + 60 <= len(data):
        header = data[pos:pos + 60]
        name = header[:16].decode().strip()
        size = int(header[48:58].decode().strip())
        body = data[pos + 60:pos + 60 + size]
        if name.startswith("#1/"):
            name_len = int(name[3:])
            name = body[:name_len].rstrip(b"\0").decode()
            body = body[name_len:]
        if not name.startswith("__.SYMDEF"):
            yield name, body
        pos += 60 + size + (size % 2)


def text_symbols(obj):
    magic, _, _, _, ncmds, _, flags, _ = struct.unpack_from("<IiiIIIII", obj, 0)
    if magic != MH_MAGIC_64:
        return None
    sections = []
    symtab = None
    pos = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", obj, pos)
        if cmd == LC_SEGMENT_64:
            nsects = struct.unpack_from("<I", obj, pos + 64)[0]
            for s in range(nsects):
                sect = pos + 72 + 80 * s
                sectname = obj[sect:sect + 16].rstrip(b"\0").decode()
                segname = obj[sect + 16:sect + 32].rstrip(b"\0").decode()
                addr, size = struct.unpack_from("<QQ", obj, sect + 32)
                sections.append((segname, sectname, addr, size))
        elif cmd == LC_SYMTAB:
            symtab = struct.unpack_from("<IIII", obj, pos + 8)
        pos += cmdsize
    text = [i + 1 for i, s in enumerate(sections) if s[:2] == ("__TEXT", "__text")]
    if not text or not symtab:
        return flags, []
    text_index = text[0]
    text_addr = sections[text_index - 1][2]
    symoff, nsyms, stroff, _ = symtab
    syms = []
    for i in range(nsyms):
        n_strx, n_type, n_sect, n_desc, n_value = struct.unpack_from("<IBBHQ", obj, symoff + 16 * i)
        if n_type & N_STAB or n_type & N_TYPE != N_SECT or n_sect != text_index:
            continue
        end = obj.index(b"\0", stroff + n_strx)
        name = obj[stroff + n_strx:end].decode(errors="replace")
        if name.startswith("l"):
            continue
        syms.append((n_value - text_addr, name, bool(n_desc & N_ALT_ENTRY)))
    syms.sort()
    return flags, syms


def read_map(path):
    objects = {}
    live = {}
    dead = set()
    part = None
    opener = gzip.open if path.endswith(".gz") else open
    with opener(path, "rt", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("# Object files:"):
                part = "objects"
                continue
            if line.startswith("# Sections:"):
                part = "sections"
                continue
            if line.startswith("# Symbols:"):
                part = "live"
                continue
            if line.startswith("# Dead Stripped Symbols:"):
                part = "dead"
                continue
            if not line or line.startswith("#"):
                continue
            if part == "objects":
                m = MAP_OBJECT.match(line)
                if m:
                    objects[int(m.group(1))] = m.group(2)
            elif part in ("live", "dead"):
                m = MAP_SYMBOL.match(line)
                if not m:
                    continue
                key = (int(m.group(3)), m.group(4))
                if part == "live":
                    live.setdefault(key, int(m.group(1), 16))
                else:
                    dead.add(key)
    return objects, live, dead


def main():
    archive, link_map = sys.argv[1], sys.argv[2]
    objects, live, dead = read_map(link_map)
    names_by_index = defaultdict(set)
    for idx, name in list(live) + list(dead):
        names_by_index[idx].add(name)
    candidates = defaultdict(list)
    for idx, path in objects.items():
        m = MEMBER.search(path)
        if m and "libHSsimplex-chat" in path:
            candidates[m.group(1)].append(idx)

    counts = Counter()
    examples = defaultdict(list)
    data = open(archive, "rb").read()
    for member, body in members(data):
        result = text_symbols(body)
        if result is None:
            continue
        flags, syms = result
        counts["objects"] += 1
        if not flags & MH_SUBSECTIONS_VIA_SYMBOLS:
            counts["objects without the flag"] += 1
            if len(examples["objects without the flag"]) < 20:
                examples["objects without the flag"].append(member)
            continue
        if not syms:
            continue
        counts["flagged objects with text symbols"] += 1
        names = {name for _, name, _ in syms}
        best = max(candidates.get(member, []), key=lambda i: len(names & names_by_index[i]), default=None)
        if best is None or not names & names_by_index[best]:
            counts["flagged objects not in the link"] += 1
            continue
        counts["flagged objects in the link"] += 1
        atoms = []
        for offset, name, alt in syms:
            if not alt or not atoms:
                atoms.append([offset, name, []])
            atoms[-1][2].append((offset, name))
        procs = []
        for atom in atoms:
            if atom[1].startswith("_dsp_") or not procs:
                procs.append([])
            procs[-1].append(atom)
        for proc in procs:
            proc_syms = [s for atom in proc for s in atom[2]]
            states = [(best, name) in live for _, name in proc_syms]
            counts["procs"] += 1
            counts["atoms"] += len(proc)
            if not any(states):
                counts["procs dead"] += 1
                continue
            if not all(states):
                counts["procs partly kept"] += 1
                if len(examples["procs partly kept"]) < 10:
                    examples["procs partly kept"].append(
                        member + ": " + ", ".join(n + ("" if s else " (dead)") for (_, n), s in zip(proc_syms, states)))
                continue
            deltas = {live[(best, name)] - offset for offset, name in proc_syms}
            if len(deltas) != 1:
                counts["procs kept, layout changed"] += 1
                if len(examples["procs kept, layout changed"]) < 10:
                    examples["procs kept, layout changed"].append(member + ": " + proc_syms[0][1])
                continue
            counts["procs kept whole"] += 1
        for i, atom in enumerate(atoms):
            for offset, name in atom[2]:
                if not name.endswith("_info") or (best, name) not in live:
                    continue
                counts["kept info labels"] += 1
                holder = atom if offset > atom[0] else (atoms[i - 1] if i > 0 else None)
                if holder is None:
                    counts["kept info labels at the start of the section"] += 1
                    continue
                key = (best, holder[1])
                if key not in live:
                    counts["kept info labels, info table in a dead atom"] += 1
                    if len(examples["info table in a dead atom"]) < 10:
                        examples["info table in a dead atom"].append(f"{member}: {name} after {holder[1]}")
                elif live[(best, name)] - live[key] != offset - holder[0]:
                    counts["kept info labels, info table moved"] += 1
                    if len(examples["info table moved"]) < 10:
                        examples["info table moved"].append(f"{member}: {name} after {holder[1]}")
                else:
                    counts["kept info labels, info table in place"] += 1

    for key, value in counts.items():
        print(f"{key}\t{value}")
    for key, lines in examples.items():
        print(f"== examples: {key}")
        for line in lines:
            print(line)


if __name__ == "__main__":
    main()
