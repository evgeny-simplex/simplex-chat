import argparse
import json
import statistics
import sys
import time
import traceback
from itertools import islice
from pathlib import Path

import psycopg

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_data
from chatlist_runtime import executable, refs_json, resolve_refs, rows_digest

DBS = {"before": "probe_before", "after": "probe_after"}
SIDES = list(DBS)
COPY_CHUNK = 100_000
SETTINGS = ["server_version", "shared_buffers", "work_mem", "effective_cache_size", "random_page_cost", "jit", "max_parallel_workers_per_gather", "autovacuum", "fsync", "synchronous_commit"]


def log(msg):
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def connect(db, autocommit=True):
    return psycopg.connect(host="localhost", user="postgres", dbname=db, autocommit=autocommit, options="-c statement_timeout=900000")


def rotate(xs, k):
    k %= len(xs)
    return xs[k:] + xs[:k]


def create_databases(schemas, setup_sql):
    with connect("postgres") as admin:
        for side, db in DBS.items():
            admin.execute(f"DROP DATABASE IF EXISTS {db}")
            admin.execute(f"CREATE DATABASE {db}")
            with connect(db) as c:
                c.execute(Path(schemas[side]).read_text())
            admin.execute(f"ALTER DATABASE {db} SET search_path = test_chat_schema")
            with connect(db) as c:
                c.execute(Path(setup_sql).read_text())
            log(f"{db}: schema {schemas[side]} loaded")


def load_data(world):
    loaded = {}
    for side, db in DBS.items():
        counts = {}
        with connect(db, autocommit=False) as c:
            for t in world.tables():
                cols = t.columns + t.head_columns
                start = time.time()
                rows = 0
                source = iter(t.rows())
                with c.cursor() as cur:
                    while chunk := list(islice(source, COPY_CHUNK)):
                        with cur.copy(f"COPY {t.name} ({', '.join(cols)}) FROM STDIN") as cp:
                            for row in chunk:
                                cp.write_row(row[:len(cols)])
                        rows += len(chunk)
                counts[t.name] = rows
                log(f"{db}: {t.name} {rows} rows in {time.time() - start:.1f}s")
            c.commit()
        loaded[side] = counts
        with connect(db) as c:
            ids = c.execute("SELECT table_name, column_name FROM information_schema.columns WHERE table_schema = 'test_chat_schema' AND is_identity = 'YES'").fetchall()
            for table, column in ids:
                if counts.get(table):
                    c.execute(f"SELECT setval(pg_get_serial_sequence('test_chat_schema.{table}', '{column}'), (SELECT max({column}) FROM {table}))")
            start = time.time()
            c.execute("VACUUM (ANALYZE)")
            log(f"{db}: VACUUM (ANALYZE) in {time.time() - start:.1f}s")
    return loaded


def digest(c, table, cols):
    count, d = c.execute(f"SELECT count(*), sum(('x' || substr(md5(ROW({', '.join(cols)})::text), 1, 15))::bit(60)::bigint) FROM {table}").fetchone()
    return [count, str(d)]


def data_checks(world):
    checks = {"digests": {}}
    for side, db in DBS.items():
        with connect(db) as c:
            checks["digests"][side] = {t.name: digest(c, t.name, t.columns + t.head_columns) for t in world.tables()}
            rels = c.execute(
                "SELECT c.relname, c.relkind, pg_relation_size(c.oid), c.reltuples::bigint FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
                "WHERE n.nspname = 'test_chat_schema' AND (c.relname = 'chat_items' OR c.relname LIKE 'idx_chat_items%' OR c.relname = 'chat_items_pkey') ORDER BY c.relname"
            ).fetchall()
            checks[side + "_relations"] = {r[0]: {"kind": r[1], "bytes": r[2], "tuples": r[3]} for r in rels}
            checks[side + "_chat_items_indexes"] = dict(c.execute("SELECT indexname, indexdef FROM pg_indexes WHERE schemaname = 'test_chat_schema' AND tablename = 'chat_items' ORDER BY indexname").fetchall())
    checks["data_identical"] = checks["digests"]["before"] == checks["digests"]["after"]
    with connect(DBS["before"]) as c:
        q = lambda sql: c.execute(sql).fetchone()[0]
        checks["stats"] = {
            "chat_items": q("SELECT count(*) FROM chat_items"),
            "unread": q("SELECT count(*) FROM chat_items WHERE item_status = 'rcv_new'"),
            "group17_items": q("SELECT count(*) FROM chat_items WHERE group_id = 17"),
            "contact42_items": q("SELECT count(*) FROM chat_items WHERE contact_id = 42"),
            "notes_items": q("SELECT count(*) FROM chat_items WHERE note_folder_id = 1"),
            "group_member_id_null": q("SELECT count(*) FROM chat_items WHERE group_member_id IS NULL"),
            "inactive_members": q("SELECT count(*) FROM group_members WHERE member_status IN ('removed', 'left', 'deleted', 'unknown')"),
        }
    return checks


def explain(c, sql):
    return c.execute("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) " + sql).fetchone()[0][0]


def plan_timing(plan):
    top = plan["Plan"]
    return {
        "planning_ms": plan.get("Planning Time", 0.0),
        "execution_ms": plan.get("Execution Time", 0.0),
        "total_ms": plan.get("Planning Time", 0.0) + plan.get("Execution Time", 0.0),
        "shared_hit": top.get("Shared Hit Blocks"),
        "shared_read": top.get("Shared Read Blocks"),
    }


def plan_text(c, sql):
    return "\n".join(r[0] for r in c.execute("EXPLAIN (ANALYZE, BUFFERS) " + sql).fetchall())


def measure_read(conns, texts, runs):
    result = {}
    for side in SIDES:
        for _ in range(2):
            for sql in texts[side]:
                explain(conns[side], sql)
    runs_by_side = {s: [] for s in SIDES}
    plans_by_side = {s: [] for s in SIDES}
    for k in range(runs):
        for side in rotate(SIDES, k):
            plans = [explain(conns[side], sql) for sql in texts[side]]
            parts = [plan_timing(p) for p in plans]
            runs_by_side[side].append({"total_ms": sum(p["total_ms"] for p in parts), "planning_ms": sum(p["planning_ms"] for p in parts),
                                       "execution_ms": sum(p["execution_ms"] for p in parts), "shared_hit": sum(p["shared_hit"] or 0 for p in parts),
                                       "shared_read": sum(p["shared_read"] or 0 for p in parts)})
            plans_by_side[side].append(plans)
    walls = {s: [] for s in SIDES}
    rows = {s: None for s in SIDES}
    for k in range(runs):
        for side in rotate(SIDES, k):
            start = time.perf_counter()
            got = [conns[side].execute(sql).fetchall() for sql in texts[side]]
            walls[side].append((time.perf_counter() - start) * 1000)
            rows[side] = got
    for side in SIDES:
        totals = [r["total_ms"] for r in runs_by_side[side]]
        mi = sorted(range(len(totals)), key=totals.__getitem__)[len(totals) // 2]
        result[side] = {
            "sql": texts[side],
            "runs": runs_by_side[side],
            "median_total_ms": statistics.median(totals),
            "median_planning_ms": statistics.median(r["planning_ms"] for r in runs_by_side[side]),
            "median_execution_ms": statistics.median(r["execution_ms"] for r in runs_by_side[side]),
            "median_shared_hit": statistics.median(r["shared_hit"] for r in runs_by_side[side]),
            "wall_ms": walls[side],
            "median_wall_ms": statistics.median(walls[side]),
            "plans": plans_by_side[side][mi],
            "plan_text": [plan_text(conns[side], sql) for sql in texts[side]],
            "rows": [len(r) for r in rows[side]],
            "rows_sha256": [rows_digest(r) for r in rows[side]],
        }
    result["rows_equal"] = result["before"]["rows_sha256"] == result["after"]["rows_sha256"]
    return result


def wal_lsn(c):
    return c.execute("SELECT pg_current_wal_insert_lsn()::text").fetchone()[0]


def measure_write(conns, wconns, texts, runs):
    facts = {s: [] for s in SIDES}
    plans = {s: None for s in SIDES}
    for k in range(runs + 1):
        for side in rotate(SIDES, k):
            c = wconns[side]
            try:
                lsn0 = wal_lsn(c)
                if len(texts[side]) == 1:
                    plan = c.execute("EXPLAIN (ANALYZE, BUFFERS, WAL, FORMAT JSON) " + texts[side][0]).fetchone()[0][0]
                    top = plan["Plan"]
                    child = (top.get("Plans") or [{}])[0]
                    f = {"execution_ms": plan.get("Execution Time", 0.0), "planning_ms": plan.get("Planning Time", 0.0),
                         "rows": child.get("Actual Rows", top.get("Actual Rows", 0)) * child.get("Actual Loops", 1),
                         "wal_bytes": top.get("WAL Bytes"), "wal_records": top.get("WAL Records"), "wal_fpi": top.get("WAL FPI"),
                         "shared_dirtied": top.get("Shared Dirtied Blocks"), "trigger_ms": sum(t.get("Time", 0.0) for t in plan.get("Triggers", []))}
                    if plans[side] is None:
                        plans[side] = plan
                else:
                    ms = c.execute("SELECT probe.run_batch(%s)", (texts[side],)).fetchone()[0]
                    f = {"execution_ms": ms, "rows": len(texts[side])}
                f["wal_lsn_bytes"] = float(c.execute("SELECT pg_wal_lsn_diff(pg_current_wal_insert_lsn(), %s::pg_lsn)", (lsn0,)).fetchone()[0])
            finally:
                c.rollback()
            conns[side].execute("VACUUM chat_items")
            if k > 0:
                facts[side].append(f)
    result = {}
    for side in SIDES:
        ex = [f["execution_ms"] for f in facts[side]]
        result[side] = {
            "sql_first": texts[side][0],
            "statements": len(texts[side]),
            "runs": facts[side],
            "median_execution_ms": statistics.median(ex),
            "median_wal_lsn_bytes": statistics.median(f["wal_lsn_bytes"] for f in facts[side]),
            "rows": facts[side][0]["rows"],
            "plan": plans[side],
        }
    return result


def migration_statements(path):
    text = Path(path).read_text()
    blocks = text.split("[r|\n")[1:]
    up = blocks[0].split("|]")[0]
    down = blocks[1].split("|]")[0]
    split = lambda s: [x.strip() + ";" for x in s.split(";") if x.strip()]
    return split(up), split(down)


def measure_migration(conns, wconns, module, runs):
    up, down = migration_statements(module)
    out = {}
    for name, side, stmts in (("up_on_before", "before", up), ("down_on_after", "after", down)):
        c = wconns[side]
        res = []
        for _ in range(runs):
            steps = []
            try:
                for s in stmts:
                    t0 = time.perf_counter()
                    c.execute(s)
                    steps.append((time.perf_counter() - t0) * 1000)
            finally:
                c.rollback()
            res.append({"steps_ms": steps, "total_ms": sum(steps)})
        out[name] = {"statements": stmts, "runs": res, "median_total_ms": statistics.median(r["total_ms"] for r in res)}
        log(f"migration {name}: {out[name]['median_total_ms']:.0f} ms")
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--before-schema", required=True)
    ap.add_argument("--after-schema", required=True)
    ap.add_argument("--migration", required=True)
    ap.add_argument("--catalog", required=True)
    ap.add_argument("--setup-sql", required=True)
    ap.add_argument("--scale", type=float, default=1.0)
    ap.add_argument("--runs", type=int, default=10)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    cat = json.loads(Path(args.catalog).read_text())
    report = {"revs": cat["revs"], "scale": args.scale, "runs": args.runs}
    create_databases({"before": args.before_schema, "after": args.after_schema}, args.setup_sql)
    start = time.time()
    world = gen_data.World(args.scale)
    log(f"world planned in {time.time() - start:.1f}s: {world.n} items")
    report["loaded"] = load_data(world)
    report["checks"] = data_checks(world)
    log(f"data identical {report['checks']['data_identical']}")
    with connect("postgres") as admin:
        admin.execute("ALTER SYSTEM SET autovacuum = off")
        admin.execute("SELECT pg_reload_conf()")
        time.sleep(1)
        report["settings"] = {s: admin.execute(f"SHOW {s}").fetchone()[0] for s in SETTINGS}
        report["version"] = admin.execute("SELECT version()").fetchone()[0]
    conns = {s: connect(db) for s, db in DBS.items()}
    wconns = {s: connect(db, autocommit=False) for s, db in DBS.items()}
    refs, counts = resolve_refs(lambda q: conns["before"].execute(q).fetchall())
    refs_after, _ = resolve_refs(lambda q: conns["after"].execute(q).fetchall())
    report["refs_equal"] = refs == refs_after
    report["refs"] = refs_json(refs)
    report["pivot_set_counts"] = counts
    raw = out / "raw-results-chatlist.json"
    raw.write_text(json.dumps(report, indent=1, default=str))
    results = {}
    for st in cat["statements"]:
        try:
            texts = {side: [sql for p in st[side] for sql in executable(p, refs, "pg")["sql"]] for side in SIDES}
            if st["kind"] == "read":
                r = measure_read(conns, texts, args.runs)
                log(f"read {st['id']}: {r['before']['median_total_ms']:.2f} -> {r['after']['median_total_ms']:.2f} ms rows {r['before']['rows']}/{r['after']['rows']} equal {r['rows_equal']}")
            else:
                r = measure_write(conns, wconns, texts, max(3, args.runs // 2))
                log(f"write {st['id']}: {r['before']['median_execution_ms']:.1f} -> {r['after']['median_execution_ms']:.1f} ms rows {r['before']['rows']}/{r['after']['rows']} WAL {r['before']['median_wal_lsn_bytes']:.0f}/{r['after']['median_wal_lsn_bytes']:.0f}")
            r.update({"group": st["group"], "kind": st["kind"], "site": st["site"], "note": st["note"], "text_changed": st["before"] != st["after"]})
            results[st["id"]] = r
        except Exception as e:
            for c in wconns.values():
                c.rollback()
            results[st["id"]] = {"error": repr(e), "trace": traceback.format_exc()}
            log(f"{st['id']}: ERROR {e!r}")
        raw.write_text(json.dumps({**report, "results": results}, indent=1, default=str))
    try:
        report["migration"] = measure_migration(conns, wconns, args.migration, 3)
    except Exception as e:
        for c in wconns.values():
            c.rollback()
        report["migration"] = {"error": repr(e), "trace": traceback.format_exc()}
        log(f"migration: ERROR {e!r}")
    report["results"] = results
    raw.write_text(json.dumps(report, indent=1, default=str))
    log(f"wrote {raw}")


if __name__ == "__main__":
    main()
