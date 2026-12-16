#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define SQLITE_OK 0
#define SQLITE_ROW 100
#define SQLITE_DONE 101
#define SQLITE_OPEN_READWRITE 0x2
#define SQLITE_OPEN_CREATE 0x4
#define SQLITE_DBSTATUS_CACHE_MISS 8

typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;
typedef int (*row_cb)(void *, int, char **, char **);

static struct {
  int (*open_v2)(const char *, sqlite3 **, int, const char *);
  int (*close)(sqlite3 *);
  int (*exec)(sqlite3 *, const char *, row_cb, void *, char **);
  int (*prepare_v2)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **);
  int (*step)(sqlite3_stmt *);
  int (*finalize)(sqlite3_stmt *);
  int64_t (*column_int64)(sqlite3_stmt *, int);
  int (*db_status)(sqlite3 *, int, int *, int *, int);
  const char *(*errmsg)(sqlite3 *);
  void (*free)(void *);
} sq;

static const char *label;
static void *lib;

static uint64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000ULL + (uint64_t)t.tv_nsec;
}

static double ms_since(uint64_t t0) { return (now_ns() - t0) / 1e6; }

static void *sym(const char *name) {
  void *p = dlsym(lib, name);
  if (!p) {
    printf("error\t%s\tsymbol\t%s\n", label, name);
    exit(1);
  }
  return p;
}

static void load(const char *dir) {
  char path[512];
  uint64_t t0 = now_ns();
  snprintf(path, sizeof path, "%s/libapp-lib.so", dir);
  lib = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
  if (!lib) {
    printf("error\t%s\tdlopen\t%s\n", label, dlerror());
    exit(1);
  }
  printf("result\t%s\tload\tms=%.1f\n", label, ms_since(t0));
}

static void load_sqlite(void) {
  sq.open_v2 = (__typeof__(sq.open_v2))sym("sqlite3_open_v2");
  sq.close = (__typeof__(sq.close))sym("sqlite3_close");
  sq.exec = (__typeof__(sq.exec))sym("sqlite3_exec");
  sq.prepare_v2 = (__typeof__(sq.prepare_v2))sym("sqlite3_prepare_v2");
  sq.step = (__typeof__(sq.step))sym("sqlite3_step");
  sq.finalize = (__typeof__(sq.finalize))sym("sqlite3_finalize");
  sq.column_int64 = (__typeof__(sq.column_int64))sym("sqlite3_column_int64");
  sq.db_status = (__typeof__(sq.db_status))sym("sqlite3_db_status");
  sq.errmsg = (__typeof__(sq.errmsg))sym("sqlite3_errmsg");
  sq.free = (__typeof__(sq.free))sym("sqlite3_free");
}

static void pin(int cpu) {
  if (cpu < 0) return;
  cpu_set_t set;
  CPU_ZERO(&set);
  CPU_SET(cpu, &set);
  if (sched_setaffinity(0, sizeof set, &set) != 0) printf("error\t%s\taffinity\t%d\t%s\n", label, cpu, strerror(errno));
}

static void exec(sqlite3 *db, const char *sql, row_cb cb, void *arg) {
  char *err = NULL;
  if (sq.exec(db, sql, cb, arg, &err) != SQLITE_OK) {
    printf("error\t%s\texec\t%s\t%s\n", label, sql, err ? err : sq.errmsg(db));
    exit(1);
  }
}

static sqlite3 *open_db(const char *path, const char *key) {
  sqlite3 *db = NULL;
  if (sq.open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL) != SQLITE_OK) {
    printf("error\t%s\topen\t%s\t%s\n", label, path, db ? sq.errmsg(db) : "no handle");
    exit(1);
  }
  if (key && *key) {
    char sql[256];
    snprintf(sql, sizeof sql, "PRAGMA key = '%s';", key);
    exec(db, sql, NULL, NULL);
  }
  return db;
}

static int64_t query_int(sqlite3 *db, const char *sql, int64_t *rows) {
  sqlite3_stmt *st = NULL;
  int64_t v = 0, n = 0;
  if (sq.prepare_v2(db, sql, -1, &st, NULL) != SQLITE_OK) {
    printf("error\t%s\tprepare\t%s\t%s\n", label, sql, sq.errmsg(db));
    exit(1);
  }
  int rc;
  while ((rc = sq.step(st)) == SQLITE_ROW) {
    if (n++ == 0) v = sq.column_int64(st, 0);
  }
  if (rc != SQLITE_DONE) {
    printf("error\t%s\tstep\t%s\t%s\n", label, sql, sq.errmsg(db));
    exit(1);
  }
  sq.finalize(st);
  if (rows) *rows = n;
  return v;
}

static int misses(sqlite3 *db, int reset) {
  int cur = 0, hi = 0;
  sq.db_status(db, SQLITE_DBSTATUS_CACHE_MISS, &cur, &hi, reset);
  return cur;
}

static int print_row(void *arg, int n, char **values, char **names) {
  for (int i = 0; i < n; i++) printf("result\t%s\tinfo\t%s=%s\n", label, names[i], values[i] ? values[i] : "");
  (void)arg;
  return 0;
}

static int count_rows(void *arg, int n, char **values, char **names) {
  int64_t *rows = arg;
  if (*rows < 5 && n > 0) printf("result\t%s\tintegrity\terror=%s\n", label, values[0] ? values[0] : "");
  (*rows)++;
  (void)names;
  return 0;
}

static void info(const char *path, const char *key) {
  unsigned int *armcap = dlsym(lib, "OPENSSL_armcap_P");
  if (armcap) printf("result\t%s\tinfo\tOPENSSL_armcap_P=0x%x\n", label, *armcap);
  else printf("result\t%s\tinfo\tOPENSSL_armcap_P=absent\n", label);
  sqlite3 *db = open_db(path, key);
  exec(db, "PRAGMA cipher_version; PRAGMA cipher_provider; PRAGMA cipher_provider_version; PRAGMA cipher;"
           " PRAGMA kdf_iter; PRAGMA cipher_page_size; PRAGMA cipher_hmac_algorithm; PRAGMA cipher_kdf_algorithm;"
           " PRAGMA cipher_memory_security; PRAGMA page_size; PRAGMA page_count; PRAGMA cache_size; PRAGMA journal_mode;",
       print_row, NULL);
  sq.close(db);
}

static void export_db(const char *plain, const char *enc, const char *key) {
  char sql[1024];
  unlink(enc);
  sqlite3 *db = open_db(plain, "");
  int64_t pages = query_int(db, "PRAGMA page_count;", NULL);
  snprintf(sql, sizeof sql, "ATTACH DATABASE '%s' AS exported KEY '%s'; SELECT sqlcipher_export('exported');", enc, key);
  uint64_t t0 = now_ns();
  exec(db, sql, NULL, NULL);
  double ms = ms_since(t0);
  int64_t out_pages = query_int(db, "PRAGMA exported.page_count;", NULL);
  exec(db, "DETACH DATABASE exported;", NULL, NULL);
  sq.close(db);
  printf("result\t%s\texport\tms=%.1f\tpages_in=%lld\tpages_out=%lld\tus_per_page=%.2f\n", label, ms, (long long)pages,
         (long long)out_pages, ms * 1000 / (out_pages ? out_pages : 1));
}

static void open_first_read(const char *path, const char *key, int n) {
  for (int i = 0; i < n; i++) {
    uint64_t t0 = now_ns();
    sqlite3 *db = open_db(path, key);
    int64_t tables = query_int(db, "SELECT count(*) FROM sqlite_master;", NULL);
    double ms = ms_since(t0);
    sq.close(db);
    printf("result\t%s\topen\tdb=%s\ti=%d\tms=%.1f\tkeyed=%d\tschema_rows=%lld\n", label, path, i, ms, key && *key,
           (long long)tables);
  }
}

static void scan_reps(sqlite3 *db, const char *name, const char *sql, int reps) {
  query_int(db, sql, NULL);
  for (int r = 0; r < reps; r++) {
    misses(db, 1);
    uint64_t t0 = now_ns();
    query_int(db, sql, NULL);
    double ms = ms_since(t0);
    int m = misses(db, 0);
    printf("result\t%s\tsynthetic\tdb=%s\trep=%d\tms=%.2f\tpages_read=%d\tus_per_page=%.2f\n", label, name, r, ms, m,
           ms * 1000 / (m ? m : 1));
  }
}

static void synthetic(const char *dir, const char *key, int pages, int reps) {
  char plain[512], enc[512], sql[256];
  snprintf(plain, sizeof plain, "%s/syn-plain.db", dir);
  snprintf(enc, sizeof enc, "%s/syn-enc.db", dir);
  unlink(plain);
  sqlite3 *db = open_db(plain, "");
  snprintf(sql, sizeof sql,
           "CREATE TABLE t(id INTEGER PRIMARY KEY, b BLOB); WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n"
           " WHERE i < %d) INSERT INTO t(b) SELECT randomblob(900) FROM n;",
           pages * 4);
  exec(db, sql, NULL, NULL);
  sq.close(db);
  export_db(plain, enc, key);
  open_first_read(plain, "", 1);
  open_first_read(enc, key, 1);
  const char *sum = "SELECT sum(length(b)) FROM t;";
  db = open_db(plain, "");
  exec(db, "PRAGMA cache_size = 16;", NULL, NULL);
  scan_reps(db, "plain", sum, reps);
  sq.close(db);
  db = open_db(enc, key);
  exec(db, "PRAGMA cache_size = 16;", NULL, NULL);
  scan_reps(db, "encrypted", sum, reps);
  sq.close(db);
  unlink(plain);
  unlink(enc);
}

static void integrity(const char *path, const char *key) {
  uint64_t t0 = now_ns();
  sqlite3 *db = open_db(path, key);
  int64_t pages = query_int(db, "PRAGMA page_count;", NULL);
  double open_ms = ms_since(t0);
  int64_t errors = 0;
  t0 = now_ns();
  exec(db, "PRAGMA cipher_integrity_check;", count_rows, &errors);
  double ms = ms_since(t0);
  sq.close(db);
  printf("result\t%s\tintegrity\topen_ms=%.1f\tms=%.1f\tpages=%lld\tus_per_page=%.2f\terror_rows=%lld\n", label, open_ms, ms,
         (long long)pages, ms * 1000 / (pages ? pages : 1), (long long)errors);
}

static void scan(const char *path, const char *key, const char *sql) {
  uint64_t t0 = now_ns();
  sqlite3 *db = open_db(path, key);
  query_int(db, "SELECT count(*) FROM sqlite_master;", NULL);
  double open_ms = ms_since(t0);
  misses(db, 1);
  int64_t rows = 0;
  t0 = now_ns();
  int64_t v = query_int(db, sql, &rows);
  double ms = ms_since(t0);
  int m = misses(db, 0);
  sq.close(db);
  printf("result\t%s\tscan\topen_ms=%.1f\tms=%.1f\tpages_read=%d\tus_per_page=%.2f\tfirst_value=%lld\trows=%lld\tsql=%s\n", label,
         open_ms, ms, m, ms * 1000 / (m ? m : 1), (long long)v, (long long)rows, sql);
}

static void id_after(const char *json, const char *field, char *out, size_t n) {
  const char *p = json ? strstr(json, field) : NULL;
  size_t i = 0;
  if (p) {
    p += strlen(field);
    while (*p >= '0' && *p <= '9' && i + 1 < n) out[i++] = *p++;
  }
  out[i] = '\0';
}

static void substitute(const char *cmd, const char *group, const char *contact, char *out, size_t n) {
  size_t o = 0;
  for (const char *p = cmd; *p && o + 1 < n;) {
    const char *with = !strncmp(p, "{group}", 7) ? group : !strncmp(p, "{contact}", 9) ? contact : NULL;
    if (with) {
      for (const char *w = with; *w && o + 1 < n;) out[o++] = *w++;
      p += *p == '{' && p[1] == 'g' ? 7 : 9;
    } else {
      out[o++] = *p++;
    }
  }
  out[o] = '\0';
}

static void core(const char *prefix, const char *key, int ncmds, char **cmds) {
  void (*init)(int *, char ***) = (void (*)(int *, char ***))sym("hs_init_with_rtsopts");
  char *(*migrate)(const char *, const char *, const char *, void **) =
    (char *(*)(const char *, const char *, const char *, void **))sym("chat_migrate_init");
  char *(*send)(void *, const char *) = (char *(*)(void *, const char *))sym("chat_send_cmd");
  static char *rts[] = {"simplex", "+RTS", "-A64m", "-H64m", "-xn", NULL};
  int rts_argc = 5;
  char **rts_argv = rts;
  uint64_t t0 = now_ns();
  init(&rts_argc, &rts_argv);
  printf("result\t%s\tcore\tstep=hs_init\tms=%.1f\n", label, ms_since(t0));
  void *ctrl = NULL;
  t0 = now_ns();
  char *r = migrate(prefix, key, "yesUp", &ctrl);
  printf("result\t%s\tcore\tstep=chat_migrate_init\tms=%.1f\tresponse=%.120s\n", label, ms_since(t0), r ? r : "(null)");
  free(r);
  if (!ctrl) {
    printf("error\t%s\tcore\tno controller\n", label);
    return;
  }
  char group[24] = "", contact[24] = "", cmd[256], head[1025];
  for (int i = 0; i < ncmds; i++) {
    substitute(cmds[i], group, contact, cmd, sizeof cmd);
    t0 = now_ns();
    r = send(ctrl, cmd);
    double ms = ms_since(t0);
    size_t len = r ? strlen(r) : 0;
    snprintf(head, sizeof head, "%s", r ? r : "(null)");
    for (char *h = head; *h; h++)
      if (*h == '\t' || *h == '\n' || *h == '\r') *h = ' ';
    printf("result\t%s\tcore\tstep=%d\tcmd=%s\tms=%.1f\tbytes=%zu\tresponse=%s\n", label, i, cmd, ms, len, head);
    fflush(stdout);
    if (!group[0]) id_after(r, "\"groupInfo\":{\"groupId\":", group, sizeof group);
    if (!contact[0]) id_after(r, "\"contactId\":", contact, sizeof contact);
    free(r);
  }
}

int main(int argc, char **argv) {
  if (argc < 6) {
    fprintf(stderr,
            "usage: dbbench <label> <cpu or -1> <dir of libsimplex.so> <command> <args>\n"
            "  info <db> <key>\n"
            "  export <plain db> <encrypted db> <key>\n"
            "  open <db> <key> <times>\n"
            "  synthetic <dir> <key> <pages> <reps>\n"
            "  integrity <db> <key>\n"
            "  scan <db> <key> <sql>\n"
            "  core <db prefix> <key> <command>...\n");
    return 2;
  }
  label = argv[1];
  pin(atoi(argv[2]));
  load(argv[3]);
  const char *cmd = argv[4];
  if (strcmp(cmd, "core")) load_sqlite();
  if (!strcmp(cmd, "info") && argc == 7) info(argv[5], argv[6]);
  else if (!strcmp(cmd, "export") && argc == 8) export_db(argv[5], argv[6], argv[7]);
  else if (!strcmp(cmd, "open") && argc == 8) open_first_read(argv[5], argv[6], atoi(argv[7]));
  else if (!strcmp(cmd, "synthetic") && argc == 9) synthetic(argv[5], argv[6], atoi(argv[7]), atoi(argv[8]));
  else if (!strcmp(cmd, "integrity") && argc == 7) integrity(argv[5], argv[6]);
  else if (!strcmp(cmd, "scan") && argc == 8) scan(argv[5], argv[6], argv[7]);
  else if (!strcmp(cmd, "core") && argc >= 8) core(argv[5], argv[6], argc - 7, argv + 7);
  else {
    fprintf(stderr, "dbbench: wrong command or arguments\n");
    return 2;
  }
  printf("result\t%s\tcpu\tlast=%d\n", label, sched_getcpu());
  fflush(stdout);
  _exit(0);
}
