import bisect
import collections
import glob
import os
import re
import sys

# Analyses the database trace of the measurement simplexmq (SIMPLEX_DB_TRACE): E1, the wait for the connection and its
# hold by caller; E2, reads of the same statement with the same parameters again.
# Records, tab-separated:
#   Q <query hash> <SQL text>
#   T <transaction> <store> <priority 1|0> <thread> <requested ns> <acquired ns> <released ns> <ok|err> [<trace ns>]
#   A <transaction> <action start ns> <action end ns>            (inside BEGIN IMMEDIATE ... COMMIT)
#   S <transaction> <start ns> <duration ns> <verb> <query hash> <parameters hash> <ok|err> [<read's parameter values>]
# Times are CLOCK_MONOTONIC (GHC.Clock); <trace ns> is the trace's own time inside the transaction. A transaction is
# named by the Haskell definition whose SQL text matches its first statement. E2 counts reads of tables only, so
# SELECT last_insert_rowid() and other statements without a table are left out.
# With --log <session.log>, the database time of each chat opened and each console command of the session.
# With --schema <schema .sql>..., reads by a table's primary key are keyed by (table, row).
# Usage: python3 db-trace.py <db-trace dir> [--log <session.log>] [--schema <schema .sql>...] <Haskell source dir>...

MS = 1e6
WRITE_VERBS = {"INSERT", "UPDATE", "DELETE", "REPLACE"}
READ_VERBS = {"SELECT", "WITH"}


def norm(s):
    return re.sub(r"\s+", " ", s).strip()


def read_trace(d):
    queries, txns, actions, stmts = {}, {}, collections.defaultdict(list), []
    for f in sorted(glob.glob(os.path.join(d, "db-trace-*.tsv"))):
        with open(f, errors="replace") as h:
            for line in h:
                p = line.rstrip("\n").split("\t")
                if p[0] == "Q" and len(p) >= 3:
                    queries[p[1]] = p[2]
                elif p[0] == "T" and len(p) >= 9:
                    txns[int(p[1])] = {"n": int(p[1]), "store": p[2], "priority": p[3] == "1", "thread": p[4],
                                       "req": int(p[5]), "acq": int(p[6]), "rel": int(p[7]), "res": p[8],
                                       "self": int(p[9]) if len(p) > 9 and p[9].isdigit() else 0}
                elif p[0] == "A" and len(p) >= 4:
                    actions[int(p[1])].append((int(p[2]), int(p[3])))
                elif p[0] == "S" and len(p) >= 8:
                    stmts.append({"txn": int(p[1]), "t": int(p[2]), "dur": int(p[3]), "verb": p[4], "q": p[5], "p": p[6], "res": p[7],
                                  "values": p[8].split("\x1f") if len(p) > 8 and p[8] else []})
    stmts.sort(key=lambda s: s["t"])
    return queries, txns, actions, stmts


class Sources:
    """Finds the top-level Haskell definition that contains an SQL text, with whitespace collapsed on both sides."""

    def __init__(self, roots):
        self.files = []
        for root in roots:
            for f in glob.glob(os.path.join(root, "**", "*.hs"), recursive=True):
                if "/Migrations/" in f:
                    continue
                text = open(f, errors="replace").read()
                normed, offsets = [], []
                prev_space = False
                for i, c in enumerate(text):
                    if c.isspace():
                        if not prev_space:
                            normed.append(" ")
                            offsets.append(i)
                        prev_space = True
                    else:
                        normed.append(c)
                        offsets.append(i)
                        prev_space = False
                defs = [(m.start(), m.group(1)) for m in re.finditer(r"^([a-z_][A-Za-z0-9_']*) ::", text, re.M)]
                self.files.append((f, text, "".join(normed), offsets, defs))
        self.cache = {}

    def matches(self, key):
        out = []
        for f, text, normed, offsets, defs in self.files:
            i = normed.find(key)
            while i >= 0:
                pos = offsets[i]
                k = bisect.bisect_right([d[0] for d in defs], pos) - 1
                name = defs[k][1] if k >= 0 else "?"
                out.append("%s (%s:%d)" % (name, f.split("/src/", 1)[-1], text.count("\n", 0, pos) + 1))
                i = normed.find(key, i + 1)
        return out

    def find(self, sql):
        """The definition holding the SQL text; a longer prefix of the text where a shorter one is in several. SQL
        composed of several Haskell strings is found by the longest prefix of at least 30 characters in one string."""
        full = norm(sql)
        if full in self.cache:
            return self.cache[full]
        found, n = [], 120
        while True:
            ms = sorted(set(self.matches(full[:n])))
            if ms:
                found = ms
            if len(ms) <= 1 or n >= len(full):
                break
            n *= 2
        if not found:
            lo, hi = 30, min(120, len(full))
            while lo <= hi:
                mid = (lo + hi) // 2
                ms = sorted(set(self.matches(full[:mid])))
                if ms:
                    found, lo = ms, mid + 1
                else:
                    hi = mid - 1
            if len(found) > 1:
                found = ["? `%s`" % full[:150].replace("`", "'")]
        result = " / ".join(found) if found else "?"
        self.cache[full] = result
        return result


def pct(xs, p):
    if not xs:
        return 0
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(p * len(xs)))]


def console_times(log_path):
    """The time since boot of each console command of session.log, in ns."""
    return [float(m.group(1)) * 1e9 for m in re.finditer(r"console at uptime ([0-9.]+): ", open(log_path, errors="replace").read())]


def console_bursts(log_path, txns, by_txn, queries, src):
    """Each console command's send time against the burst it was aimed at: its first received message
    (createNewRcvMessage), the first from 1 s before the command; its last, the end of the run from there of messages
    less than 1 s apart, where a longer gap counts as part of the run when it ends within 1 s after the command's last
    transaction (the command's thread: the one that starts from 0.5 s before it, as the uptime is read after the key
    press, to 3 s after it, with the most database time), as received messages wait behind the command."""
    received = sorted(t["req"] for t in txns.values() if by_txn.get(t["n"]) and "createNewRcvMessage" in src.find(queries.get(by_txn[t["n"]][0]["q"], "")))
    consoles = [(float(m.group(1)) * 1e9, m.group(2)) for m in re.finditer(r"console at uptime ([0-9.]+): (.*)", open(log_path, errors="replace").read())]
    if not consoles or not received:
        return
    threads = collections.defaultdict(list)
    for t in txns.values():
        if t["store"].endswith("chat.db"):
            threads[t["thread"]].append(t)
    print("## Console commands against the bursts\n")
    print("| console command | sent after the burst's first received message, s | before its last, s | during the burst | received messages in the burst | the command's transactions, s from its sending |")
    print("|---|---|---|---|---|---|")
    for u, cmd in consoles:
        rest = [r for r in received if r >= u - 1e9]
        if not rest:
            print("| `%s` | no burst | | | | |" % cmd)
            continue
        near = [g for g in threads.values() if -0.5e9 <= min(t["req"] for t in g) - u <= 3e9]
        g = max(near, key=lambda g: sum(t["rel"] - t["req"] for t in g)) if near else []
        cs = min((t["req"] for t in g), default=u)
        ce = max((t["rel"] for t in g), default=u)
        first = last = rest[0]
        n = 1
        for r in rest[1:]:
            if r - last < 1e9 or (last <= ce and r <= ce + 1e9):
                last = r
                n += 1
            else:
                break
        print("| `%s` | %.2f | %.2f | %s | %d | %.2f to %.2f |" % (
            cmd, (u - first) / 1e9, (last - u) / 1e9, "yes" if first <= u <= last else "no", n, (cs - u) / 1e9, (ce - u) / 1e9))
    print()


def user_actions(log_path, calls, caller):
    """Database time of the command calls of each chat opened and each console command of session.log, whose lines
    give the time since boot, the clock of the trace."""
    spans = [(min(t["req"] for t in g), max(t["rel"] for t in g), g) for g in calls]
    chats, consoles = [], []
    for line in open(log_path, errors="replace"):
        m = re.search(r"chat (\S+): \"(.*)\" at \S+, uptime ([0-9.]+) to ([0-9.]+)", line)
        if m:
            chats.append((m.group(1), m.group(2), float(m.group(3)) * 1e9, float(m.group(4)) * 1e9))
        m = re.search(r"console at uptime ([0-9.]+): (.*)$", line)
        if m:
            consoles.append((float(m.group(1)) * 1e9, m.group(2)))
    if chats:
        rows = []
        for n, name, a, b in chats:
            gs = [g for s, e, g in spans if a <= s <= b + 1e9]
            db = sum(t["rel"] - t["req"] for g in gs for t in g)
            wait = sum(t["acq"] - t["req"] for g in gs for t in g)
            rows.append((db, wait, len(gs)))
        dbs = [r[0] / MS for r in rows]
        print("Database time per chat opened (click, then three scrolls of the messages, 9 s; all transactions of the command calls started in it), %d chats: p50 %.0f, p90 %.0f, max %.0f ms; waits in it max %.0f ms; command calls per chat %.1f.\n" % (
            len(rows), pct(dbs, .5), pct(dbs, .9), max(dbs), max(r[1] for r in rows) / MS, sum(r[2] for r in rows) / len(rows)))
    if consoles:
        print("| console command | database time, ms | of it waiting, ms | from start to end of its transactions, ms | transactions | longest transaction, ms | its first statement in |")
        print("|---|---|---|---|---|---|---|")
        for u, cmd in consoles:
            cands = [(s, e, g) for s, e, g in spans if u - 3e9 <= s <= u + 3e9]
            if not cands:
                print("| `%s` | not found | | | | | |" % cmd)
                continue
            s, e, g = max(cands, key=lambda c: sum(t["rel"] - t["req"] for t in c[2]))
            longest = max(g, key=lambda t: t["rel"] - t["acq"])
            print("| `%s` | %.0f | %.0f | %.0f | %d | %.0f | %s |" % (
                cmd, sum(t["rel"] - t["req"] for t in g) / MS, sum(t["acq"] - t["req"] for t in g) / MS, (e - s) / MS, len(g),
                (longest["rel"] - longest["acq"]) / MS, caller(longest).replace("|", "\\|")))
        print()


def primary_keys(paths):
    """Table -> its single-column primary key, from the schema dumps."""
    pks = {}
    for path in paths:
        text = open(path).read()
        for m in re.finditer(r"CREATE TABLE (?:IF NOT EXISTS )?\"?([a-z_][a-z0-9_]*)\"?\s*\((.*?)\n\)", text, re.S | re.I):
            table, body = m.group(1).lower(), m.group(2)
            col = re.search(r"^\s*([a-z_][a-z0-9_]*) [^,\n]*PRIMARY KEY", body, re.M | re.I)
            if not col:
                col = re.search(r"PRIMARY KEY\s*\(\s*([a-z_][a-z0-9_]*)\s*\)", body, re.I)
            if col:
                pks[table] = col.group(1).lower()
    return pks


KEYWORDS = {"where", "join", "left", "inner", "cross", "order", "group", "limit", "on", "using", "natural", "outer"}


def row_key_position(sql, pks):
    """(table, index of the parameter) of a read by the primary key of its first table, else None."""
    q = norm(sql).lower()
    m = re.search(r"\bfrom\s+([a-z_][a-z0-9_]*)(?:\s+(?:as\s+)?([a-z_][a-z0-9_]*))?", q)
    if not m or m.group(1) not in pks:
        return None
    table, alias = m.group(1), m.group(2)
    names = [table] + ([alias] if alias and alias not in KEYWORDS else [])
    pk = pks[table]
    w = q.find(" where ", m.end())
    if w < 0:
        return None
    for name in names + [None]:
        col = re.escape(pk) if name is None else re.escape(name) + r"\." + re.escape(pk)
        k = re.search(r"(?<![a-z0-9_.])" + col + r"\s*=\s*\?", q[w:])
        if k:
            return table, q[: w + k.end()].count("?") - 1
    return None


def main():
    args = sys.argv[1:]
    d = args.pop(0)
    log_path, schemas, roots = None, [], []
    while args:
        a = args.pop(0)
        if a == "--log":
            log_path = args.pop(0)
        elif a == "--schema":
            while args and args[0].endswith(".sql"):
                schemas.append(args.pop(0))
        else:
            roots.append(a)
    queries, txns, actions, stmts = read_trace(d)
    src = Sources(roots)
    by_txn = collections.defaultdict(list)
    for s in stmts:
        by_txn[s["txn"]].append(s)

    def caller(t):
        ss = by_txn.get(t["n"])
        if not ss:
            return "(no statements)"
        return src.find(queries.get(ss[0]["q"], ""))

    print("# Database trace\n")
    print("Transactions %d, statements %d, queries %d.\n" % (len(txns), len(stmts), len(queries)))
    selfs = [t["self"] for t in txns.values()]
    if any(selfs):
        holds = sum(t["rel"] - t["acq"] for t in txns.values())
        print("The trace's own time inside transactions: %.2f s of %.2f s of holds (%.1f%%); max per transaction %.1f ms.\n" % (
            sum(selfs) / 1e9, holds / 1e9, 100 * sum(selfs) / holds if holds else 0, max(selfs) / MS))
    for store in sorted({t["store"] for t in txns.values()}):
        ts = [t for t in txns.values() if t["store"] == store]
        print("## E1: %s\n" % store)
        print("| priority | transactions | wait p50 / p90 / p99 / max, ms | hold p50 / p90 / p99 / max, ms | hold total, s |")
        print("|---|---|---|---|---|")
        for prio in (True, False):
            g = [t for t in ts if t["priority"] == prio]
            w = [(t["acq"] - t["req"]) / MS for t in g]
            h = [(t["rel"] - t["acq"]) / MS for t in g]
            print("| %s | %d | %.1f / %.1f / %.1f / %.1f | %.1f / %.1f / %.1f / %.1f | %.1f |" % (
                "commands (fast)" if prio else "other", len(g), pct(w, .5), pct(w, .9), pct(w, .99), max(w, default=0),
                pct(h, .5), pct(h, .9), pct(h, .99), max(h, default=0), sum(h) / 1000))
        print()
        callers = collections.defaultdict(list)
        for t in ts:
            callers[(caller(t), t["priority"])].append(t)
        print("Transactions by the definition of their first statement, by total hold, top 25:\n")
        print("| first statement in | priority | count | hold total, s | hold max, ms | wait max, ms | statements per transaction |")
        print("|---|---|---|---|---|---|---|")
        rows = sorted(callers.items(), key=lambda kv: -sum(t["rel"] - t["acq"] for t in kv[1]))[:25]
        for (c, prio), g in rows:
            print("| %s | %s | %d | %.2f | %.1f | %.1f | %.1f |" % (
                c.replace("|", "\\|"), "fast" if prio else "", len(g), sum(t["rel"] - t["acq"] for t in g) / 1e9,
                max(t["rel"] - t["acq"] for t in g) / MS, max(t["acq"] - t["req"] for t in g) / MS,
                sum(len(by_txn.get(t["n"], [])) for t in g) / len(g)))
        print()
        # who held the connection while a transaction waited more than 50 ms
        holds = sorted(ts, key=lambda t: t["acq"])
        acqs = [t["acq"] for t in holds]
        blockers = collections.defaultdict(lambda: [0, 0])
        waited = collections.defaultdict(lambda: [0, 0])
        for t in ts:
            if t["acq"] - t["req"] <= 50 * MS:
                continue
            waited[(caller(t), t["priority"])][0] += 1
            waited[(caller(t), t["priority"])][1] += t["acq"] - t["req"]
            i = bisect.bisect_left(acqs, t["req"]) - 1
            j = max(0, i)
            while j < len(holds) and holds[j]["acq"] < t["acq"]:
                o = holds[j]
                overlap = min(o["rel"], t["acq"]) - max(o["acq"], t["req"])
                if o is not t and overlap > 0:
                    blockers[caller(o)][0] += 1
                    blockers[caller(o)][1] += overlap
                j += 1
        if waited:
            print("Waits over 50 ms, by waiting caller:\n")
            print("| caller | priority | waits | waited total, s |")
            print("|---|---|---|---|")
            for (c, prio), (n, w) in sorted(waited.items(), key=lambda kv: -kv[1][1])[:15]:
                print("| %s | %s | %d | %.2f |" % (c.replace("|", "\\|"), "fast" if prio else "", n, w / 1e9))
            print("\nHolders of the connection during those waits:\n")
            print("| holder | overlapping holds | time held during waits, s |")
            print("|---|---|---|")
            for c, (n, w) in sorted(blockers.items(), key=lambda kv: -kv[1][1])[:15]:
                print("| %s | %d | %.2f |" % (c.replace("|", "\\|"), n, w / 1e9))
            print()
        # a command call of the app runs in its own Haskell thread (each call through the FFI starts one), so the
        # transactions of a thread with a fast (command) transaction, within 60 s, are that call's; so are those of a
        # thread that starts within 3 s of a console command, however long, as some commands, such as /_ttl, use only
        # the other queue; a store without fast transactions (the agent's) has no command calls
        threads = collections.defaultdict(list)
        for t in ts:
            threads[t["thread"]].append(t)
        consoles = console_times(log_path) if log_path else []
        calls = [g for g in threads.values()
                 if any(t["priority"] for t in ts)
                 and (any(abs(min(t["req"] for t in g) - u) <= 3e9 for u in consoles)
                      or (max(t["rel"] for t in g) - min(t["req"] for t in g) < 60e9 and any(t["priority"] for t in g)))]
        if calls:
            db = [sum(t["rel"] - t["req"] for t in g) / MS for g in calls]
            print("Database time per command call (all its transactions: waits and holds), %d calls: p50 %.1f, p90 %.1f, p99 %.1f, max %.1f ms; total %.1f s.\n" % (
                len(calls), pct(db, .5), pct(db, .9), pct(db, .99), max(db), sum(db) / 1000))
            named = collections.defaultdict(list)
            for g in calls:
                longest = max(g, key=lambda t: t["rel"] - t["acq"])
                named[caller(longest)].append(g)
            print("| longest transaction's first statement in | calls | database time per call p50 / max, ms | waits per call max, ms | transactions per call |")
            print("|---|---|---|---|---|")
            for c, gs in sorted(named.items(), key=lambda kv: -max(sum(t["rel"] - t["req"] for t in g) for g in kv[1]))[:15]:
                per = [sum(t["rel"] - t["req"] for t in g) / MS for g in gs]
                waits = [sum(t["acq"] - t["req"] for t in g) / MS for g in gs]
                print("| %s | %d | %.1f / %.1f | %.1f | %.1f |" % (c.replace("|", "\\|"), len(gs), pct(per, .5), max(per), max(waits), sum(len(g) for g in gs) / len(gs)))
            print()
            if log_path:
                user_actions(log_path, calls, caller)

    if log_path:
        console_bursts(log_path, txns, by_txn, queries, src)

    # time inside a transaction's action (between BEGIN and COMMIT) outside its statements and outside the trace's own
    # work (hashing and queueing its records): decoding of the rows read beyond the statement's own conversion, and the
    # store function's other work; shared out per statement
    processing = {}
    for n, spans in actions.items():
        a0, a1 = spans[-1]
        ss = by_txn.get(n, [])
        if ss:
            processing[n] = max(0, (a1 - a0) - sum(s["dur"] for s in ss if a0 <= s["t"] <= a1) - txns.get(n, {}).get("self", 0)) / len(ss)

    print("## E2: reads of the same statement and parameters again\n")
    print("Reads of the same statement and parameters as an earlier read of the session, writes ignored; each read with its share of the transaction's time outside statements:\n")
    print("| store | reads | read time with shares, s | again | their time with shares, s | of it, statements, s |")
    print("|---|---|---|---|---|---|")
    for store in sorted({t["store"] for t in txns.values()}):
        seen = set()
        reads = again = 0
        t_all = t_again = t_again_stmt = 0
        for s in stmts:
            if txns.get(s["txn"], {}).get("store") != store or s["res"] != "ok" or s["verb"] not in READ_VERBS:
                continue
            q = norm(queries.get(s["q"], "")).lower()
            if not re.search(r"\bfrom\s+[a-z_]", q):
                continue
            share = s["dur"] + processing.get(s["txn"], 0)
            reads += 1
            t_all += share
            key = (s["q"], s["p"])
            if key in seen:
                again += 1
                t_again += share
                t_again_stmt += s["dur"]
            seen.add(key)
        print("| %s | %d | %.2f | %d | %.2f | %.2f |" % (store, reads, t_all / 1e9, again, t_again / 1e9, t_again_stmt / 1e9))
    print()
    if schemas:
        # the chat's and the agent's schemas both have a table "connections"
        kinds = ("agent", "chat")
        pks = {k: primary_keys([p for p in schemas if os.path.basename(p).startswith(k)]) for k in kinds}
        positions = {k: {qh: row_key_position(text, pks[k]) for qh, text in queries.items()} for k in kinds}
        print("Reads by a table's primary key, keyed by (table, row): a row read again by any statement, writes ignored; each read with its share of the transaction's time outside statements:\n")
        print("| store | reads by primary key | their time, s | row read before | its time, s | reads not by primary key | their time, s |")
        print("|---|---|---|---|---|---|---|")
        per_table = collections.defaultdict(lambda: [0, 0, 0])
        for store in sorted({t["store"] for t in txns.values()}):
            seen = set()
            by_pk = again = other = 0
            t_pk = t_again = t_other = 0
            for s in stmts:
                if txns.get(s["txn"], {}).get("store") != store or s["res"] != "ok" or s["verb"] not in READ_VERBS:
                    continue
                if not re.search(r"\bfrom\s+[a-z_]", norm(queries.get(s["q"], "")).lower()):
                    continue
                share = s["dur"] + processing.get(s["txn"], 0)
                pos = positions["agent" if "agent" in store else "chat"].get(s["q"])
                if pos and pos[1] < len(s["values"]):
                    key = (pos[0], s["values"][pos[1]])
                    by_pk += 1
                    t_pk += share
                    pt = per_table[(store, pos[0])]
                    pt[0] += 1
                    if key in seen:
                        again += 1
                        t_again += share
                        pt[1] += 1
                        pt[2] += share
                    seen.add(key)
                else:
                    other += 1
                    t_other += share
            print("| %s | %d | %.2f | %d | %.2f | %d | %.2f |" % (store, by_pk, t_pk / 1e9, again, t_again / 1e9, other, t_other / 1e9))
        print("\n| store | table | reads by primary key | row read before | its time, s |")
        print("|---|---|---|---|---|")
        for (store, table), (n, rep, rt) in sorted(per_table.items(), key=lambda kv: -kv[1][2])[:15]:
            print("| %s | %s | %d | %d | %.2f |" % (store, table, n, rep, rt / 1e9))
        print()
    print("Reads again with no write between, as before:\n")
    tables = {}
    for qh, text in queries.items():
        t = norm(text).lower()
        tables[qh] = set(re.findall(r"\b(?:from|join|into|update)\s+([a-z_][a-z0-9_]*)", t))
    store_of = {n: t["store"] for n, t in txns.items()}
    print("| store | reads | read time, s | again, no write between | its time, s | again, no write to its tables between | its time, s |")
    print("|---|---|---|---|---|---|---|")
    per_query = collections.defaultdict(lambda: [0, 0, 0, 0])
    for store in sorted(set(store_of.values())):
        last_read = {}
        write_seq, table_write = 0, collections.defaultdict(int)
        reads = time_reads = lower = time_lower = upper = time_upper = 0
        for s in stmts:
            if store_of.get(s["txn"]) != store or s["res"] != "ok":
                continue
            if s["verb"] in WRITE_VERBS:
                write_seq += 1
                for tb in tables.get(s["q"], ()):
                    table_write[tb] = write_seq
                continue
            if s["verb"] not in READ_VERBS or not tables.get(s["q"]):
                continue
            reads += 1
            time_reads += s["dur"]
            key = (s["q"], s["p"])
            pq = per_query[(store, s["q"])]
            pq[0] += 1
            if key in last_read:
                seq_at = last_read[key]
                if write_seq == seq_at:
                    lower += 1
                    time_lower += s["dur"]
                if all(table_write[tb] <= seq_at for tb in tables.get(s["q"], ())):
                    upper += 1
                    time_upper += s["dur"]
                    pq[1] += 1
                    pq[2] += s["dur"]
            pq[3] += s["dur"]
            last_read[key] = write_seq
        print("| %s | %d | %.2f | %d | %.2f | %d | %.2f |" % (store, reads, time_reads / 1e9, lower, time_lower / 1e9, upper, time_upper / 1e9))
    print("\nQueries with the most repeated reads (no write to their tables between), top 20:\n")
    print("| store | definition | reads | repeated | repeated time, s | all time, s |")
    print("|---|---|---|---|---|---|")
    for (store, qh), (n, rep, rept, allt) in sorted(per_query.items(), key=lambda kv: -kv[1][2])[:20]:
        print("| %s | %s | %d | %d | %.2f | %.2f |" % (store, src.find(queries.get(qh, "")).replace("|", "\\|"), n, rep, rept / 1e9, allt / 1e9))
    print()
    if log_path:
        reads_by_action(log_path, queries, txns, stmts, by_txn, tables, processing, src)


KINDS = ("start", "chat opened", "console command", "subscriptions poll", "message received", "other command", "background")


def reads_by_action(log_path, queries, txns, stmts, by_txn, tables, processing, src):
    """Reads by the definition of their statement, per user action. A command call of the app runs in its own Haskell
    thread (each call through the FFI starts one), which ends within seconds; the core's event processing and the
    agent's workers run in threads that live through the session. A short thread belongs to the start before the first
    chat opened, to the chat opened or the console command whose time it starts in, or, when its only read is of all
    users (getUsers), to the app's poll of the subscriptions total (GetAgentSubsTotal, every second while the chat list
    shows, on desktop always); the transactions of the long threads from the first received message
    (createNewRcvMessage) to 10 s after the last belong to the messages received, the agent's included."""
    chats, consoles = [], []
    for line in open(log_path, errors="replace"):
        m = re.search(r"chat (\S+): \"(.*)\" at \S+, uptime ([0-9.]+) to ([0-9.]+)", line)
        if m:
            chats.append((float(m.group(3)) * 1e9, float(m.group(4)) * 1e9 + 1e9))
        m = re.search(r"console at uptime ([0-9.]+): (.*)$", line)
        if m:
            consoles.append((float(m.group(1)) * 1e9 - 3e9, float(m.group(1)) * 1e9 + 3e9))
    if not chats:
        return
    threads = collections.defaultdict(list)
    for t in txns.values():
        threads[t["thread"]].append(t)
    received = [t for t in txns.values() if by_txn.get(t["n"]) and "createNewRcvMessage" in src.find(queries.get(by_txn[t["n"]][0]["q"], ""))]
    first = min((t["req"] for t in received), default=0)
    last = max((t["rel"] for t in received), default=0) + 10e9

    def all_users(t):
        ss = by_txn.get(t["n"], [])
        return bool(ss) and all(re.search(r"\bfrom users u join contacts uct on uct.contact_id = u.contact_id join contact_profiles ucp on ucp.contact_profile_id = uct.contact_profile_id$", norm(queries.get(s["q"], "")).lower()) for s in ss)

    action, counts = {}, collections.Counter({"start": 1, "chat opened": len(chats), "console command": len(consoles), "message received": len(received)})
    for g in threads.values():
        start = min(t["req"] for t in g)
        if max(t["rel"] for t in g) - start >= 60e9:
            for t in g:
                action[t["n"]] = "message received" if received and first <= t["req"] <= last else "background"
            continue
        if len(g) == 1 and all_users(g[0]):
            kind = "subscriptions poll"
            counts[kind] += 1
        elif start < chats[0][0]:
            kind = "start"
        elif any(a <= start <= b for a, b in chats):
            kind = "chat opened"
        elif any(a <= start <= b for a, b in consoles):
            kind = "console command"
        else:
            kind = "other command"
        for t in g:
            action[t["n"]] = kind
    store_of = {n: t["store"] for n, t in txns.items()}
    rows = collections.defaultdict(lambda: [0, 0, 0, 0, 0])
    totals = collections.defaultdict(lambda: [0, 0])
    last_read, write_seq, table_write = {}, collections.defaultdict(int), collections.defaultdict(lambda: collections.defaultdict(int))
    for s in stmts:
        store = store_of.get(s["txn"])
        if store is None or s["res"] != "ok":
            continue
        if s["verb"] in WRITE_VERBS:
            write_seq[store] += 1
            for tb in tables.get(s["q"], ()):
                table_write[store][tb] = write_seq[store]
            continue
        if s["verb"] not in READ_VERBS or not tables.get(s["q"]):
            continue
        kind = action.get(s["txn"], "background")
        share = s["dur"] + processing.get(s["txn"], 0)
        r = rows[(kind, store, src.find(queries.get(s["q"], "")))]
        r[0] += 1
        r[1] += share
        r[4] += s["dur"]
        key = (store, s["q"], s["p"])
        if key in last_read and all(table_write[store][tb] <= last_read[key] for tb in tables[s["q"]]):
            r[2] += 1
            r[3] += share
        last_read[key] = write_seq[store]
        totals[kind][0] += 1
        totals[kind][1] += share
    print("## Reads per user action\n")
    print("Reads by the definition of their statement, per user action; time with the share of the transaction's time outside statements; repeated: the same statement and parameters as an earlier read of the session, with no write to its tables between.\n")
    print("| user action | actions | reads per action | read time per action, ms | read time, all actions, s |")
    print("|---|---|---|---|---|")
    for kind in KINDS:
        n = counts.get(kind) or 1
        print("| %s | %s | %.1f | %.2f | %.2f |" % (kind, counts.get(kind, "-"), totals[kind][0] / n, totals[kind][1] / n / MS, totals[kind][1] / 1e9))
    print()
    for kind in KINDS:
        n = counts.get(kind) or 1
        if not totals[kind][0]:
            continue
        print("%s (%s), top 15 by read time:\n" % (kind.capitalize(), "%d actions" % counts[kind] if kind in counts else "per session"))
        print("| store | definition | reads per action | time per action, ms | of it, statements, ms | repeated per action | their time per action, ms |")
        print("|---|---|---|---|---|---|---|")
        top = sorted(((k, v) for k, v in rows.items() if k[0] == kind), key=lambda kv: -kv[1][1])[:15]
        for (_, store, d), (c, tm, rep, rept, st) in top:
            print("| %s | %s | %.2f | %.3f | %.3f | %.2f | %.3f |" % (store.replace("simplex_v1_", "").replace(".db", ""), d.replace("|", "\\|"), c / n, tm / n / MS, st / n / MS, rep / n, rept / n / MS))
        print()


if __name__ == "__main__":
    main()
