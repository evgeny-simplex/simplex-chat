import json
import sys

MIB = 2**20


def mib(v):
    return "" if v is None else f"{v / MIB:.1f}"


def cls(s, *names, key="rss"):
    if not s:
        return None
    return sum(s["classes"].get(n, {}).get(key, 0) for n in names)


def at(r, mark):
    for s in r.get("samples", []):
        if s["mark"] == mark:
            return s
    return None


def main():
    data = json.load(open(sys.argv[1]))
    results = data["results"]
    print("## Checkpoints\n")
    for name, c in data["checkpoints"].items():
        print(f"- {name}: {c['contacts']} contacts, {c['groups']} groups")
    print("\n## Memory at rest, MiB (VmRSS and its parts from /proc/pid/smaps)\n")
    print("| run | RTS options | VmRSS | RTS heap | binary code | binary data | malloc and other anonymous | shared libraries | RTS heap held (eventlog) | blocks in use | live at last major GC |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for r in results:
        if "error" in r:
            print(f"| {r['name']} | {' '.join(r['rts'])} | error: {r['error'][:80]} |||||||||")
            continue
        s = at(r, "rest")
        rts = (s or {}).get("rts", {})
        print(f"| {r['name']} | {' '.join(r['rts'])}{' -hT' if r.get('profile') else ''} | {mib(s['status'].get('VmRSS'))} | {mib(cls(s, 'rts heap'))} | {mib(cls(s, 'binary code'))} | {mib(cls(s, 'binary data'))} | {mib(cls(s, 'malloc heap', 'other anonymous'))} | {mib(cls(s, 'shared libraries code', 'shared libraries data'))} | {mib(rts.get('heap'))} | {mib(rts.get('blocks'))} | {mib(rts.get('last_major_live'))} |")
    print("\n## Receiving, MiB and seconds\n")
    print("| run | R1 messages | R1 s | R1 peak RSS | R1 CPU s | RSS after R1 | R2 messages | R2 s | R2 peak RSS | R2 CPU s | RSS after R2 | live after R2 |")
    print("|---|---|---|---|---|---|---|---|---|---|---|---|")
    for r in results:
        if "error" in r or r.get("profile"):
            continue
        r1, r2 = r.get("r1", {}), r.get("r2", {})
        a1, a2 = at(r, "after r1"), at(r, "after r2")
        live2 = (a2 or {}).get("rts", {}).get("last_major_live")
        print(f"| {r['name']} | {r1.get('messages', '')} | {r1.get('received_s', '')} | {mib(r1.get('peak_rss_sampled'))} | {r1.get('cpu_s', '')} | {mib((a1 or {}).get('status', {}).get('VmRSS'))} | {r2.get('messages', '')} | {r2.get('received_s', '')} | {mib(r2.get('peak_rss_sampled'))} | {r2.get('cpu_s', '')} | {mib((a2 or {}).get('status', {}).get('VmRSS'))} | {mib(live2)} |")
    print("\n## RTS totals of each process (+RTS -S summary)\n")
    print("| run | allocated MiB | copied MiB | max residency MiB | total memory in use MiB | fragmentation MiB | gen 0 | gen 1 | GC CPU s | total CPU s |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    for r in results:
        g = r.get("gc_summary") or {}
        if not g:
            continue
        print(f"| {r['name']} | {mib(g.get('allocated'))} | {mib(g.get('copied'))} | {mib(g.get('max_residency'))} | {g.get('total_memory_mib', '')} | {g.get('fragmentation_mib', '')} | {int(g.get('gen0_colls', 0))} | {int(g.get('gen1_colls', 0))} | {g.get('gc_cpu', '')} | {g.get('total_cpu', '')} |")
    profiles = [r for r in results if r.get("heap_profile")]
    if profiles:
        print("\n## Heap by closure type at the last census (-hT), KiB\n")
        last = {}
        for r in profiles:
            rest = at(r, "rest")
            before = [p for p in r["heap_profile"] if rest and p["t"] <= rest["t"]]
            if before:
                last[f"{r['name']} rest"] = before[-1]["types"]
            last[f"{r['name']} end"] = r["heap_profile"][-1]["types"]
        totals = {}
        for types in last.values():
            for k, v in types.items():
                totals[k] = max(totals.get(k, 0), v)
        top = sorted(totals, key=totals.get, reverse=True)[:40]
        names = list(last)
        print("| closure | " + " | ".join(names) + " |")
        print("|---" * (len(names) + 1) + "|")
        print("| total | " + " | ".join(f"{sum(last[n].values()) / 1024:.0f}" for n in names) + " |")
        for k in top:
            print(f"| {k} | " + " | ".join(f"{last[n].get(k, 0) / 1024:.0f}" for n in names) + " |")


main()
