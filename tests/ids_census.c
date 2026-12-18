#define _GNU_SOURCE
#include "Rts.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

enum {
  IC_SMALL_BLOCKS,
  IC_SMALL_FILLED,
  IC_SMALL_ARRAYS,
  IC_SMALL_ARRAY_BYTES,
  IC_SMALL_UNPARSED,
  IC_PINNED_LARGE,
  IC_PINNED_LARGE_BLOCKS,
  IC_LARGE_ARR_WORDS,
  IC_LARGE_ARR_WORDS_BLOCKS,
  IC_LARGE_OTHER,
  IC_LARGE_OTHER_BLOCKS,
  IC_GCS,
  IC_MAJOR_GCS,
  IC_GC_GEN,
  IC_LIVE_BYTES,
  IC_LARGE_OBJECTS_BYTES,
  IC_MEM_IN_USE_BYTES,
  IC_BLOCK_FRAGMENTATION_BYTES,
  IC_GENERATIONS,
  IC_NONMOVING,
  IC_STATS_COUNT
};

typedef struct {
  uint64_t *stats;
  FILE *out;
} BlockCensus;

static void write_head(FILE *out, StgArrBytes *a)
{
  uint8_t *b = (uint8_t *)a->payload;
  StgWord n = a->bytes < 16 ? a->bytes : 16;
  for (StgWord i = 0; i < n; i++) fprintf(out, "%02x", b[i]);
}

static void census_pinned_block(BlockCensus *c, bdescr *bd)
{
  StgPtr p = bd->start;
  StgPtr end = bd->free;
  uint64_t arrays = 0, array_bytes = 0;
  W_ first_w = 0;
  int parsed = 1;
  while (p < end) {
    if (*p == 0) {
      p++;
      continue;
    }
    if (((StgClosure *)p)->header.info != &stg_ARR_WORDS_info) {
      parsed = 0;
      break;
    }
    W_ size_w = sizeofW(StgArrBytes) + ROUNDUP_BYTES_TO_WDS(((StgArrBytes *)p)->bytes);
    if (arrays == 0) first_w = size_w;
    arrays++;
    array_bytes += size_w * sizeof(W_);
    p += size_w;
  }
  if (bd->blocks > 1 || (arrays == 1 && first_w >= LARGE_OBJECT_THRESHOLD / sizeof(W_))) {
    c->stats[IC_PINNED_LARGE]++;
    c->stats[IC_PINNED_LARGE_BLOCKS] += bd->blocks;
    if (c->out) {
      StgArrBytes *a = (StgArrBytes *)bd->start;
      fprintf(c->out, "L\t%lx\t%lu\t%lu\t", (unsigned long)(uintptr_t)bd->start, (unsigned long)bd->blocks, (unsigned long)(arrays == 1 ? a->bytes : 0));
      if (arrays == 1) write_head(c->out, a);
      fputc('\n', c->out);
    }
    return;
  }
  uint64_t filled = (uint64_t)(end - bd->start) * sizeof(W_);
  c->stats[IC_SMALL_BLOCKS]++;
  c->stats[IC_SMALL_FILLED] += filled;
  c->stats[IC_SMALL_ARRAYS] += arrays;
  c->stats[IC_SMALL_ARRAY_BYTES] += array_bytes;
  if (!parsed) c->stats[IC_SMALL_UNPARSED]++;
  if (!c->out) return;
  fprintf(c->out, "B\t%lx\t%lu\t%lu\t%d\n", (unsigned long)(uintptr_t)bd->start, (unsigned long)filled, (unsigned long)arrays, parsed);
  p = bd->start;
  while (p < end) {
    if (*p == 0) {
      p++;
      continue;
    }
    if (((StgClosure *)p)->header.info != &stg_ARR_WORDS_info) break;
    StgArrBytes *a = (StgArrBytes *)p;
    fprintf(c->out, "A\t%lx\t%lx\t%lu\t", (unsigned long)(uintptr_t)bd->start, (unsigned long)(uintptr_t)p, (unsigned long)a->bytes);
    write_head(c->out, a);
    fputc('\n', c->out);
    p += sizeofW(StgArrBytes) + ROUNDUP_BYTES_TO_WDS(a->bytes);
  }
}

static void census_large_object(BlockCensus *c, bdescr *bd)
{
  StgClosure *p = (StgClosure *)bd->start;
  if (get_itbl(p)->type == ARR_WORDS) {
    c->stats[IC_LARGE_ARR_WORDS]++;
    c->stats[IC_LARGE_ARR_WORDS_BLOCKS] += bd->blocks;
  } else {
    c->stats[IC_LARGE_OTHER]++;
    c->stats[IC_LARGE_OTHER_BLOCKS] += bd->blocks;
  }
}

static void census_list(void *user, bdescr *head)
{
  BlockCensus *c = user;
  for (bdescr *bd = head; bd != NULL && (bd->flags & BF_LARGE) && !(bd->flags & BF_COMPACT); bd = bd->link) {
    if (bd->flags & BF_PINNED) {
      census_pinned_block(c, bd);
    } else {
      census_large_object(c, bd);
    }
  }
}

HsInt ids_last_gc_major(void)
{
  RTSStats s;
  getRTSStats(&s);
  return s.gc.gen + 1 == RtsFlags.GcFlags.generations;
}

HsInt ids_block_census(const char *path, uint64_t *stats)
{
  BlockCensus c = {stats, NULL};
  for (int i = 0; i < IC_STATS_COUNT; i++) stats[i] = 0;
  if (path && path[0]) c.out = fopen(path, "w");
  RTSStats s;
  getRTSStats(&s);
  stats[IC_GCS] = s.gcs;
  stats[IC_MAJOR_GCS] = s.major_gcs;
  stats[IC_GC_GEN] = s.gc.gen;
  stats[IC_LIVE_BYTES] = s.gc.live_bytes;
  stats[IC_LARGE_OBJECTS_BYTES] = s.gc.large_objects_bytes;
  stats[IC_MEM_IN_USE_BYTES] = s.gc.mem_in_use_bytes;
  stats[IC_BLOCK_FRAGMENTATION_BYTES] = s.gc.block_fragmentation_bytes;
  stats[IC_GENERATIONS] = RtsFlags.GcFlags.generations;
  stats[IC_NONMOVING] = RtsFlags.GcFlags.useNonmoving;
  listAllBlocks(census_list, &c);
  if (c.out) fclose(c.out);
  return IC_STATS_COUNT;
}

enum {
  IR_CLOSURES,
  IR_PINNED_ARRAYS,
  IR_PINNED_BYTES,
  IR_UNPINNED_ARRAYS,
  IR_UNPINNED_BYTES,
  IR_LABELS,
  IR_PAP_AP,
  IR_SKIPPED,
  IR_WEAK,
  IR_TSO_STACK,
  IR_STATS_COUNT
};

typedef struct {
  uint32_t parent;
  uint32_t field;
  uint32_t depth;
  const char *desc;
} Label;

typedef struct {
  StgClosure *c;
  uint32_t label;
} Entry;

typedef struct {
  uintptr_t *keys;
  size_t cap;
  size_t n;
} AddrSet;

typedef struct {
  AddrSet visited;
  Entry *queue;
  size_t qcap, head, tail;
  Label *labels;
  size_t lcap, nlabels;
  uint32_t *ltab;
  size_t ltcap;
  const char **tdesc;
  uint8_t *tflag;
  size_t tcap, tn;
  FILE *arrays;
  uint64_t *stats;
  StgClosure *self_tso;
} Walk;

static const char FUN_MARK[] = "<fun>";
static const char THUNK_MARK[] = "<thunk>";
static const char PAP_MARK[] = "<pap>";
static const char STACK_MARK[] = "<stack>";
static const char THREAD_MARK[] = "<thread>";

static void *xmap(size_t n)
{
  void *p = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (p == MAP_FAILED) abort();
  return p;
}

static void *xremap(void *p, size_t old_n, size_t new_n)
{
  void *q = mremap(p, old_n, new_n, MREMAP_MAYMOVE);
  if (q == MAP_FAILED) abort();
  return q;
}

static size_t hash_word(uintptr_t k)
{
  return (size_t)((k >> 3) * 0x9E3779B97F4A7C15ULL);
}

static int addrset_insert(AddrSet *s, uintptr_t k);

static void addrset_grow(AddrSet *s)
{
  AddrSet t = {xmap(s->cap * 2 * sizeof(uintptr_t)), s->cap * 2, 0};
  for (size_t i = 0; i < s->cap; i++)
    if (s->keys[i]) addrset_insert(&t, s->keys[i]);
  munmap(s->keys, s->cap * sizeof(uintptr_t));
  *s = t;
}

static int addrset_insert(AddrSet *s, uintptr_t k)
{
  if ((s->n + 1) * 2 > s->cap) addrset_grow(s);
  size_t mask = s->cap - 1;
  size_t i = hash_word(k) & mask;
  while (s->keys[i]) {
    if (s->keys[i] == k) return 0;
    i = (i + 1) & mask;
  }
  s->keys[i] = k;
  s->n++;
  return 1;
}

static int is_transparent_desc(const char *desc)
{
  static const char *pkgs[] = {"ghc-prim", "base", "ghc-internal", "ghc-bignum", "containers", "unordered-containers", "bytestring", "text", "stm", "array", "primitive", "vector", "time", "transformers", "async", "hashable", "aeson", NULL};
  const char *colon = strchr(desc, ':');
  if (!colon) return 1;
  size_t len = (size_t)(colon - desc);
  for (int i = 0; pkgs[i]; i++) {
    size_t pl = strlen(pkgs[i]);
    if (len >= pl && strncmp(desc, pkgs[i], pl) == 0 && (len == pl || desc[pl] == '-')) return 1;
  }
  return 0;
}

static int transparent(Walk *w, const char *desc)
{
  if ((w->tn + 1) * 2 > w->tcap) {
    size_t ncap = w->tcap * 2;
    const char **nd = xmap(ncap * sizeof(char *));
    uint8_t *nf = xmap(ncap);
    for (size_t i = 0; i < w->tcap; i++) {
      if (!w->tdesc[i]) continue;
      size_t j = hash_word((uintptr_t)w->tdesc[i]) & (ncap - 1);
      while (nd[j]) j = (j + 1) & (ncap - 1);
      nd[j] = w->tdesc[i];
      nf[j] = w->tflag[i];
    }
    munmap(w->tdesc, w->tcap * sizeof(char *));
    munmap(w->tflag, w->tcap);
    w->tdesc = nd;
    w->tflag = nf;
    w->tcap = ncap;
  }
  size_t mask = w->tcap - 1;
  size_t i = hash_word((uintptr_t)desc) & mask;
  while (w->tdesc[i]) {
    if (w->tdesc[i] == desc) return w->tflag[i];
    i = (i + 1) & mask;
  }
  w->tdesc[i] = desc;
  w->tflag[i] = (uint8_t)is_transparent_desc(desc);
  w->tn++;
  return w->tflag[i];
}

static size_t label_hash(uint32_t parent, uint32_t field, const char *desc)
{
  return hash_word((uintptr_t)desc) ^ ((size_t)parent * 0x100000001B3ULL) ^ ((size_t)field * 0x27D4EB2FULL);
}

static uint32_t label_extend(Walk *w, uint32_t parent, uint32_t field, const char *desc)
{
  if (w->labels[parent].depth >= 16) return parent;
  if ((desc == FUN_MARK || desc == THUNK_MARK || desc == PAP_MARK || desc == STACK_MARK) && w->labels[parent].desc == desc) return parent;
  if ((w->nlabels + 1) * 2 > w->ltcap) {
    size_t ncap = w->ltcap * 2;
    uint32_t *nt = xmap(ncap * sizeof(uint32_t));
    for (size_t id = 1; id < w->nlabels; id++) {
      Label *l = &w->labels[id];
      size_t j = label_hash(l->parent, l->field, l->desc) & (ncap - 1);
      while (nt[j]) j = (j + 1) & (ncap - 1);
      nt[j] = (uint32_t)id;
    }
    munmap(w->ltab, w->ltcap * sizeof(uint32_t));
    w->ltab = nt;
    w->ltcap = ncap;
  }
  size_t mask = w->ltcap - 1;
  size_t i = label_hash(parent, field, desc) & mask;
  while (w->ltab[i]) {
    Label *l = &w->labels[w->ltab[i]];
    if (l->parent == parent && l->field == field && l->desc == desc) return w->ltab[i];
    i = (i + 1) & mask;
  }
  if (w->nlabels == w->lcap) {
    w->labels = xremap(w->labels, w->lcap * sizeof(Label), w->lcap * 2 * sizeof(Label));
    w->lcap *= 2;
  }
  uint32_t id = (uint32_t)w->nlabels++;
  w->labels[id] = (Label){parent, field, w->labels[parent].depth + 1, desc};
  w->ltab[i] = id;
  return id;
}

static void push(Walk *w, StgClosure *p, uint32_t label)
{
  if (p == NULL) return;
  p = UNTAG_CLOSURE(p);
  if (!addrset_insert(&w->visited, (uintptr_t)p)) return;
  if (w->tail == w->qcap) {
    w->queue = xremap(w->queue, w->qcap * sizeof(Entry), w->qcap * 2 * sizeof(Entry));
    w->qcap *= 2;
  }
  w->queue[w->tail++] = (Entry){p, label};
}

static const char *thread_desc(StgTSO *tso)
{
  if (tso->label == NULL) return THREAD_MARK;
  StgArrBytes *a = tso->label;
  char *s = malloc(a->bytes + 10);
  memcpy(s, "<thread:", 8);
  memcpy(s + 8, a->payload, a->bytes);
  s[8 + a->bytes] = '>';
  s[9 + a->bytes] = 0;
  for (StgWord i = 8; i < 8 + a->bytes; i++)
    if (s[i] == '\t' || s[i] == '\n') s[i] = ' ';
  return s;
}

static void walk_large_bitmap(Walk *w, StgClosure **p, StgLargeBitmap *lb, StgWord size, uint32_t l)
{
  for (StgWord i = 0; i < size; i++) {
    StgWord bits = lb->bitmap[i / (8 * sizeof(W_))];
    if (((bits >> (i % (8 * sizeof(W_)))) & 1) == 0) push(w, p[i], l);
  }
}

static void walk_args(Walk *w, StgClosure *fun, StgClosure **payload, StgWord size, uint32_t l)
{
  const StgFunInfoTable *fun_info = get_fun_itbl(UNTAG_CLOSURE(fun));
  StgWord bitmap;
  switch (fun_info->f.fun_type) {
  case ARG_GEN:
    bitmap = BITMAP_BITS(fun_info->f.b.bitmap);
    break;
  case ARG_GEN_BIG:
    walk_large_bitmap(w, payload, GET_FUN_LARGE_BITMAP(fun_info), size, l);
    return;
  case ARG_BCO:
    w->stats[IR_SKIPPED]++;
    return;
  default:
    bitmap = BITMAP_BITS(stg_arg_bitmaps[fun_info->f.fun_type]);
    break;
  }
  for (StgWord i = 0; i < size; i++, bitmap >>= 1)
    if ((bitmap & 1) == 0) push(w, payload[i], l);
}

static void walk_stack(Walk *w, StgPtr p, StgPtr end, uint32_t label)
{
  uint32_t l = label_extend(w, label, 0, STACK_MARK);
  while (p < end) {
    const StgRetInfoTable *info = get_ret_itbl((StgClosure *)p);
    switch (info->i.type) {
    case UPDATE_FRAME:
      push(w, ((StgUpdateFrame *)p)->updatee, l);
      p += sizeofW(StgUpdateFrame);
      continue;
    case CATCH_STM_FRAME:
    case CATCH_RETRY_FRAME:
    case ATOMICALLY_FRAME:
    case UNDERFLOW_FRAME:
    case STOP_FRAME:
    case CATCH_FRAME:
    case RET_SMALL:
    case ANN_FRAME: {
      StgWord bitmap = BITMAP_BITS(info->i.layout.bitmap);
      StgWord size = BITMAP_SIZE(info->i.layout.bitmap);
      p++;
      for (StgWord i = 0; i < size; i++, p++, bitmap >>= 1)
        if ((bitmap & 1) == 0) push(w, *(StgClosure **)p, l);
      continue;
    }
    case RET_BIG: {
      StgLargeBitmap *lb = GET_LARGE_BITMAP(&info->i);
      StgWord size = lb->size;
      p++;
      walk_large_bitmap(w, (StgClosure **)p, lb, size, l);
      p += size;
      continue;
    }
    case RET_FUN: {
      StgRetFun *f = (StgRetFun *)p;
      push(w, f->fun, l);
      walk_args(w, f->fun, f->payload, f->size, l);
      w->stats[IR_PAP_AP]++;
      p = (StgPtr)f->payload + f->size;
      continue;
    }
    default:
      w->stats[IR_SKIPPED]++;
      return;
    }
  }
}

static void visit(Walk *w, StgClosure *c, uint32_t label)
{
  const StgInfoTable *info = get_itbl(c);
  w->stats[IR_CLOSURES]++;
  switch (info->type) {
  case CONSTR:
  case CONSTR_1_0:
  case CONSTR_0_1:
  case CONSTR_2_0:
  case CONSTR_1_1:
  case CONSTR_0_2:
  case CONSTR_NOCAF: {
    const char *desc = GET_CON_DESC(get_con_itbl(c));
    int meaningful = !transparent(w, desc);
    for (uint32_t i = 0; i < info->layout.payload.ptrs; i++)
      push(w, c->payload[i], meaningful ? label_extend(w, label, i, desc) : label);
    break;
  }
  case FUN:
  case FUN_1_0:
  case FUN_0_1:
  case FUN_2_0:
  case FUN_1_1:
  case FUN_0_2: {
    uint32_t l = label_extend(w, label, 0, FUN_MARK);
    for (uint32_t i = 0; i < info->layout.payload.ptrs; i++) push(w, c->payload[i], l);
    break;
  }
  case THUNK:
  case THUNK_1_0:
  case THUNK_0_1:
  case THUNK_2_0:
  case THUNK_1_1:
  case THUNK_0_2: {
    uint32_t l = label_extend(w, label, 0, THUNK_MARK);
    StgThunk *t = (StgThunk *)c;
    for (uint32_t i = 0; i < info->layout.payload.ptrs; i++) push(w, t->payload[i], l);
    break;
  }
  case THUNK_SELECTOR:
    push(w, ((StgSelector *)c)->selectee, label);
    break;
  case IND:
  case IND_STATIC:
  case BLACKHOLE:
    push(w, ((StgInd *)c)->indirectee, label);
    break;
  case MUT_VAR_CLEAN:
  case MUT_VAR_DIRTY:
    push(w, ((StgMutVar *)c)->var, label);
    break;
  case TVAR:
    push(w, ((StgTVar *)c)->current_value, label);
    break;
  case MVAR_CLEAN:
  case MVAR_DIRTY:
    push(w, ((StgMVar *)c)->value, label);
    break;
  case MUT_ARR_PTRS_CLEAN:
  case MUT_ARR_PTRS_DIRTY:
  case MUT_ARR_PTRS_FROZEN_DIRTY:
  case MUT_ARR_PTRS_FROZEN_CLEAN: {
    StgMutArrPtrs *a = (StgMutArrPtrs *)c;
    for (StgWord i = 0; i < a->ptrs; i++) push(w, a->payload[i], label);
    break;
  }
  case SMALL_MUT_ARR_PTRS_CLEAN:
  case SMALL_MUT_ARR_PTRS_DIRTY:
  case SMALL_MUT_ARR_PTRS_FROZEN_DIRTY:
  case SMALL_MUT_ARR_PTRS_FROZEN_CLEAN: {
    StgSmallMutArrPtrs *a = (StgSmallMutArrPtrs *)c;
    for (StgWord i = 0; i < a->ptrs; i++) push(w, a->payload[i], label);
    break;
  }
  case ARR_WORDS: {
    StgArrBytes *a = (StgArrBytes *)c;
    bdescr *bd = Bdescr((StgPtr)c);
    if (bd->flags & BF_PINNED) {
      W_ size_w = sizeofW(StgArrBytes) + ROUNDUP_BYTES_TO_WDS(a->bytes);
      int large = size_w >= LARGE_OBJECT_THRESHOLD / sizeof(W_);
      w->stats[IR_PINNED_ARRAYS]++;
      w->stats[IR_PINNED_BYTES] += a->bytes;
      fprintf(w->arrays, "%lx\t%u\t%lu\t%lx\t%d\n", (unsigned long)(uintptr_t)c, label, (unsigned long)a->bytes, (unsigned long)(uintptr_t)bd->start, large);
    } else {
      w->stats[IR_UNPINNED_ARRAYS]++;
      w->stats[IR_UNPINNED_BYTES] += a->bytes;
    }
    break;
  }
  case PAP: {
    StgPAP *pap = (StgPAP *)c;
    uint32_t l = label_extend(w, label, 0, PAP_MARK);
    w->stats[IR_PAP_AP]++;
    push(w, pap->fun, l);
    walk_args(w, pap->fun, pap->payload, pap->n_args, l);
    break;
  }
  case AP: {
    StgAP *ap = (StgAP *)c;
    uint32_t l = label_extend(w, label, 0, PAP_MARK);
    w->stats[IR_PAP_AP]++;
    push(w, ap->fun, l);
    walk_args(w, ap->fun, ap->payload, ap->n_args, l);
    break;
  }
  case WEAK:
    w->stats[IR_WEAK]++;
    break;
  case TSO: {
    StgTSO *tso = (StgTSO *)c;
    w->stats[IR_TSO_STACK]++;
    if (c != w->self_tso) push(w, (StgClosure *)tso->stackobj, label_extend(w, label, 0, thread_desc(tso)));
    break;
  }
  case STACK: {
    StgStack *s = (StgStack *)c;
    walk_stack(w, s->sp, s->stack + s->stack_size, label);
    break;
  }
  default:
    w->stats[IR_SKIPPED]++;
    break;
  }
}

static void drain(Walk *w)
{
  while (w->head < w->tail) {
    Entry e = w->queue[w->head++];
    visit(w, e.c, e.label);
  }
}

HsInt ids_reach(HsStablePtr root, HsStablePtr threads, HsStablePtr self, const char *labels_path, const char *arrays_path, uint64_t *stats)
{
  for (int i = 0; i < IR_STATS_COUNT; i++) stats[i] = 0;
  Walk w;
  memset(&w, 0, sizeof(w));
  w.stats = stats;
  w.self_tso = UNTAG_CLOSURE(UNTAG_CLOSURE((StgClosure *)deRefStablePtr((StgStablePtr)self))->payload[0]);
  w.visited = (AddrSet){xmap((1 << 22) * sizeof(uintptr_t)), 1 << 22, 0};
  w.qcap = 1 << 20;
  w.queue = xmap(w.qcap * sizeof(Entry));
  w.lcap = 1 << 12;
  w.labels = xmap(w.lcap * sizeof(Label));
  w.ltcap = 1 << 13;
  w.ltab = xmap(w.ltcap * sizeof(uint32_t));
  w.tcap = 1 << 12;
  w.tdesc = xmap(w.tcap * sizeof(char *));
  w.tflag = xmap(w.tcap);
  w.labels[0] = (Label){0, 0, 0, "<root>"};
  w.nlabels = 1;
  w.arrays = fopen(arrays_path, "w");
  push(&w, (StgClosure *)deRefStablePtr((StgStablePtr)root), 0);
  drain(&w);
  push(&w, (StgClosure *)deRefStablePtr((StgStablePtr)threads), 0);
  drain(&w);
  fclose(w.arrays);
  FILE *lf = fopen(labels_path, "w");
  for (size_t id = 0; id < w.nlabels; id++)
    fprintf(lf, "%lu\t%u\t%u\t%s\n", (unsigned long)id, w.labels[id].parent, w.labels[id].field, w.labels[id].desc);
  fclose(lf);
  stats[IR_LABELS] = w.nlabels;
  munmap(w.visited.keys, w.visited.cap * sizeof(uintptr_t));
  munmap(w.queue, w.qcap * sizeof(Entry));
  munmap(w.labels, w.lcap * sizeof(Label));
  munmap(w.ltab, w.ltcap * sizeof(uint32_t));
  munmap(w.tdesc, w.tcap * sizeof(char *));
  munmap(w.tflag, w.tcap);
  return IR_STATS_COUNT;
}
