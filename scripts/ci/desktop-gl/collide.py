#!/usr/bin/env python3

# Lists the dynamic symbols that both a library bundled with the desktop app and a system library define,
# and the bundled libraries with the soname of a system library.
# Usage: scripts/ci/desktop-gl/collide.py <resources dir> [<maps file> ...]
# System libraries: those the maps files of the app's processes list, and every library in /usr/lib/x86_64-linux-gnu.

import os
import subprocess
import sys

SYSTEM_DIR = "/usr/lib/x86_64-linux-gnu"
IGNORED = {"_init", "_fini", "_edata", "_end", "__bss_start"}


def is_elf(path):
    try:
        with open(path, "rb") as f:
            return f.read(4) == b"\x7fELF"
    except OSError:
        return False


def exports(path):
    out = subprocess.run(["nm", "-D", "--defined-only", path], capture_output=True, text=True).stdout
    names = set()
    for line in out.splitlines():
        parts = line.split()
        if len(parts) == 3 and parts[1] != "A":
            names.add(parts[2].split("@")[0])
    return names - IGNORED


def soname(path):
    out = subprocess.run(["readelf", "-d", path], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "(SONAME)" in line:
            return line.split("[", 1)[1].rstrip("]")
    return None


def elf_files(root):
    for d, _, files in os.walk(root):
        for f in files:
            p = os.path.join(d, f)
            if not os.path.islink(p) and is_elf(p):
                yield p


def main():
    res = os.path.realpath(sys.argv[1])
    app = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(res))))
    mapped = set()
    for maps in sys.argv[2:]:
        if not os.path.exists(maps):
            continue
        with open(maps) as f:
            for line in f:
                parts = line.split()
                if len(parts) >= 6 and parts[5].startswith("/") and ".so" in parts[5]:
                    p = os.path.realpath(parts[5])
                    if not p.startswith(app + "/") and is_elf(p):
                        mapped.add(p)
    system = {os.path.realpath(p) for p in elf_files(SYSTEM_DIR) if ".so" in os.path.basename(p)} | mapped
    system_exports = {p: exports(p) for p in sorted(system)}
    soname_of = {p: soname(p) for p in system}
    system_sonames = {}
    for p, s in soname_of.items():
        if s:
            system_sonames.setdefault(s, []).append(p)
    print(f"bundled libraries in {res}; system libraries: {len(system)}, mapped in the app: {len(mapped)}")
    for b in sorted(elf_files(res)):
        rel = os.path.relpath(b, res)
        names = exports(b)
        s = soname(b)
        if s in system_sonames:
            print(f"SONAME {rel}: {s} also in {', '.join(sorted(system_sonames[s]))}")
        for p, sys_names in system_exports.items():
            common = names & sys_names
            if common and soname_of[p] != s:
                where = "mapped" if p in mapped else "installed"
                print(f"SYMBOLS {rel} / {p} ({where}): {len(common)}: {' '.join(sorted(common)[:12])}")


main()
