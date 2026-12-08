import argparse
import datetime
import json
import os
import random
import shutil
import sqlite3
import statistics
import subprocess
import sys
import time
import traceback
from itertools import islice
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "pg-probe-chatlist"))

import gen_data
from chatlist_runtime import executable, refs_json, resolve_refs, rows_digest

PRAGMAS = "PRAGMA busy_timeout = 100; PRAGMA foreign_keys = ON; PRAGMA secure_delete = ON; PRAGMA auto_vacuum = FULL;"
BATCH = 1000
AGED_SHARE = 0.3
COLD = [
    "users.contacts_count",
    "users.groups_count",
    "users.silent_count",
    "chatlist.direct.all.last",
    "chatlist.group.all.last",
    "stats.group_unread_count.main",
    "first_unread",
    "first_unread.no_unread_profile",
    "diag.first_unread.group_by_text",
    "diag.first_unread.group_by_text.no_unread_profile",
    "search.all_items.last",
    "search.all_items.after",
    "search.all_items.before",
    "search.all_items.last_empty",
    "page.group_main.before.newest",
    "page.group_main.after.oldest",
    "page.group_main.before.middle",
    "around.group_main.initial",
    "around.group_main.jump",
    "around.direct.jump",
]


def log(msg):
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def connect(path, temp_store="MEMORY"):
    c = sqlite3.connect(path, isolation_level=None)
    c.executescript(PRAGMAS + f" PRAGMA temp_store = {temp_store};")
    return c


def ts_value(v):
    if isinstance(v, datetime.datetime):
        return v.astimezone(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f")
    if isinstance(v, bool):
        return int(v)
    return v


def create_base(path, schema, scale):
    c = sqlite3.connect(path, isolation_level=None)
    c.execute("PRAGMA auto_vacuum = FULL")
    text = "\n".join(l for l in Path(schema).read_text().splitlines() if not l.startswith("CREATE TABLE sqlite_sequence"))
    c.executescript(text)
    start = time.time()
    world = gen_data.World(scale)
    log(f"world planned in {time.time() - start:.1f}s: {world.n} items")
    loaded = {}
    c.execute("BEGIN")
    for t in world.tables():
        have = [r[1] for r in c.execute(f"PRAGMA table_info({t.name})")]
        if not have:
            log(f"{t.name}: absent from the schema, skipped")
            for _ in t.rows():
                pass
            continue
        cols = t.columns + t.head_columns
        keep = [k for k, col in enumerate(cols) if col in have]
        sql = f"INSERT INTO {t.name} ({', '.join(cols[k] for k in keep)}) VALUES ({', '.join('?' * len(keep))})"
        source = iter(t.rows())
        n = 0
        start = time.time()
        while chunk := list(islice(source, 10000)):
            c.executemany(sql, [[ts_value(r[k]) for k in keep] for r in chunk])
            n += len(chunk)
        loaded[t.name] = {"rows": n, "skipped_columns": [col for col in cols if col not in have]}
        log(f"{t.name}: {n} rows in {time.time() - start:.1f}s, skipped columns {loaded[t.name]['skipped_columns']}")
    c.execute("COMMIT")
    c.close()
    return loaded


def age(path):
    c = connect(path)
    cols = [r[1] for r in c.execute("PRAGMA table_info(chat_items)") if r[1] != "chat_item_id"]
    total = c.execute("SELECT COUNT(*) FROM chat_items").fetchone()[0]
    oldest = [r[0] for r in c.execute(f"SELECT chat_item_id FROM chat_items ORDER BY created_at, chat_item_id LIMIT {int(total * AGED_SHARE)}")]
    rng = random.Random(8315)
    t0 = datetime.datetime(2026, 11, 24, tzinfo=datetime.timezone.utc)
    ins = f"INSERT INTO chat_items ({', '.join(cols)}) VALUES ({', '.join('?' * len(cols))})"
    ts_cols = [k for k, col in enumerate(cols) if col in ("item_ts", "created_at", "updated_at")]
    msg_col = cols.index("created_by_msg_id")
    shared_col = cols.index("shared_msg_id")
    start = time.time()
    k = 0
    for b in range(0, len(oldest), BATCH):
        ids = oldest[b:b + BATCH]
        marks = ", ".join("?" * len(ids))
        c.execute("BEGIN IMMEDIATE")
        c.execute(f"DELETE FROM files WHERE chat_item_id IN ({marks})", ids)
        c.execute(f"DELETE FROM chat_items WHERE chat_item_id IN ({marks})", ids)
        lo, hi = c.execute("SELECT MIN(chat_item_id), MAX(chat_item_id) FROM chat_items").fetchone()
        sample = [rng.randint(lo, hi) for _ in range(len(ids) * 2)]
        rows = c.execute(f"SELECT {', '.join(cols)} FROM chat_items WHERE chat_item_id IN ({', '.join('?' * len(sample))}) LIMIT {len(ids)}", sample).fetchall()
        new = []
        for r in rows:
            r = list(r)
            ts = (t0 + datetime.timedelta(seconds=k)).strftime("%Y-%m-%d %H:%M:%S.%f")
            k += 1
            for i in ts_cols:
                r[i] = ts
            r[msg_col] = None
            r[shared_col] = os.urandom(12) if r[shared_col] is not None else None
            new.append(r)
        c.executemany(ins, new)
        c.execute("COMMIT")
    n = c.execute("SELECT COUNT(*) FROM chat_items").fetchone()[0]
    c.close()
    log(f"aged: {len(oldest)} deleted, {k} inserted in {time.time() - start:.1f}s, {n} items")
    return {"deleted": len(oldest), "inserted": k, "items": n, "seconds": time.time() - start}


def migration_up(path):
    text = Path(path).read_text()
    return text.split("[sql|\n")[1].split("|]")[0]


def migrate(path, up):
    c = connect(path)
    start = time.time()
    c.executescript("BEGIN IMMEDIATE;\n" + up + "\nCOMMIT;")
    c.close()
    return time.time() - start


def vacuum_child(path, temp_store):
    c = connect(path, temp_store)
    start = time.time()
    c.execute("VACUUM")
    print(json.dumps({"vacuum_s": time.time() - start}), flush=True)


def vacuum(src, dst, temp_store):
    shutil.copyfile(src, dst)
    p = subprocess.run(["/usr/bin/time", "-f", "TIME %e %M", sys.executable, __file__, "vacuum", dst, temp_store], capture_output=True, text=True)
    if p.returncode != 0:
        raise RuntimeError(p.stderr)
    timing = [l for l in p.stderr.splitlines() if l.startswith("TIME ")][-1].split()
    inner = json.loads(p.stdout.strip().splitlines()[-1])
    return {"temp_store": temp_store, "vacuum_s": inner["vacuum_s"], "process_s": float(timing[1]), "max_rss_kb": int(timing[2])}


def btree_stats(c, page_size):
    span = page_size // 5 + 1
    is_ptrmap = lambda n: n >= 2 and (n - 2) % span == 0
    names = [r[0] for r in c.execute("SELECT name FROM sqlite_master WHERE tbl_name = 'chat_items' AND type IN ('table', 'index') ORDER BY name")]
    out = {}
    for name in names:
        rows = sorted(c.execute("SELECT path, pageno, pagetype, pgsize, unused FROM dbstat WHERE name = ?", (name,)).fetchall())
        leaves = [r[1] for r in rows if r[2] == "leaf"]
        follow = sum(1 for a, b in zip(leaves, leaves[1:]) if b - a == 1 or (b - a == 2 and is_ptrmap(a + 1)))
        out[name] = {
            "pages": len(rows),
            "leaf_pages": len(leaves),
            "unused_share": sum(r[4] for r in rows) / max(1, sum(r[3] for r in rows)),
            "leaf_followed_share": follow / max(1, len(leaves) - 1),
        }
    total = c.execute("SELECT COUNT(*), SUM(unused), SUM(pgsize) FROM dbstat").fetchone()
    out["*all btrees*"] = {"pages": total[0], "unused_share": total[1] / total[2]}
    return out


def file_metrics(path):
    c = connect(path)
    page_size = c.execute("PRAGMA page_size").fetchone()[0]
    m = {
        "file_bytes": os.path.getsize(path),
        "page_size": page_size,
        "page_count": c.execute("PRAGMA page_count").fetchone()[0],
        "freelist_count": c.execute("PRAGMA freelist_count").fetchone()[0],
        "auto_vacuum": c.execute("PRAGMA auto_vacuum").fetchone()[0],
        "quick_check": c.execute("PRAGMA quick_check").fetchone()[0],
    }
    start = time.time()
    m["btrees"] = btree_stats(c, page_size)
    log(f"{Path(path).name}: dbstat in {time.time() - start:.1f}s")
    c.close()
    return m


def drop_caches():
    subprocess.run(["sudo", "sh", "-c", "sync && echo 3 > /proc/sys/vm/drop_caches"], check=True)


def run_parts(c, parts):
    start = time.perf_counter()
    got = [c.execute(p["sql"], p["rows"][0]).fetchall() for p in parts]
    return (time.perf_counter() - start) * 1000, got


def measure_reads(paths, cat, refs, runs):
    conns = {s: connect(p) for s, p in paths.items()}
    states = list(paths)
    results = {}
    for st in cat["statements"]:
        if st["kind"] != "read" or st["group"] == "member expiration":
            continue
        try:
            parts = [executable(p, refs, "sqlite") for p in st["after"]]
            for s in states:
                run_parts(conns[s], parts)
            first, _ = run_parts(conns[states[0]], parts)
            n = runs if first < 1000 else max(3, runs // 3)
            walls = {s: [] for s in states}
            digests = {}
            for k in range(n):
                for s in (states if k % 2 == 0 else states[::-1]):
                    ms, got = run_parts(conns[s], parts)
                    walls[s].append(ms)
                    digests[s] = [rows_digest(g) for g in got]
            r = {"group": st["group"], "runs": n, "warm_ms": {s: statistics.median(walls[s]) for s in states}, "rows_equal": len(set(map(tuple, digests.values()))) == 1}
            results[st["id"]] = r
            log(f"read {st['id']}: " + " / ".join(f"{s} {r['warm_ms'][s]:.2f}" for s in states) + f" ms, rows equal {r['rows_equal']}")
        except Exception as e:
            results[st["id"]] = {"error": repr(e), "trace": traceback.format_exc()}
            log(f"read {st['id']}: ERROR {e!r}")
    for c in conns.values():
        c.close()
    for st in cat["statements"]:
        if st["id"] not in COLD or "error" in results.get(st["id"], {"error": 1}):
            continue
        parts = [executable(p, refs, "sqlite") for p in st["after"]]
        colds = {s: [] for s in states}
        for k in range(3):
            for s in (states if k % 2 == 0 else states[::-1]):
                drop_caches()
                c = connect(paths[s])
                ms, _ = run_parts(c, parts)
                c.close()
                colds[s].append(ms)
        results[st["id"]]["cold_ms"] = {s: statistics.median(colds[s]) for s in states}
        log(f"cold {st['id']}: " + " / ".join(f"{s} {results[st['id']]['cold_ms'][s]:.1f}" for s in states) + " ms")
    return results


def gains(metrics, reads):
    out = []
    s1, s2 = metrics["migrated"], metrics["vacuumed"]
    shrink = (s1["file_bytes"] - s2["file_bytes"]) / s1["file_bytes"]
    if shrink > 0.01:
        out.append({"what": "file", "shrink": shrink})
    for rid, r in reads.items():
        for kind in ("warm_ms", "cold_ms"):
            if kind in r:
                a, b = r[kind]["migrated"], r[kind]["vacuumed"]
                if b < 0.8 * a and a - b > 2:
                    out.append({"what": rid, "kind": kind, "migrated": a, "vacuumed": b})
    return out


def study(name, base, work, up, cat, runs, aged):
    res = {}
    s0 = work / f"{name}-s0.db"
    s1 = work / f"{name}-migrated.db"
    s2 = work / f"{name}-vacuumed.db"
    s2f = work / f"{name}-vacuumed-file.db"
    shutil.copyfile(base, s0)
    if aged:
        res["aging"] = age(s0)
    res["before_migration"] = {k: v for k, v in file_metrics(s0).items() if k != "btrees"}
    res["migration_s"] = migrate(s0, up)
    log(f"{name}: migration in {res['migration_s']:.1f}s")
    s0.rename(s1)
    res["vacuum_memory"] = vacuum(s1, s2, "MEMORY")
    log(f"{name}: VACUUM MEMORY {res['vacuum_memory']}")
    res["vacuum_file"] = vacuum(s1, s2f, "FILE")
    log(f"{name}: VACUUM FILE {res['vacuum_file']}")
    s2f.unlink()
    res["metrics"] = {"migrated": file_metrics(s1), "vacuumed": file_metrics(s2)}
    c = connect(str(s1))
    refs, counts = resolve_refs(lambda q: c.execute(q).fetchall())
    c.close()
    res["refs"] = refs_json(refs)
    res["pivot_set_counts"] = counts
    res["reads"] = measure_reads({"migrated": str(s1), "vacuumed": str(s2)}, cat, refs, runs)
    res["gains"] = gains(res["metrics"], res["reads"])
    s1.unlink()
    s2.unlink()
    return res


def summary(report):
    lines = ["## VACUUM probe", "", f"SQLite {report['sqlite_version']}, scale {report['scale']}", ""]
    for name in ("fresh", "aged"):
        r = report.get(name)
        if not r or "metrics" not in r:
            continue
        m1, m2 = r["metrics"]["migrated"], r["metrics"]["vacuumed"]
        ci1, ci2 = m1["btrees"]["chat_items"], m2["btrees"]["chat_items"]
        lines += [
            f"### {name}", "",
            "| metric | migrated | vacuumed |", "|---|---|---|",
            f"| file bytes | {m1['file_bytes']:,} | {m2['file_bytes']:,} |",
            f"| free pages | {m1['freelist_count']} | {m2['freelist_count']} |",
            f"| unused share, all btrees | {m1['btrees']['*all btrees*']['unused_share']:.3f} | {m2['btrees']['*all btrees*']['unused_share']:.3f} |",
            f"| chat_items unused share | {ci1['unused_share']:.3f} | {ci2['unused_share']:.3f} |",
            f"| chat_items leaves followed by the next page | {ci1['leaf_followed_share']:.3f} | {ci2['leaf_followed_share']:.3f} |",
            "",
            f"Migration {r['migration_s']:.1f} s; VACUUM MEMORY {r['vacuum_memory']['vacuum_s']:.1f} s, max RSS {r['vacuum_memory']['max_rss_kb'] // 1024} MB; "
            f"VACUUM FILE {r['vacuum_file']['vacuum_s']:.1f} s, max RSS {r['vacuum_file']['max_rss_kb'] // 1024} MB", "",
            "| read | warm migrated | warm vacuumed | cold migrated | cold vacuumed |", "|---|---|---|---|---|",
        ]
        for rid, x in r["reads"].items():
            if "warm_ms" not in x:
                continue
            cold = x.get("cold_ms")
            lines.append(f"| {rid} | {x['warm_ms']['migrated']:.2f} | {x['warm_ms']['vacuumed']:.2f} | "
                         + (f"{cold['migrated']:.1f} | {cold['vacuumed']:.1f} |" if cold else " | |"))
        lines += ["", f"Gains by D1: {len(r['gains'])}", ""]
    lines.append(f"**Decision by D1: {report['decision']}**")
    return "\n".join(lines)


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "vacuum":
        vacuum_child(sys.argv[2], sys.argv[3])
        return
    ap = argparse.ArgumentParser()
    ap.add_argument("--schema", required=True)
    ap.add_argument("--migration", required=True)
    ap.add_argument("--catalog", required=True)
    ap.add_argument("--scale", type=float, default=1.0)
    ap.add_argument("--runs", type=int, default=15)
    ap.add_argument("--work", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    work, out = Path(args.work), Path(args.out)
    work.mkdir(parents=True, exist_ok=True)
    out.mkdir(parents=True, exist_ok=True)
    cat = json.loads(Path(args.catalog).read_text())
    up = migration_up(args.migration)
    try:
        sqlite3.connect(":memory:").execute("SELECT COUNT(*) FROM dbstat").fetchone()
    except sqlite3.OperationalError as e:
        raise SystemExit(f"dbstat is not available in this SQLite build: {e}")
    report = {"sqlite_version": sqlite3.sqlite_version, "scale": args.scale, "runs": args.runs, "migration_up": up}
    base = work / "base.db"
    report["loaded"] = create_base(str(base), args.schema, args.scale)
    raw = out / "vacuum-probe.json"
    for name, aged in (("fresh", False), ("aged", True)):
        try:
            report[name] = study(name, base, work, up, cat, args.runs, aged)
        except Exception as e:
            report[name] = {"error": repr(e), "trace": traceback.format_exc()}
            log(f"{name}: ERROR {e!r}")
        raw.write_text(json.dumps(report, indent=1, default=str))
    ok = all("gains" in report[n] for n in ("fresh", "aged"))
    report["decision"] = ("VACUUM gives nothing" if not report["fresh"]["gains"] and not report["aged"]["gains"] else "VACUUM gives a gain") if ok else "incomplete"
    raw.write_text(json.dumps(report, indent=1, default=str))
    text = summary(report)
    (out / "summary.md").write_text(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write(text + "\n")
    log(report["decision"])


if __name__ == "__main__":
    main()
