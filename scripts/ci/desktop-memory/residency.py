import json
import sys

# Prints, for every anonymous mapping of the process that is not PROT_NONE, the runs of its pages that are resident or
# swapped, read from /proc/<pid>/pagemap (bit 63 present, bit 62 swapped), so that memory can be split at page
# boundaries that do not coincide with mappings. Needs root to read another user's pagemap.
# Usage: sudo python3 residency.py <pid> > residency.json

PAGE = 4096
pid = sys.argv[1]
out = []
with open("/proc/%s/maps" % pid) as maps, open("/proc/%s/pagemap" % pid, "rb") as pagemap:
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
            kind = "r" if e >> 63 & 1 else ("s" if e >> 62 & 1 else None)
            if kind != run_kind:
                if run_kind is not None:
                    runs.append([start + run_start * PAGE, i - run_start, run_kind])
                run_start, run_kind = i, kind
        if run_kind is not None:
            runs.append([start + run_start * PAGE, n - run_start, run_kind])
        out.append({"start": start, "end": end, "perms": perms, "path": path, "runs": runs})
json.dump(out, sys.stdout)
