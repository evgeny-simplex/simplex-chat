#define _GNU_SOURCE
#include <dlfcn.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define HELD 200
#define PAGE 20
#define CHAT0 10000
#define MAX_PAGES 15
#define OPENS 10
#define NOPS 2000
#define FORCED_GCS 20
#define PIL_STACK (4 << 20)
#define PIL_CELL 16
#define PIL_MARK 0x5a5a5a5a5a5a5a50ULL
#define HS_STATS 17

enum { OPEN, NEW, STATUS, REACT, EDIT, UP, DOWN, KINDS };
static const char *kind_names[KINDS] = {"open", "new", "status", "reaction", "edit", "scroll-up", "scroll-down"};

static const char *senders[] = {"You", "Alice", "Bob Smith", "Charlie", "Дарья", "Eve 🦊", "Frank", "Grace Müller"};
#define SENDERS (sizeof(senders) / sizeof(*senders))
static const char *emojis[] = {"👍", "❤️", "😂", "😮", "😢", "🙏"};
#define EMOJIS (sizeof(emojis) / sizeof(*emojis))
static const char *words[] = {
  "hello", "the", "meeting", "is", "tomorrow", "at", "10:30", "ok", "thanks", "see", "you", "there", "privacy",
  "relay", "group", "file", "photo", "link", "https://simplex.chat/contact", "lol", "agree", "why", "because",
  "message", "draft", "send", "later", "and", "a", "to", "it", "we", "can", "not", "sure", "about", "this",
  "привет", "спасибо", "встреча", "завтра", "хорошо", "😀", "👍", "🎉", "❤️", "Grüße", "café", "naïve",
};
#define WORDS (sizeof(words) / sizeof(*words))
static const char *special_words[] = {"\"quoted\"", "C:\\Users\\me", "x^2", "50%", "a/b", "it's", "#tag", "@alice", "(sic)", "[1]"};
#define SPECIAL_WORDS (sizeof(special_words) / sizeof(*special_words))

typedef struct {
  int emoji;
  uint32_t count;
} reaction;

typedef struct {
  uint32_t id, ts, status, qid;
  int sender;
  char *text;
  char *qtext;
  int nreact;
  reaction react[EMOJIS];
} item;

typedef struct {
  int kind;
  uint32_t id, value, first, n;
  const char *str;
} op;

typedef struct {
  char *p;
  size_t len, cap;
} buf;

typedef struct {
  uint8_t kind, gc;
  int32_t nops, bytes;
  uint32_t apply_ns, emit_ns, emit_first_ns;
  int64_t alloc_apply, alloc_emit, alloc_emit_first, gc_ns, last_gc_ns;
  uint64_t hash;
} rec;

static uint64_t rng;
static item *chat;
static uint32_t chat_cap, last, lo, hi;
static int pages;

static uint64_t rnd(void) {
  uint64_t z = (rng += 0x9e3779b97f4a7c15ULL);
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
  return z ^ (z >> 31);
}

static uint64_t clock_ns(clockid_t clock) {
  struct timespec t;
  clock_gettime(clock, &t);
  return (uint64_t)t.tv_sec * 1000000000ULL + (uint64_t)t.tv_nsec;
}

static uint64_t now_ns(void) { return clock_ns(CLOCK_MONOTONIC); }

static void die(const char *msg, const char *arg) {
  fprintf(stderr, "vsbench: %s %s\n", msg, arg ? arg : "");
  exit(2);
}

static void put(buf *b, const void *s, size_t n) {
  if (b->len + n + 1 > b->cap) {
    b->cap = (b->len + n + 1) * 2;
    b->p = realloc(b->p, b->cap);
    if (!b->p) die("out of memory", NULL);
  }
  memcpy(b->p + b->len, s, n);
  b->len += n;
  b->p[b->len] = 0;
}

static void puts_(buf *b, const char *s) { put(b, s, strlen(s)); }

static void putf(buf *b, const char *fmt, uint32_t v) {
  char s[32];
  put(b, s, (size_t)snprintf(s, sizeof(s), fmt, v));
}

static char *gen_text(void) {
  uint32_t r = rnd() % 100;
  size_t target = r < 8 ? 0 : r < 60 ? 10 + rnd() % 60 : r < 90 ? 70 + rnd() % 130 : 200 + rnd() % 200;
  char *t = malloc(401);
  size_t n = 0;
  while (n < target) {
    const char *w = rnd() % 50 == 0 ? special_words[rnd() % SPECIAL_WORDS] : words[rnd() % WORDS];
    size_t wl = strlen(w);
    if (n + (n ? 1 : 0) + wl > 400) break;
    if (n) t[n++] = rnd() % 20 == 0 ? '\n' : ' ';
    memcpy(t + n, w, wl);
    n += wl;
  }
  t[n] = 0;
  return t;
}

static char *quote_of(const char *text) {
  size_t n = strlen(text);
  if (n == 0) return strdup("📷 Photo");
  if (n > 40) {
    n = 40;
    while (n > 0 && ((unsigned char)text[n] & 0xc0) == 0x80) n--;
  }
  return strndup(text, n);
}

static void add_reaction(item *it, int e, uint32_t count) {
  for (int k = 0; k < it->nreact; k++)
    if (it->react[k].emoji == e) {
      it->react[k].count += count;
      return;
    }
  it->react[it->nreact].emoji = e;
  it->react[it->nreact].count = count;
  it->nreact++;
}

static void gen_item(uint32_t id) {
  if (id >= chat_cap) {
    chat_cap *= 2;
    chat = realloc(chat, chat_cap * sizeof(item));
    if (!chat) die("out of memory", NULL);
  }
  item *it = &chat[id];
  memset(it, 0, sizeof(*it));
  it->id = id;
  it->ts = 1765800000 + id * 47 + (uint32_t)(rnd() % 40);
  it->sender = (int)(rnd() % SENDERS);
  it->status = (uint32_t)(rnd() % 5);
  it->text = gen_text();
  if (rnd() % 10 == 0) {
    int n = 1 + (int)(rnd() % 3);
    for (int k = 0; k < n; k++) {
      int e = (int)(rnd() % EMOJIS);
      uint32_t count = 1 + (uint32_t)(rnd() % 4);
      add_reaction(it, e, count);
    }
  }
  if (id > 1 && rnd() % 7 == 0) {
    uint32_t back = id - 1 < 30 ? id - 1 : 30;
    it->qid = id - 1 - (uint32_t)(rnd() % back);
    it->qtext = quote_of(chat[it->qid].text);
  }
}

static void range(op *o, int kind, uint32_t first, uint32_t n) {
  o->kind = kind;
  o->first = first;
  o->n = n;
}

static void scroll(op *o, int kind) {
  if (kind == UP) {
    lo -= PAGE;
    hi -= PAGE;
    pages++;
    range(o, UP, lo, PAGE);
  } else {
    range(o, DOWN, hi + 1, PAGE);
    lo += PAGE;
    hi += PAGE;
    pages--;
  }
}

static void next_op(op *o) {
  uint32_t r = (uint32_t)(rnd() % 100);
  uint32_t target = hi - (uint32_t)(rnd() % 100);
  item *it = &chat[target];
  memset(o, 0, sizeof(*o));
  if (r < 25) {
    if (pages > 0) {
      scroll(o, DOWN);
      return;
    }
    gen_item(++last);
    hi = last;
    lo = hi - HELD + 1;
    range(o, NEW, last, 1);
  } else if (r < 55) {
    it->status = (it->status + 1 + (uint32_t)(rnd() % 4)) % 5;
    o->kind = STATUS;
    o->id = target;
    o->value = it->status;
  } else if (r < 70) {
    int e = (int)(rnd() % EMOJIS);
    add_reaction(it, e, 1);
    o->kind = REACT;
    o->id = target;
    o->str = emojis[e];
  } else if (r < 75) {
    free(it->text);
    it->text = gen_text();
    o->kind = EDIT;
    o->id = target;
    o->str = it->text;
  } else if (pages == 0) {
    scroll(o, UP);
  } else if (pages == MAX_PAGES || rnd() % 2) {
    scroll(o, DOWN);
  } else {
    scroll(o, UP);
  }
}

static void put_u32(buf *b, uint32_t v) {
  uint8_t s[4] = {(uint8_t)v, (uint8_t)(v >> 8), (uint8_t)(v >> 16), (uint8_t)(v >> 24)};
  put(b, s, 4);
}

static void put_bytes(buf *b, const char *s) {
  size_t n = s ? strlen(s) : 0;
  put_u32(b, (uint32_t)n);
  put(b, s, n);
}

static void bin_item(buf *b, const item *it) {
  put_u32(b, it->id);
  put_bytes(b, senders[it->sender]);
  put_u32(b, it->ts);
  put_u32(b, it->status);
  put_bytes(b, it->text);
  put_u32(b, (uint32_t)it->nreact);
  for (int k = 0; k < it->nreact; k++) {
    put_bytes(b, emojis[it->react[k].emoji]);
    put_u32(b, it->react[k].count);
  }
  put_u32(b, it->qid);
  if (it->qid) put_bytes(b, it->qtext);
}

static void bin_op(buf *b, const op *o) {
  b->len = 0;
  put_u32(b, (uint32_t)o->kind);
  switch (o->kind) {
  case NEW:
    bin_item(b, &chat[o->first]);
    break;
  case STATUS:
    put_u32(b, o->id);
    put_u32(b, o->value);
    break;
  case REACT:
  case EDIT:
    put_u32(b, o->id);
    put_bytes(b, o->str);
    break;
  default:
    put_u32(b, o->n);
    for (uint32_t k = 0; k < o->n; k++) bin_item(b, &chat[o->first + k]);
  }
}

static void lisp_str(buf *b, const char *s) {
  if (!s || !*s) {
    puts_(b, "NIL");
    return;
  }
  puts_(b, "\"");
  for (const unsigned char *c = (const unsigned char *)s; *c; c++) {
    char e[2] = {'\\', (char)*c};
    if (*c == '"' || *c == '\\' || *c == '^') {
      put(b, e, 2);
    } else if (*c == 127) {
      puts_(b, "^?");
    } else if (*c < 32) {
      e[0] = '^';
      e[1] = (char)(*c | 64);
      put(b, e, 2);
    } else {
      put(b, c, 1);
    }
  }
  puts_(b, "\"");
}

static void lisp_item(buf *b, const item *it) {
  putf(b, "(%u ", it->id);
  lisp_str(b, senders[it->sender]);
  putf(b, " %u", it->ts);
  putf(b, " %u ", it->status);
  lisp_str(b, it->text);
  if (it->nreact) {
    puts_(b, " (");
    for (int k = 0; k < it->nreact; k++) {
      puts_(b, k ? " (" : "(");
      lisp_str(b, emojis[it->react[k].emoji]);
      putf(b, " . %u)", it->react[k].count);
    }
    puts_(b, ")");
  } else {
    puts_(b, " NIL");
  }
  if (it->qid) {
    putf(b, " (%u . ", it->qid);
    lisp_str(b, it->qtext);
    puts_(b, "))");
  } else {
    puts_(b, " NIL)");
  }
}

static void lisp_op(buf *b, const op *o) {
  static const char *fun[KINDS] = {"vsOpen", "vsNew", "vsStatus", "vsReact", "vsEdit", "vsUp", "vsDown"};
  b->len = 0;
  puts_(b, "(");
  puts_(b, fun[o->kind]);
  switch (o->kind) {
  case NEW:
    puts_(b, " '");
    lisp_item(b, &chat[o->first]);
    break;
  case STATUS:
    putf(b, " %u", o->id);
    putf(b, " %u", o->value);
    break;
  case REACT:
  case EDIT:
    putf(b, " %u ", o->id);
    lisp_str(b, o->str);
    break;
  default:
    puts_(b, " '(");
    for (uint32_t k = 0; k < o->n; k++) {
      if (k) puts_(b, " ");
      lisp_item(b, &chat[o->first + k]);
    }
    puts_(b, ")");
  }
  puts_(b, ")");
}

static int pil;
static int mem_mode;
static int parse_mode;
static int encode_mode;

static int (*pil_init)(char *, int, int, char **);
static char *(*pil_eval)(char *);
static uint64_t *pil_avail;
static uint64_t *pil_marker;

static void *hs_st;
static void (*hs_init)(int *, char ***);
static void *(*hs_new)(void);
static int (*hs_apply)(void *, const uint8_t *, int);
static uint8_t *(*hs_emit)(void *, int *);
static int (*hs_nop)(void *);
static int (*hs_stats)(void *, int64_t *);
static void (*hs_gc)(void);
static int64_t hs_prev[HS_STATS];

#ifdef VS_HS_LINKED
void hs_init_with_rtsopts(int *argc, char **argv[]);
void *chat_vs_new(void);
int chat_vs_apply(void *, const uint8_t *, int);
uint8_t *chat_vs_emit(void *, int *);
int chat_vs_nop(void *);
int chat_vs_stats(void *, int64_t *);
void chat_vs_gc(void);
#endif

static void *sym(void *h, const char *name) {
  void *p = dlsym(h, name);
  if (!p) die("missing symbol", name);
  return p;
}

static char *pil_call(const char *expr) {
  char *r = pil_eval((char *)expr);
  if (!r || !strcmp(r, "-ERR-")) die("evaluation failed:", expr);
  return r;
}

static long pil_number(const char *expr) {
  char *r = pil_call(expr);
  long n = strtol(r, NULL, 10);
  free(r);
  return n;
}

static uint64_t *cell(uint64_t p) { return (uint64_t *)(uintptr_t)p; }

static size_t pil_free_cells(uint64_t **tail) {
  size_t n = 0;
  uint64_t *t = NULL;
  for (uint64_t p = *pil_avail; p; p = t[0]) {
    t = cell(p);
    n++;
  }
  if (tail) *tail = t;
  return n;
}

static size_t pil_plant(void) {
  size_t n = pil_free_cells(&pil_marker);
  if (pil_marker) pil_marker[1] = PIL_MARK;
  return n;
}

static int pil_collected(void) { return !pil_marker || pil_marker[1] != PIL_MARK; }

static void init_pil(const char *dir) {
  char path[4096];
  snprintf(path, sizeof(path), "%s/picolisp.so", dir);
  void *h = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
  if (!h) die("dlopen failed:", dlerror());
  pil_init = (int (*)(char *, int, int, char **))sym(h, "picolisp");
  pil_eval = (char *(*)(char *))sym(h, "evaluate");
  pil_avail = (uint64_t *)sym(h, "$Avail");
  static char lib[4096], model[4096];
  snprintf(lib, sizeof(lib), "%s/lib.l", dir);
  snprintf(model, sizeof(model), "%s/vs.l", dir);
  char *av[] = {"picolisp", lib, model, NULL};
  char *stack = malloc(PIL_STACK);
  if (!stack || !(pil_init(stack, PIL_STACK, 3, av) & 1)) die("picolisp init failed", NULL);
  pil_plant();
}

static void init_hs(const char *lib, int nrts, char **rts) {
#ifdef VS_HS_LINKED
  (void)lib;
  hs_init = hs_init_with_rtsopts;
  hs_new = chat_vs_new;
  hs_apply = chat_vs_apply;
  hs_emit = chat_vs_emit;
  hs_nop = chat_vs_nop;
  hs_stats = chat_vs_stats;
  hs_gc = chat_vs_gc;
#else
  void *h = dlopen(lib, RTLD_NOW | RTLD_GLOBAL);
  if (!h) die("dlopen failed:", dlerror());
  hs_init = (void (*)(int *, char ***))sym(h, "hs_init_with_rtsopts");
  hs_new = (void *(*)(void))sym(h, "chat_vs_new");
  hs_apply = (int (*)(void *, const uint8_t *, int))sym(h, "chat_vs_apply");
  hs_emit = (uint8_t * (*)(void *, int *)) sym(h, "chat_vs_emit");
  hs_nop = (int (*)(void *))sym(h, "chat_vs_nop");
  hs_stats = (int (*)(void *, int64_t *))sym(h, "chat_vs_stats");
  hs_gc = (void (*)(void))sym(h, "chat_vs_gc");
#endif
  char **argv = calloc((size_t)nrts + 3, sizeof(char *));
  int argc = 0;
  argv[argc++] = "vsbench";
  argv[argc++] = "+RTS";
  for (int k = 0; k < nrts; k++) argv[argc++] = rts[k];
  char **pargv = argv;
  hs_init(&argc, &pargv);
  hs_st = hs_new();
  if (hs_stats(hs_st, hs_prev) != HS_STATS) die("RTS statistics are off: -T is required", NULL);
}

static long rss_kb(void) {
  long size = 0, resident = 0;
  FILE *f = fopen("/proc/self/statm", "r");
  if (f) {
    if (fscanf(f, "%ld %ld", &size, &resident) != 2) resident = 0;
    fclose(f);
  }
  return resident * (sysconf(_SC_PAGESIZE) / 1024);
}

static int64_t live_bytes(int64_t *heap) {
  if (pil) {
    free(pil_call("(gc)"));
    long heaps = pil_number("(heap)");
    size_t free_cells = pil_plant();
    *heap = (int64_t)heaps << 20;
    return ((int64_t)heaps * 65536 - (int64_t)free_cells) * PIL_CELL;
  }
  int64_t s[HS_STATS];
  hs_gc();
  hs_stats(hs_st, s);
  *heap = s[14];
  return s[13];
}

static uint64_t fnv(uint64_t h, const void *p, size_t n) {
  for (const uint8_t *c = p; n--; c++) h = (h ^ *c) * 0x100000001b3ULL;
  return h;
}

static buf in;
static uint64_t checksum = 0xcbf29ce484222325ULL;
static FILE *dump;
static long dump_from = -1, dump_to = -1;

static char *emit_diff(int *len) {
  if (!pil) return (char *)hs_emit(hs_st, len);
  char *diff = pil_call("*Diff");
  *len = (int)strlen(diff);
  return diff;
}

static void run_op(const op *o, long index, rec *r) {
  size_t f0 = 0, f1 = 0, f2 = 0;
  int gc_apply = 0, gc_emit = 0;
  int len = 0, first_len = 0;
  char *diff, *first = NULL;
  uint64_t first_ns = 0;
  int64_t first_alloc = -1;
  if (pil) lisp_op(&in, o); else bin_op(&in, o);
  if (parse_mode) {
    size_t name = strcspn(in.p, " ");
    char *expr = malloc(in.len + 16);
    snprintf(expr, in.len + 16, "(vsParse%s", in.p + name);
    uint64_t t0 = now_ns();
    free(pil_call(expr));
    uint64_t t1 = now_ns();
    free(expr);
    memset(r, 0, sizeof(*r));
    r->kind = (uint8_t)o->kind;
    r->apply_ns = (uint32_t)(t1 - t0);
    r->alloc_apply = r->alloc_emit = r->alloc_emit_first = -1;
    if (pil_collected()) {
      r->gc = 3;
      pil_plant();
    }
    return;
  }
  if (pil && mem_mode) f0 = pil_plant();
  uint64_t t0 = now_ns();
  int n = pil ? (int)pil_number(in.p) : hs_apply(hs_st, (const uint8_t *)in.p, (int)in.len);
  uint64_t t1 = now_ns();
  if (pil && mem_mode) {
    gc_apply = pil_collected();
    f1 = pil_plant();
  }
  if (encode_mode) {
    uint64_t e0 = now_ns();
    first = emit_diff(&first_len);
    first_ns = now_ns() - e0;
    if (!pil) {
      int64_t s[HS_STATS];
      hs_stats(hs_st, s);
      first_alloc = s[1];
    }
  }
  uint64_t t2 = now_ns();
  diff = emit_diff(&len);
  uint64_t t3 = now_ns();
  if (n < 0) die("apply failed:", in.p);
  if (first && (first_len != len || memcmp(first, diff, (size_t)len))) die("the two emits differ:", in.p);
  free(first);
  uint64_t h = fnv(0xcbf29ce484222325ULL, diff, (size_t)len);
  checksum = fnv(checksum, diff, (size_t)len);
  checksum = fnv(checksum, "\n", 1);
  if (dump && index >= dump_from && index <= dump_to) fprintf(dump, "%ld %s\n%.*s\n", index, kind_names[o->kind], len, diff);
  free(diff);
  memset(r, 0, sizeof(*r));
  r->kind = (uint8_t)o->kind;
  r->nops = n;
  r->bytes = len;
  r->apply_ns = (uint32_t)(t1 - t0);
  r->emit_ns = (uint32_t)(t3 - t2);
  r->emit_first_ns = (uint32_t)first_ns;
  r->hash = h;
  r->alloc_apply = r->alloc_emit = -1;
  r->alloc_emit_first = first_alloc;
  if (pil) {
    if (mem_mode) {
      gc_emit = pil_collected();
      f2 = pil_plant();
      if (!gc_apply) r->alloc_apply = (int64_t)(f0 - f1) * PIL_CELL;
      if (!gc_emit) r->alloc_emit = (int64_t)(f1 - f2) * PIL_CELL;
      r->gc = (uint8_t)(gc_apply | gc_emit << 1);
    } else if (pil_collected()) {
      r->gc = 3;
      pil_plant();
    }
  } else {
    int64_t s[HS_STATS];
    hs_stats(hs_st, s);
    r->alloc_apply = s[0];
    r->alloc_emit = s[1];
    if (s[2] != hs_prev[2]) {
      r->gc = 3;
      r->gc_ns = s[7] - hs_prev[7];
      r->last_gc_ns = s[15];
    }
    memcpy(hs_prev, s, sizeof(s));
  }
}

static void open_op(op *o) {
  memset(o, 0, sizeof(*o));
  range(o, OPEN, lo, HELD);
}

static void run_ops(rec *recs, long from, long to, void (*make_op)(op *)) {
  op o;
  for (long k = from; k < to; k++) {
    make_op(&o);
    run_op(&o, k, &recs[k]);
  }
}

static int cmp_u32(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return x < y ? -1 : x > y;
}

static int cmp_i64(const void *a, const void *b) {
  int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
  return x < y ? -1 : x > y;
}

static uint32_t pct(uint32_t *a, size_t n, double p) { return n ? a[(size_t)(p * (double)(n - 1) + 0.5)] : 0; }

static int64_t pct64(int64_t *a, size_t n, double p) { return n ? a[(size_t)(p * (double)(n - 1) + 0.5)] : -1; }

static void summary(FILE *f, const char *impl, const char *label, rec *recs, size_t nrecs, int kind) {
  uint32_t *ap = malloc(nrecs * sizeof(uint32_t) + 1), *em = malloc(nrecs * sizeof(uint32_t) + 1), *tot = malloc(nrecs * sizeof(uint32_t) + 1),
           *by = malloc(nrecs * sizeof(uint32_t) + 1), *no = malloc(nrecs * sizeof(uint32_t) + 1);
  int64_t *aa = malloc(nrecs * sizeof(int64_t) + 1), *ae = malloc(nrecs * sizeof(int64_t) + 1);
  size_t n = 0, na = 0, ne = 0, gcs = 0;
  uint64_t sum = 0;
  for (size_t k = 0; k < nrecs; k++) {
    rec *r = &recs[k];
    if (kind >= 0 && r->kind != kind) continue;
    ap[n] = r->apply_ns;
    em[n] = r->emit_ns;
    tot[n] = r->apply_ns + r->emit_ns;
    by[n] = (uint32_t)r->bytes;
    no[n] = (uint32_t)r->nops;
    sum += tot[n];
    n++;
    if (r->alloc_apply >= 0) aa[na++] = r->alloc_apply;
    if (r->alloc_emit >= 0) ae[ne++] = r->alloc_emit;
    if (r->gc) gcs++;
  }
  qsort(ap, n, sizeof(uint32_t), cmp_u32);
  qsort(em, n, sizeof(uint32_t), cmp_u32);
  qsort(tot, n, sizeof(uint32_t), cmp_u32);
  qsort(by, n, sizeof(uint32_t), cmp_u32);
  qsort(no, n, sizeof(uint32_t), cmp_u32);
  qsort(aa, na, sizeof(int64_t), cmp_i64);
  qsort(ae, ne, sizeof(int64_t), cmp_i64);
  fprintf(f, "%s\t%s\t%zu\t%u\t%u\t%u\t%u\t%u\t%u\t%u\t%u\t%u\t%llu\t%u\t%u\t%lld\t%lld\t%zu\n", impl, label, n, pct(ap, n, 0.5), pct(ap, n, 0.9),
          pct(ap, n, 0.99), n ? ap[n - 1] : 0, pct(em, n, 0.5), pct(em, n, 0.99), pct(tot, n, 0.5), pct(tot, n, 0.99), n ? tot[n - 1] : 0,
          (unsigned long long)(n ? sum / n : 0), pct(by, n, 0.5), pct(no, n, 0.5), (long long)pct64(aa, na, 0.5), (long long)pct64(ae, ne, 0.5), gcs);
  free(ap);
  free(em);
  free(tot);
  free(by);
  free(no);
  free(aa);
  free(ae);
}

static FILE *out_file(const char *prefix, const char *suffix) {
  char path[4096];
  snprintf(path, sizeof(path), "%s-%s", prefix, suffix);
  FILE *f = fopen(path, "w");
  if (!f) die("cannot write", path);
  return f;
}

int main(int argc, char **argv) {
  if (argc < 9) {
    fprintf(stderr, "usage: vsbench pil|hs time|mem|parse|encode <out prefix> <cpu,cpu..|-1> <seed> <warm-up ops> <ops> <lib dir|lib|-> [RTS options]\n");
    return 2;
  }
  const char *impl = argv[1];
  pil = !strcmp(impl, "pil");
  mem_mode = !strcmp(argv[2], "mem");
  parse_mode = !strcmp(argv[2], "parse");
  encode_mode = !strcmp(argv[2], "encode");
  if (parse_mode && !pil) die("parse mode measures PicoLisp's reader only", NULL);
  const char *prefix = argv[3];
  const char *cpus = argv[4];
  rng = strtoull(argv[5], NULL, 10);
  long warmup = atol(argv[6]), nops = atol(argv[7]);
  if (strcmp(cpus, "-1")) {
    cpu_set_t set;
    CPU_ZERO(&set);
    for (const char *c = cpus; *c; c += strcspn(c, ",") + (c[strcspn(c, ",")] == ',')) CPU_SET(atoi(c), &set);
    if (sched_setaffinity(0, sizeof(set), &set)) die("sched_setaffinity failed", cpus);
  }
  const char *range_env = getenv("VS_DUMP");
  if (range_env && sscanf(range_env, "%ld:%ld", &dump_from, &dump_to) == 2) dump = out_file(prefix, "dump.txt");

  long rss_start = rss_kb();
  uint64_t t_init = now_ns();
  if (pil) init_pil(argv[8]); else init_hs(argv[8], argc - 9, argv + 9);
  t_init = now_ns() - t_init;
  long rss_init = rss_kb();

  chat_cap = 2 * CHAT0;
  chat = malloc(chat_cap * sizeof(item));
  for (uint32_t id = 1; id <= CHAT0; id++) gen_item(id);
  last = hi = CHAT0;
  lo = hi - HELD + 1;

  int64_t heap0 = 0, heap1 = 0, heap2 = 0, live0 = 0, live1 = 0, live2 = 0;
  if (mem_mode) live0 = live_bytes(&heap0);

  long measured_from = OPENS + warmup + OPENS, total = measured_from + nops;
  rec *recs = calloc((size_t)total, sizeof(rec));
  run_ops(recs, 0, OPENS, open_op);
  long rss_open = rss_kb();
  if (mem_mode) live1 = live_bytes(&heap1);
  uint64_t checksum_open = checksum;
  uint64_t t_run = now_ns();
  run_ops(recs, OPENS, OPENS + warmup, next_op);
  run_ops(recs, OPENS + warmup, measured_from, open_op);
  uint64_t cpu_process = clock_ns(CLOCK_PROCESS_CPUTIME_ID), cpu_thread = clock_ns(CLOCK_THREAD_CPUTIME_ID);
  run_ops(recs, measured_from, total, next_op);
  cpu_process = clock_ns(CLOCK_PROCESS_CPUTIME_ID) - cpu_process;
  cpu_thread = clock_ns(CLOCK_THREAD_CPUTIME_ID) - cpu_thread;
  t_run = now_ns() - t_run;
  long rss_end = rss_kb();

  uint32_t nop_ns[NOPS], gc_ns[FORCED_GCS];
  for (int k = 0; k < NOPS; k++) {
    uint64_t t0 = now_ns();
    if (pil) free(pil_call("T")); else hs_nop(hs_st);
    nop_ns[k] = (uint32_t)(now_ns() - t0);
  }
  qsort(nop_ns, NOPS, sizeof(uint32_t), cmp_u32);
  for (int k = 0; k < FORCED_GCS; k++) {
    uint64_t t0 = now_ns();
    if (pil) free(pil_call("(gc)")); else hs_gc();
    gc_ns[k] = (uint32_t)(now_ns() - t0);
  }
  qsort(gc_ns, FORCED_GCS, sizeof(uint32_t), cmp_u32);
  if (mem_mode) live2 = live_bytes(&heap2);

  FILE *f = out_file(prefix, "ops.tsv");
  fprintf(f, "index\tkind\tapply_ns\temit_ns\tdiff_ops\tdiff_bytes\tgc\tgc_ns\tlast_gc_ns\talloc_apply\talloc_emit\thash\temit_first_ns\talloc_emit_first\n");
  for (long k = 0; k < total; k++) {
    rec *r = &recs[k];
    fprintf(f, "%ld\t%s\t%u\t%u\t%d\t%d\t%u\t%lld\t%lld\t%lld\t%lld\t%016llx\t%u\t%lld\n", k, kind_names[r->kind], r->apply_ns, r->emit_ns, r->nops, r->bytes,
            r->gc, (long long)r->gc_ns, (long long)r->last_gc_ns, (long long)r->alloc_apply, (long long)r->alloc_emit, (unsigned long long)r->hash,
            r->emit_first_ns, (long long)r->alloc_emit_first);
  }
  fclose(f);

  f = out_file(prefix, "summary.tsv");
  fprintf(f, "impl\tkind\tcount\tapply_p50\tapply_p90\tapply_p99\tapply_max\temit_p50\temit_p99\ttotal_p50\ttotal_p99\ttotal_max\ttotal_mean\t"
             "diff_bytes_p50\tdiff_ops_p50\talloc_apply_p50\talloc_emit_p50\tgc_ops\n");
  summary(f, impl, "open-cold", recs, OPENS, OPEN);
  summary(f, impl, "open", recs + OPENS + warmup, OPENS, OPEN);
  rec *measured = recs + measured_from;
  for (int kind = NEW; kind < KINDS; kind++) summary(f, impl, kind_names[kind], measured, (size_t)nops, kind);
  summary(f, impl, "all", measured, (size_t)nops, -1);
  fclose(f);

  f = out_file(prefix, "info.tsv");
  fprintf(f, "impl\t%s\nmode\t%s\ncpus\t%s\nseed\t%s\nwarmup\t%ld\nops\t%ld\n", impl, argv[2], cpus, argv[5], warmup, nops);
  for (int k = 9; k < argc; k++) fprintf(f, "rts\t%s\n", argv[k]);
  fprintf(f, "checksum_open\t%016llx\nchecksum\t%016llx\n", (unsigned long long)checksum_open, (unsigned long long)checksum);
  fprintf(f, "init_ns\t%llu\nrun_ns\t%llu\n", (unsigned long long)t_init, (unsigned long long)t_run);
  fprintf(f, "measured_from\t%ld\ncpu_process_ns\t%llu\ncpu_thread_ns\t%llu\n", measured_from, (unsigned long long)cpu_process,
          (unsigned long long)cpu_thread);
  fprintf(f, "rss_start_kb\t%ld\nrss_init_kb\t%ld\nrss_open_kb\t%ld\nrss_end_kb\t%ld\n", rss_start, rss_init, rss_open, rss_end);
  fprintf(f, "nop_p50_ns\t%u\nnop_p99_ns\t%u\n", pct(nop_ns, NOPS, 0.5), pct(nop_ns, NOPS, 0.99));
  fprintf(f, "forced_gc_p50_ns\t%u\nforced_gc_max_ns\t%u\n", pct(gc_ns, FORCED_GCS, 0.5), gc_ns[FORCED_GCS - 1]);
  if (mem_mode)
    fprintf(f, "live_init\t%lld\nlive_open\t%lld\nlive_end\t%lld\nheap_init\t%lld\nheap_open\t%lld\nheap_end\t%lld\n", (long long)live0, (long long)live1,
            (long long)live2, (long long)heap0, (long long)heap1, (long long)heap2);
  if (pil) {
    fprintf(f, "heaps_end\t%ld\n", pil_number("(heap)"));
  } else {
    static const char *names[HS_STATS] = {"apply_alloc", "emit_alloc", "gcs", "major_gcs", "allocated_bytes", "max_live_bytes", "max_mem_in_use_bytes",
                                         "gc_elapsed_ns", "gc_cpu_ns", "nonmoving_gc_sync_elapsed_ns", "nonmoving_gc_sync_max_elapsed_ns",
                                         "nonmoving_gc_elapsed_ns", "nonmoving_gc_max_elapsed_ns", "gcdetails_live_bytes", "gcdetails_mem_in_use_bytes",
                                         "gcdetails_elapsed_ns", "gcdetails_gen"};
    int64_t s[HS_STATS];
    hs_stats(hs_st, s);
    for (int k = 2; k < HS_STATS; k++) fprintf(f, "%s\t%lld\n", names[k], (long long)s[k]);
  }
  fclose(f);
  if (dump) fclose(dump);
  if (pil && !mem_mode && !parse_mode && !encode_mode) {
    char *profile = pil_eval("(vsProfile 1000)");
    char path[4096];
    snprintf(path, sizeof(path), "%s-info.tsv", prefix);
    f = fopen(path, "a");
    if (f) {
      fprintf(f, "profile_us_per_1000\t%s\n", profile ? profile : "none");
      fclose(f);
    }
  }
  printf("%s %s checksum %016llx open %016llx ops %ld run %.2f s\n", impl, argv[2], (unsigned long long)checksum, (unsigned long long)checksum_open, total,
         (double)t_run / 1e9);
  return 0;
}
