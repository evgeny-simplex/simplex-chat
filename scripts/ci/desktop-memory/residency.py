import json
import sys

# Prints, for every anonymous mapping of the process that is not PROT_NONE, the runs of its pages that are resident,
# swapped, or mapped to the shared zero page, read from /proc/<pid>/pagemap (bit 63 present, bit 62 swapped, bits 0-54
# the page frame) and /proc/kpageflags (bit 24 zero page), so that memory can be split at page boundaries that do not
# coincide with mappings. A read of an untouched anonymous page maps the zero page, which pagemap reports present and
# the resident size does not count. Needs root for the page frames and kpageflags.
# Usage: sudo python3 residency.py <pid> > residency.json
# Runs: [first page address, pages, kind], kind r resident, s swapped, z zero page.

PAGE = 4096
PFN_MASK = (1 << 55) - 1
KPF_ZERO_PAGE = 24
pid = sys.argv[1]
out = []
zero = {}


def is_zero(kpageflags, pfn):
    if pfn not in zero:
        kpageflags.seek(pfn * 8)
        data = kpageflags.read(8)
        zero[pfn] = len(data) == 8 and int.from_bytes(data, "little") >> KPF_ZERO_PAGE & 1 == 1
    return zero[pfn]


with open("/proc/%s/maps" % pid) as maps, open("/proc/%s/pagemap" % pid, "rb") as pagemap, open("/proc/kpageflags", "rb") as kpageflags:
    for line in maps:
        parts = line.split(None, 5)
        start, end = (int(x, 16) for x in parts[0].split("-"))
        perms = parts[1]
        path = parts[5].strip() if len(parts) > 5 else ""
        if perms.startswith("---") or (path and not path.startswith("[")) or path.startswith(("[vsyscall", "[vvar", "[vdso")):
            continue
        pagemap.seek(start // PAGE * 8)
        data = pagemap.read((end - start) // PAGE * 8)
        n = len(data) // 8
        entries = memoryview(data[: n * 8]).cast("Q")
        runs = []
        run_start, run_kind = None, None
        for i, e in enumerate(entries):
            if e >> 63 & 1:
                kind = "z" if e & PFN_MASK and is_zero(kpageflags, e & PFN_MASK) else "r"
            else:
                kind = "s" if e >> 62 & 1 else None
            if kind != run_kind:
                if run_kind is not None:
                    runs.append([start + run_start * PAGE, i - run_start, run_kind])
                run_start, run_kind = i, kind
        if run_kind is not None:
            runs.append([start + run_start * PAGE, n - run_start, run_kind])
        out.append({"start": start, "end": end, "perms": perms, "path": path, "runs": runs})
json.dump(out, sys.stdout)
