#include <pthread.h>
#include <sched.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#ifdef __ANDROID__
#include <sys/eventfd.h>
#endif

#define SB_CHUNK CHAT_MODEL_CHUNK_SIZE
#define SB_CLASSES 12
#define SB_NO_CHUNK UINT32_MAX
#define SB_INDICATOR 1
#define SB_BULK 2000
#define SB_BULK_N 1000
#define SB_IDS 4096
#define SB_MAX_IDS 2048

typedef struct {
  uint32_t type;
  uint32_t used;
  int64_t id;
} chat_model_key;

typedef struct {
  int64_t id;
  uint32_t chunk;
  uint32_t off;
  uint32_t size;
  uint32_t used;
} chat_model_entry;

typedef struct {
  uint32_t chunk;
  uint32_t off;
  uint32_t mask;
  uint32_t count;
} chat_model_table;

typedef struct {
  uint32_t typeCount;
  uint32_t pad[3];
  chat_model_table tables[];
} chat_model_directory;

static int64_t sb_now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static void sb_sleep_us(uint32_t us) {
  struct timespec t = {us / 1000000, (long)(us % 1000000) * 1000};
  nanosleep(&t, NULL);
}

static uint32_t sb_class_of(uint32_t size) {
  uint32_t k = 0;
  while ((16u << k) < size) k++;
  return k;
}

static uint32_t sb_slot_of(int64_t id, uint32_t mask) {
  return (uint32_t)(((uint64_t)id * 0x9E3779B97F4A7C15ull) >> 32) & mask;
}

typedef struct { int64_t *v; int64_t n, cap; } sb_samples;

static void sb_samples_reset(sb_samples *s, int64_t cap) {
  if (s->cap < cap) {
    free(s->v);
    s->v = malloc(sizeof(int64_t) * (size_t)cap);
    if (s->v == NULL) abort();
    s->cap = cap;
  }
  s->n = 0;
}

static void sb_add(sb_samples *s, int64_t x) {
  if (s->n < s->cap) s->v[s->n++] = x;
}

static int sb_cmp(const void *a, const void *b) {
  int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
  return (x > y) - (x < y);
}

static void sb_quantiles(sb_samples *s, int64_t *out) {
  int64_t n = s->n;
  qsort(s->v, (size_t)n, sizeof(int64_t), sb_cmp);
  out[0] = n;
  out[1] = n ? s->v[n / 2] : 0;
  out[2] = n ? s->v[n * 95 / 100] : 0;
  out[3] = n ? s->v[n * 99 / 100] : 0;
  out[4] = n ? s->v[n - 1] : 0;
}

static int sb_wake_pending;
static int32_t sb_signals;
static int sb_efd = -1;
static pthread_mutex_t sb_wmu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t sb_wcv = PTHREAD_COND_INITIALIZER;
static int64_t sb_wseq;

static void sb_signal(void) {
  if (__atomic_exchange_n(&sb_wake_pending, 1, __ATOMIC_ACQ_REL)) return;
  __atomic_add_fetch(&sb_signals, 1, __ATOMIC_RELAXED);
#ifdef __ANDROID__
  int fd = __atomic_load_n(&sb_efd, __ATOMIC_ACQUIRE);
  if (fd >= 0) eventfd_write(fd, 1);
#else
  pthread_mutex_lock(&sb_wmu);
  sb_wseq++;
  pthread_cond_broadcast(&sb_wcv);
  pthread_mutex_unlock(&sb_wmu);
#endif
}

static uint8_t sb_observed_a[SB_IDS];
static sb_samples sb_read_ns, sb_lat_ns, sb_w1_ns, sb_w2_ns;
static int64_t sb_passes, sb_reads, sb_coalesced, sb_last_counter, sb_refused;

static void sb_on_value(int64_t id, const uint8_t *buf, int64_t now) {
  if (id != SB_INDICATOR) return;
  int64_t v[4];
  memcpy(v, buf, sizeof v);
  if (v[1] == sb_last_counter) return;
  if (sb_last_counter > 0 && v[1] > sb_last_counter + 1) sb_coalesced += v[1] - sb_last_counter - 1;
  sb_last_counter = v[1];
  sb_add(&sb_lat_ns, now - v[2]);
}

typedef struct { uint8_t *base; uint32_t size; uint32_t id; } sa_chunk;
typedef struct { uint32_t chunk; uint32_t off; } sa_loc;

typedef struct {
  sa_chunk *chunks;
  uint32_t nchunks, capchunks;
  sa_loc free[SB_CLASSES];
  uint32_t bumpChunk, bumpOff;
} sa_version;

typedef struct { chat_model_key *keys; uint32_t count, cap; } sa_keyset;

typedef struct {
  pthread_mutex_t lock;
  sa_version v[2];
  uint32_t front;
  bool exchanged;
  sa_keyset changed, copy;
  chat_model_key *notified;
  uint32_t notifiedCount, notifiedCap;
  bool observedPending;
  bool swapRequested;
  uint32_t nextChunkId;
} sa_store;

static uint8_t *sa_at(sa_version *v, sa_loc l) { return v->chunks[l.chunk].base + l.off; }

static bool sa_same_capacity(uint32_t a, uint32_t b) {
  return a > SB_CHUNK / 2 || b > SB_CHUNK / 2 ? a == b : sb_class_of(a) == sb_class_of(b);
}

static uint32_t sa_new_chunk(sa_store *S, sa_version *v, uint32_t size) {
  uint32_t n = 0;
  while (n < v->nchunks && v->chunks[n].id != 0) n++;
  if (n == v->nchunks) {
    if (v->nchunks == v->capchunks) {
      v->capchunks = v->capchunks ? 2 * v->capchunks : 8;
      v->chunks = realloc(v->chunks, v->capchunks * sizeof(sa_chunk));
      if (v->chunks == NULL) abort();
    }
    v->nchunks++;
  }
  uint8_t *base = calloc(1, size);
  if (base == NULL) abort();
  v->chunks[n] = (sa_chunk){base, size, ++S->nextChunkId};
  return n;
}

static sa_loc sa_alloc_block(sa_store *S, sa_version *v, uint32_t size) {
  if (size > SB_CHUNK / 2) return (sa_loc){sa_new_chunk(S, v, size), 0};
  uint32_t k = sb_class_of(size), cap = 16u << k;
  sa_loc l = v->free[k];
  if (l.chunk != SB_NO_CHUNK) {
    memcpy(&v->free[k], sa_at(v, l), sizeof(sa_loc));
    memset(sa_at(v, l), 0, cap);
    return l;
  }
  if (v->bumpChunk == SB_NO_CHUNK || v->bumpOff + cap > SB_CHUNK) {
    v->bumpChunk = sa_new_chunk(S, v, SB_CHUNK);
    v->bumpOff = 0;
  }
  l = (sa_loc){v->bumpChunk, v->bumpOff};
  v->bumpOff += cap;
  return l;
}

static void sa_free_block(sa_version *v, sa_loc l, uint32_t size) {
  if (size > SB_CHUNK / 2) {
    free(v->chunks[l.chunk].base);
    v->chunks[l.chunk] = (sa_chunk){NULL, 0, 0};
    return;
  }
  uint32_t k = sb_class_of(size);
  memcpy(sa_at(v, l), &v->free[k], sizeof(sa_loc));
  v->free[k] = l;
}

static chat_model_table *sa_table_of(sa_version *v, uint32_t type) {
  return &((chat_model_directory *)sa_at(v, (sa_loc){0, 0}))->tables[type];
}

static chat_model_entry *sa_entries_of(sa_version *v, chat_model_table *t) {
  return (chat_model_entry *)sa_at(v, (sa_loc){t->chunk, t->off});
}

static chat_model_entry *sa_index_find(sa_version *v, uint32_t type, int64_t id) {
  chat_model_table *t = sa_table_of(v, type);
  chat_model_entry *es = sa_entries_of(v, t);
  for (uint32_t s = sb_slot_of(id, t->mask);; s = (s + 1) & t->mask) {
    if (!es[s].used) return NULL;
    if (es[s].id == id) return &es[s];
  }
}

static void sa_index_grow(sa_store *S, sa_version *v, uint32_t type) {
  chat_model_table *t = sa_table_of(v, type);
  uint32_t cap = 2 * (t->mask + 1);
  sa_loc nl = sa_alloc_block(S, v, cap * sizeof(chat_model_entry));
  chat_model_entry *old = sa_entries_of(v, t), *es = (chat_model_entry *)sa_at(v, nl);
  for (uint32_t i = 0; i <= t->mask; i++) {
    if (!old[i].used) continue;
    uint32_t s = sb_slot_of(old[i].id, cap - 1);
    while (es[s].used) s = (s + 1) & (cap - 1);
    es[s] = old[i];
  }
  sa_free_block(v, (sa_loc){t->chunk, t->off}, (t->mask + 1) * sizeof(chat_model_entry));
  *t = (chat_model_table){nl.chunk, nl.off, cap - 1, t->count};
}

static void sa_index_put(sa_store *S, sa_version *v, uint32_t type, int64_t id, sa_loc l, uint32_t size) {
  if (2 * (sa_table_of(v, type)->count + 1) > sa_table_of(v, type)->mask + 1) sa_index_grow(S, v, type);
  chat_model_table *t = sa_table_of(v, type);
  chat_model_entry *es = sa_entries_of(v, t);
  uint32_t s = sb_slot_of(id, t->mask);
  while (es[s].used) s = (s + 1) & t->mask;
  es[s] = (chat_model_entry){id, l.chunk, l.off, size, 1};
  t->count++;
}

static void sa_index_del(sa_version *v, uint32_t type, chat_model_entry *e) {
  chat_model_table *t = sa_table_of(v, type);
  chat_model_entry *es = sa_entries_of(v, t);
  uint32_t hole = (uint32_t)(e - es);
  for (uint32_t j = (hole + 1) & t->mask; es[j].used; j = (j + 1) & t->mask) {
    uint32_t home = sb_slot_of(es[j].id, t->mask);
    if (((j - home) & t->mask) >= ((j - hole) & t->mask)) {
      es[hole] = es[j];
      hole = j;
    }
  }
  es[hole] = (chat_model_entry){0};
  t->count--;
}

static bool sa_put(sa_store *S, sa_version *v, uint32_t type, int64_t id, const uint8_t *bytes, uint32_t size) {
  chat_model_entry *e = sa_index_find(v, type, id);
  if (e != NULL && e->size == size && memcmp(sa_at(v, (sa_loc){e->chunk, e->off}), bytes, size) == 0) return false;
  if (e != NULL && sa_same_capacity(e->size, size)) {
    memcpy(sa_at(v, (sa_loc){e->chunk, e->off}), bytes, size);
    e->size = size;
    return true;
  }
  sa_loc l = sa_alloc_block(S, v, size);
  memcpy(sa_at(v, l), bytes, size);
  if (e == NULL) {
    sa_index_put(S, v, type, id, l, size);
  } else {
    sa_free_block(v, (sa_loc){e->chunk, e->off}, e->size);
    *e = (chat_model_entry){id, l.chunk, l.off, size, 1};
  }
  return true;
}

static bool sa_del(sa_version *v, uint32_t type, int64_t id) {
  chat_model_entry *e = sa_index_find(v, type, id);
  if (e == NULL) return false;
  sa_free_block(v, (sa_loc){e->chunk, e->off}, e->size);
  sa_index_del(v, type, e);
  return true;
}

static void sa_create_version(sa_store *S, sa_version *v, uint32_t typeCount) {
  *v = (sa_version){0};
  for (int k = 0; k < SB_CLASSES; k++) v->free[k] = (sa_loc){SB_NO_CHUNK, 0};
  v->bumpChunk = SB_NO_CHUNK;
  sa_loc d = sa_alloc_block(S, v, sizeof(chat_model_directory) + typeCount * sizeof(chat_model_table));
  ((chat_model_directory *)sa_at(v, d))->typeCount = typeCount;
  for (uint32_t t = 0; t < typeCount; t++) {
    sa_loc l = sa_alloc_block(S, v, 16 * sizeof(chat_model_entry));
    *sa_table_of(v, t) = (chat_model_table){l.chunk, l.off, 15, 0};
  }
}

static void sa_keys_add(sa_keyset *s, chat_model_key k) {
  if (2 * (s->count + 1) > s->cap) {
    uint32_t cap = s->cap ? 2 * s->cap : 16;
    sa_keyset n = {calloc(cap, sizeof(chat_model_key)), 0, cap};
    if (n.keys == NULL) abort();
    for (uint32_t i = 0; i < s->cap; i++)
      if (s->keys[i].used) sa_keys_add(&n, s->keys[i]);
    free(s->keys);
    *s = n;
  }
  for (uint32_t i = sb_slot_of(k.id ^ k.type, s->cap - 1);; i = (i + 1) & (s->cap - 1)) {
    if (!s->keys[i].used) {
      s->keys[i] = (chat_model_key){k.type, 1, k.id};
      s->count++;
      return;
    }
    if (s->keys[i].type == k.type && s->keys[i].id == k.id) return;
  }
}

static void sa_keys_clear(sa_keyset *s) {
  if (s->keys != NULL) memset(s->keys, 0, s->cap * sizeof(chat_model_key));
  s->count = 0;
}

static void sa_notified_add(sa_store *S, chat_model_key k) {
  if (S->notifiedCount == S->notifiedCap) {
    S->notifiedCap = S->notifiedCap ? 2 * S->notifiedCap : 16;
    S->notified = realloc(S->notified, S->notifiedCap * sizeof(chat_model_key));
    if (S->notified == NULL) abort();
  }
  S->notified[S->notifiedCount++] = k;
}

static bool sa_observed(int64_t id) {
  return id >= 0 && id < SB_IDS && __atomic_load_n(&sb_observed_a[id], __ATOMIC_RELAXED);
}

static void sa_apply(sa_store *S, const chat_model_write *writes, uint32_t count, const uint8_t *blocks) {
  for (int i = 0; i < 16 && __atomic_load_n(&S->swapRequested, __ATOMIC_ACQUIRE); i++) sb_sleep_us(1000);
  __atomic_store_n(&S->swapRequested, false, __ATOMIC_RELEASE);
  pthread_mutex_lock(&S->lock);
  sa_version *front = &S->v[S->front], *back = &S->v[1 - S->front];
  if (S->exchanged) {
    for (uint32_t i = 0; i < S->copy.cap; i++) {
      chat_model_key k = S->copy.keys[i];
      if (!k.used) continue;
      chat_model_entry *e = sa_index_find(front, k.type, k.id);
      if (e != NULL) sa_put(S, back, k.type, k.id, sa_at(front, (sa_loc){e->chunk, e->off}), e->size);
      else sa_del(back, k.type, k.id);
    }
    sa_keys_clear(&S->copy);
    S->exchanged = false;
  }
  for (uint32_t i = 0; i < count; i++) {
    const chat_model_write *w = &writes[i];
    bool written = w->op == CHAT_MODEL_PUT ? sa_put(S, back, w->type, w->id, blocks + w->off, w->size) : sa_del(back, w->type, w->id);
    if (!written) continue;
    sa_keys_add(&S->changed, (chat_model_key){w->type, 1, w->id});
    if (sa_observed(w->id)) S->observedPending = true;
  }
  bool pending = S->observedPending;
  pthread_mutex_unlock(&S->lock);
  if (pending) sb_signal();
}

static int sa_swap(sa_store *S) {
  if (pthread_mutex_trylock(&S->lock) != 0) {
    __atomic_store_n(&S->swapRequested, true, __ATOMIC_RELEASE);
    return -1;
  }
  int r = 0;
  if (S->changed.count > 0) {
    S->front = 1 - S->front;
    S->notifiedCount = 0;
    for (uint32_t i = 0; i < S->changed.cap; i++) {
      chat_model_key k = S->changed.keys[i];
      if (!k.used) continue;
      sa_keys_add(&S->copy, k);
      if (sa_observed(k.id)) sa_notified_add(S, k);
    }
    sa_keys_clear(&S->changed);
    S->exchanged = true;
    S->observedPending = false;
    r = 1;
  }
  __atomic_store_n(&S->swapRequested, false, __ATOMIC_RELEASE);
  pthread_mutex_unlock(&S->lock);
  return r;
}

static int sa_pass(sa_store *S, int32_t *ids, int max) {
  int r = sa_swap(S);
  if (r <= 0) return r;
  sa_version *v = &S->v[S->front];
  uint8_t buf[64];
  int n = 0;
  for (uint32_t i = 0; i < S->notifiedCount; i++) {
    chat_model_key k = S->notified[i];
    int64_t t0 = sb_now();
    chat_model_entry *e = sa_index_find(v, k.type, k.id);
    if (e == NULL) continue;
    memcpy(buf, sa_at(v, (sa_loc){e->chunk, e->off}), e->size < 64 ? e->size : 64);
    int64_t t1 = sb_now();
    sb_add(&sb_read_ns, t1 - t0);
    sb_reads++;
    sb_on_value(k.id, buf, t1);
    if (n < max) ids[n++] = (int32_t)k.id;
  }
  return n;
}

static sa_store *sa_create(void) {
  sa_store *S = calloc(1, sizeof(sa_store));
  if (S == NULL) abort();
  pthread_mutex_init(&S->lock, NULL);
  sa_create_version(S, &S->v[0], 1);
  sa_create_version(S, &S->v[1], 1);
  return S;
}

static int64_t sa_reserved(sa_store *S) {
  int64_t m = sizeof(sa_store);
  for (int i = 0; i < 2; i++) {
    sa_version *v = &S->v[i];
    for (uint32_t n = 0; n < v->nchunks; n++) m += v->chunks[n].size;
    m += (int64_t)v->capchunks * sizeof(sa_chunk);
  }
  m += ((int64_t)S->changed.cap + S->copy.cap + S->notifiedCap) * sizeof(chat_model_key);
  return m;
}

static int64_t sa_slot(uint32_t size) {
  return size > SB_CHUNK / 2 ? size : 16u << sb_class_of(size);
}

static int64_t sa_live(sa_store *S) {
  int64_t m = ((int64_t)S->changed.cap + S->copy.cap + S->notifiedCap) * sizeof(chat_model_key);
  for (int i = 0; i < 2; i++) {
    sa_version *v = &S->v[i];
    chat_model_table *t = sa_table_of(v, 0);
    chat_model_entry *es = sa_entries_of(v, t);
    m += sa_slot(sizeof(chat_model_directory) + sizeof(chat_model_table)) + sa_slot((t->mask + 1) * sizeof(chat_model_entry));
    for (uint32_t s = 0; s <= t->mask; s++)
      if (es[s].used) m += sa_slot(es[s].size);
  }
  return m;
}

#define PB_WRITING 1u
#define PB_WANT_READ 2u
#define PB_CLASSES 256
#define PB_HEADER 8
#define PB_RETIRED_CAP 16384
#define PB_BATCH 1024

typedef struct {
  uint8_t *value;
  uint32_t gen;
  uint32_t slot;
  int64_t id;
  uint8_t observed;
} pb_cell;

typedef struct { uint8_t *block; uint32_t epoch; } pb_retired;

typedef struct {
  uint8_t **chunks;
  uint32_t nchunks, capchunks, bumpOff;
  uint8_t *free[PB_CLASSES];
  pb_cell *cells;
  uint32_t ncells, capcells;
  pb_cell **index;
  uint32_t indexMask;
  uint64_t *bits, *summary, *observedMask;
  uint32_t nwords, nsummary;
  pb_retired *retired;
  uint32_t nretired, peakRetired;
  uint8_t *fresh[PB_BATCH], *old[PB_BATCH];
  pb_cell *targets[PB_BATCH];
  bool skipped;
  int64_t skips;
  uint8_t pad0[64];
  uint32_t state;
  uint8_t pad1[64];
  uint32_t visit;
  uint8_t pad2[64];
} pb_writer;

typedef struct {
  pb_writer w[2];
  int askedOnly;
} pb_store;

static uint32_t pb_epoch;

static uint32_t pb_class(uint32_t bytes) { return (bytes + 15) / 16 - 1; }

static uint32_t pb_size(const uint8_t *block) {
  uint32_t size;
  memcpy(&size, block, sizeof size);
  return size;
}

static uint8_t *pb_alloc(pb_writer *w, uint32_t bytes) {
  uint32_t k = pb_class(bytes), cap = (k + 1) * 16;
  uint8_t *b = w->free[k];
  if (b != NULL) {
    memcpy(&w->free[k], b, sizeof(uint8_t *));
    return b;
  }
  if (w->nchunks == 0 || w->bumpOff + cap > SB_CHUNK) {
    if (w->nchunks == w->capchunks) {
      w->capchunks = w->capchunks ? 2 * w->capchunks : 8;
      w->chunks = realloc(w->chunks, w->capchunks * sizeof(uint8_t *));
      if (w->chunks == NULL) abort();
    }
    w->chunks[w->nchunks] = calloc(1, SB_CHUNK);
    if (w->chunks[w->nchunks] == NULL) abort();
    w->nchunks++;
    w->bumpOff = 0;
  }
  b = w->chunks[w->nchunks - 1] + w->bumpOff;
  w->bumpOff += cap;
  return b;
}

static void pb_free(pb_writer *w, uint8_t *block) {
  uint32_t k = pb_class(pb_size(block) + PB_HEADER);
  memcpy(block, &w->free[k], sizeof(uint8_t *));
  w->free[k] = block;
}

static uint8_t *pb_encode(pb_writer *w, const uint8_t *bytes, uint32_t size) {
  uint8_t *b = pb_alloc(w, size + PB_HEADER);
  memcpy(b, &size, sizeof size);
  memcpy(b + PB_HEADER, bytes, size);
  return b;
}

static void pb_writer_init(pb_writer *w, uint32_t capcells) {
  memset(w, 0, sizeof *w);
  w->capcells = capcells;
  w->cells = calloc(capcells, sizeof(pb_cell));
  uint32_t index = 16;
  while (index < 2 * capcells) index *= 2;
  w->index = calloc(index, sizeof(pb_cell *));
  w->indexMask = index - 1;
  w->nwords = (capcells + 63) / 64;
  w->nsummary = (w->nwords + 63) / 64;
  w->bits = calloc(w->nwords, sizeof(uint64_t));
  w->summary = calloc(w->nsummary, sizeof(uint64_t));
  w->observedMask = calloc(w->nwords, sizeof(uint64_t));
  w->retired = calloc(PB_RETIRED_CAP + PB_BATCH, sizeof(pb_retired));
  if (w->cells == NULL || w->index == NULL || w->bits == NULL || w->summary == NULL || w->observedMask == NULL || w->retired == NULL) abort();
}

static pb_cell *pb_find(pb_writer *w, int64_t id) {
  for (uint32_t s = sb_slot_of(id, w->indexMask);; s = (s + 1) & w->indexMask) {
    pb_cell *c = w->index[s];
    if (c == NULL || c->id == id) return c;
  }
}

static pb_cell *pb_create(pb_writer *w, int64_t id) {
  if (w->ncells == w->capcells) abort();
  pb_cell *c = &w->cells[w->ncells];
  c->id = id;
  c->slot = w->ncells++;
  uint32_t s = sb_slot_of(id, w->indexMask);
  while (w->index[s] != NULL) s = (s + 1) & w->indexMask;
  w->index[s] = c;
  return c;
}

static void pb_observe(pb_writer *w, pb_cell *c) {
  __atomic_store_n(&c->observed, 1, __ATOMIC_SEQ_CST);
  w->observedMask[c->slot >> 6] |= 1ull << (c->slot & 63);
}

static void pb_reclaim(pb_writer *w) {
  uint32_t epoch = __atomic_load_n(&pb_epoch, __ATOMIC_SEQ_CST);
  uint32_t kept = 0;
  for (uint32_t i = 0; i < w->nretired; i++) {
    if (w->retired[i].epoch != epoch) pb_free(w, w->retired[i].block);
    else w->retired[kept++] = w->retired[i];
  }
  w->nretired = kept;
}

typedef struct { int64_t id; const uint8_t *bytes; uint32_t size; } pb_value;

static int pb_batch(pb_store *S, pb_writer *w, const pb_value *vals, int n, sb_samples *waits) {
  pb_reclaim(w);
  int m = 0;
  for (int i = 0; i < n; i++) {
    pb_cell *c = pb_find(w, vals[i].id);
    if (c == NULL) c = pb_create(w, vals[i].id);
    uint8_t *b = pb_encode(w, vals[i].bytes, vals[i].size);
    uint8_t *cur = c->value;
    if (cur != NULL && pb_size(cur) == vals[i].size && memcmp(cur + PB_HEADER, b + PB_HEADER, vals[i].size) == 0) {
      pb_free(w, b);
      continue;
    }
    w->fresh[m] = b;
    w->targets[m] = c;
    m++;
  }
  if (m == 0) return 0;
  bool seen = false;
  for (int i = 0; i < m && !seen; i++) seen = __atomic_load_n(&w->targets[i]->observed, __ATOMIC_SEQ_CST);
  uint32_t expected = 0;
  if (seen && !__atomic_compare_exchange_n(&w->state, &expected, PB_WRITING, false, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
    int64_t t0 = sb_now();
    for (int spins = 0;; spins++) {
      expected = 0;
      if (__atomic_compare_exchange_n(&w->state, &expected, PB_WRITING, false, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) break;
      if (spins < 20) sched_yield();
      else sb_sleep_us(100);
    }
    sb_add(waits, sb_now() - t0);
  }
  for (int i = 0; i < m; i++) {
    pb_cell *c = w->targets[i];
    w->old[i] = __atomic_exchange_n(&c->value, w->fresh[i], __ATOMIC_SEQ_CST);
    uint32_t word = c->slot >> 6;
    __atomic_fetch_or(&w->bits[word], 1ull << (c->slot & 63), __ATOMIC_RELEASE);
    __atomic_fetch_or(&w->summary[word >> 6], 1ull << (word & 63), __ATOMIC_RELEASE);
  }
  if (seen) __atomic_fetch_and(&w->state, ~PB_WRITING, __ATOMIC_RELEASE);
  bool observed = false;
  for (int i = 0; i < m && !observed; i++) observed = __atomic_load_n(&w->targets[i]->observed, __ATOMIC_SEQ_CST);
  uint32_t epoch = __atomic_load_n(&pb_epoch, __ATOMIC_SEQ_CST);
  for (int i = 0; i < m; i++) {
    if (w->old[i] == NULL) continue;
    if ((epoch & 1) == 0) pb_free(w, w->old[i]);
    else w->retired[w->nretired++] = (pb_retired){w->old[i], epoch};
  }
  if (w->nretired > w->peakRetired) w->peakRetired = w->nretired;
  while (w->nretired > PB_RETIRED_CAP) {
    sb_sleep_us(100);
    pb_reclaim(w);
  }
  if (observed) {
    __atomic_store_n(&w->visit, 1, __ATOMIC_RELEASE);
    sb_signal();
  }
  return m;
}

static int pb_pass(pb_store *S, int32_t *ids, int max, bool *again) {
  int n = 0;
  uint8_t buf[64];
  __atomic_add_fetch(&pb_epoch, 1, __ATOMIC_SEQ_CST);
  for (int k = 0; k < 2; k++) {
    pb_writer *w = &S->w[k];
    bool asked = __atomic_exchange_n(&w->visit, 0, __ATOMIC_ACQ_REL);
    if (S->askedOnly && !asked && !w->skipped) continue;
    uint32_t state = __atomic_fetch_or(&w->state, PB_WANT_READ, __ATOMIC_ACQ_REL);
    if (state & PB_WRITING) {
      w->skipped = true;
      w->skips++;
      *again = true;
      continue;
    }
    w->skipped = false;
    for (uint32_t i = 0; i < w->nsummary; i++) {
      uint64_t s = __atomic_exchange_n(&w->summary[i], 0, __ATOMIC_ACQUIRE);
      while (s != 0) {
        uint32_t word = i * 64 + (uint32_t)__builtin_ctzll(s);
        s &= s - 1;
        uint64_t b = __atomic_exchange_n(&w->bits[word], 0, __ATOMIC_ACQUIRE) & w->observedMask[word];
        while (b != 0) {
          pb_cell *c = &w->cells[word * 64 + (uint32_t)__builtin_ctzll(b)];
          b &= b - 1;
          int64_t t0 = sb_now();
          uint8_t *p = __atomic_load_n(&c->value, __ATOMIC_SEQ_CST);
          if (p == NULL) continue;
          uint32_t size = pb_size(p);
          memcpy(buf, p + PB_HEADER, size < 64 ? size : 64);
          int64_t t1 = sb_now();
          sb_add(&sb_read_ns, t1 - t0);
          sb_reads++;
          sb_on_value(c->id, buf, t1);
          if (n < max) ids[n++] = (int32_t)c->id;
        }
      }
    }
    __atomic_fetch_and(&w->state, ~PB_WANT_READ, __ATOMIC_RELEASE);
  }
  __atomic_add_fetch(&pb_epoch, 1, __ATOMIC_RELEASE);
  return n;
}

static int64_t pb_reserved(pb_store *S) {
  int64_t m = sizeof(pb_store);
  for (int k = 0; k < 2; k++) {
    pb_writer *w = &S->w[k];
    m += (int64_t)w->nchunks * SB_CHUNK + (int64_t)w->capchunks * sizeof(uint8_t *);
    m += (int64_t)w->capcells * sizeof(pb_cell) + (int64_t)(w->indexMask + 1) * sizeof(pb_cell *);
    m += (int64_t)(2 * w->nwords + w->nsummary) * sizeof(uint64_t);
    m += (int64_t)(PB_RETIRED_CAP + PB_BATCH) * sizeof(pb_retired);
  }
  return m;
}

static int64_t pb_live(pb_store *S) {
  int64_t m = 0;
  for (int k = 0; k < 2; k++) {
    pb_writer *w = &S->w[k];
    m += (int64_t)w->ncells * sizeof(pb_cell) + (int64_t)(w->indexMask + 1) * sizeof(pb_cell *);
    m += (int64_t)(w->nwords + w->nsummary) * sizeof(uint64_t);
    for (uint32_t i = 0; i < w->ncells; i++) {
      uint8_t *p = w->cells[i].value;
      if (p != NULL) m += (pb_class(pb_size(p) + PB_HEADER) + 1) * 16;
    }
    for (uint32_t i = 0; i < w->nretired; i++) m += (pb_class(pb_size(w->retired[i].block) + PB_HEADER) + 1) * 16;
  }
  return m;
}

#define B2_W 1u
#define B2_R 2u
#define B2_C 4u
#define B2_O 8u
#define B2_PASS_NS 4000000

typedef struct {
  uint8_t state;
  uint32_t gen;
  uint32_t size;
  uint32_t cap;
  uint8_t *value;
  int64_t id;
} b2_cell;

typedef struct {
  uint8_t **chunks;
  uint32_t nchunks, capchunks, bumpOff;
  uint8_t *free[PB_CLASSES];
  b2_cell *cells;
  uint32_t ncells, capcells;
  b2_cell **index;
  uint32_t indexMask;
  b2_cell *pending[PB_BATCH];
  const uint8_t *pendingBytes[PB_BATCH];
  uint32_t pendingSize[PB_BATCH];
  int64_t pendingSince[PB_BATCH];
  int64_t foundR;
} b2_writer;

typedef struct {
  b2_writer w[2];
  b2_cell **observed, **waiting, **decoded;
  uint32_t nobserved, nwaiting, ndecoded, scanFrom;
  int64_t readsWaited, readsWaitedAgain, outOfTime;
} b2_store;

static uint8_t *b2_alloc(b2_writer *w, uint32_t size, uint32_t *cap) {
  uint32_t k = pb_class(size), c = (k + 1) * 16;
  *cap = c;
  uint8_t *b = w->free[k];
  if (b != NULL) {
    memcpy(&w->free[k], b, sizeof(uint8_t *));
    return b;
  }
  if (w->nchunks == 0 || w->bumpOff + c > SB_CHUNK) {
    if (w->nchunks == w->capchunks) {
      w->capchunks = w->capchunks ? 2 * w->capchunks : 8;
      w->chunks = realloc(w->chunks, w->capchunks * sizeof(uint8_t *));
      if (w->chunks == NULL) abort();
    }
    w->chunks[w->nchunks] = calloc(1, SB_CHUNK);
    if (w->chunks[w->nchunks] == NULL) abort();
    w->nchunks++;
    w->bumpOff = 0;
  }
  b = w->chunks[w->nchunks - 1] + w->bumpOff;
  w->bumpOff += c;
  return b;
}

static void b2_free(b2_writer *w, uint8_t *block, uint32_t cap) {
  uint32_t k = pb_class(cap);
  memcpy(block, &w->free[k], sizeof(uint8_t *));
  w->free[k] = block;
}

static void b2_writer_init(b2_writer *w, uint32_t capcells) {
  memset(w, 0, sizeof *w);
  w->capcells = capcells;
  w->cells = calloc(capcells, sizeof(b2_cell));
  uint32_t index = 16;
  while (index < 2 * capcells) index *= 2;
  w->index = calloc(index, sizeof(b2_cell *));
  w->indexMask = index - 1;
  if (w->cells == NULL || w->index == NULL) abort();
}

static b2_cell *b2_find(b2_writer *w, int64_t id) {
  for (uint32_t s = sb_slot_of(id, w->indexMask);; s = (s + 1) & w->indexMask) {
    b2_cell *c = w->index[s];
    if (c == NULL || c->id == id) return c;
  }
}

static b2_cell *b2_create(b2_writer *w, int64_t id) {
  if (w->ncells == w->capcells) abort();
  b2_cell *c = &w->cells[w->ncells++];
  c->id = id;
  uint32_t s = sb_slot_of(id, w->indexMask);
  while (w->index[s] != NULL) s = (s + 1) & w->indexMask;
  w->index[s] = c;
  return c;
}

static bool b2_begin(b2_cell *c) {
  uint8_t s = __atomic_load_n(&c->state, __ATOMIC_ACQUIRE);
  for (;;) {
    if (s & B2_R) return false;
    if (__atomic_compare_exchange_n(&c->state, &s, (uint8_t)(s | B2_W), false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) return true;
  }
}

static bool b2_end(b2_cell *c) {
  uint8_t s = __atomic_load_n(&c->state, __ATOMIC_RELAXED);
  for (;;) {
    uint8_t n = (uint8_t)((s & ~B2_W) | B2_C);
    if (__atomic_compare_exchange_n(&c->state, &s, n, false, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED)) return (s & B2_O) != 0;
  }
}

static void b2_put(b2_writer *w, b2_cell *c, const uint8_t *bytes, uint32_t size) {
  if (c->value == NULL || pb_class(size) != pb_class(c->cap)) {
    uint32_t cap;
    uint8_t *b = b2_alloc(w, size, &cap);
    if (c->value != NULL) b2_free(w, c->value, c->cap);
    c->value = b;
    c->cap = cap;
  }
  memcpy(c->value, bytes, size);
  c->size = size;
}

static void b2_batch(b2_writer *w, const pb_value *vals, int n, sb_samples *waits) {
  bool wake = false;
  int np = 0;
  for (int i = 0; i < n; i++) {
    b2_cell *c = b2_find(w, vals[i].id);
    if (c == NULL) c = b2_create(w, vals[i].id);
    if (c->value != NULL && c->size == vals[i].size && memcmp(c->value, vals[i].bytes, vals[i].size) == 0) continue;
    if (!b2_begin(c)) {
      w->foundR++;
      w->pending[np] = c;
      w->pendingBytes[np] = vals[i].bytes;
      w->pendingSize[np] = vals[i].size;
      w->pendingSince[np] = sb_now();
      np++;
      continue;
    }
    b2_put(w, c, vals[i].bytes, vals[i].size);
    wake |= b2_end(c);
  }
  for (int spins = 0; np > 0; spins++) {
    int kept = 0;
    for (int i = 0; i < np; i++) {
      b2_cell *c = w->pending[i];
      if (b2_begin(c)) {
        b2_put(w, c, w->pendingBytes[i], w->pendingSize[i]);
        wake |= b2_end(c);
        sb_add(waits, sb_now() - w->pendingSince[i]);
      } else {
        w->pending[kept] = c;
        w->pendingBytes[kept] = w->pendingBytes[i];
        w->pendingSize[kept] = w->pendingSize[i];
        w->pendingSince[kept] = w->pendingSince[i];
        kept++;
      }
    }
    np = kept;
    if (np == 0) break;
    if (spins < 20) sched_yield();
    else sb_sleep_us(100);
  }
  if (wake) sb_signal();
}

static void b2_decode(b2_store *S, b2_cell *c) {
  uint8_t buf[64];
  int64_t t0 = sb_now();
  memcpy(buf, c->value, c->size < 64 ? c->size : 64);
  int64_t t1 = sb_now();
  sb_add(&sb_read_ns, t1 - t0);
  sb_reads++;
  sb_on_value(c->id, buf, t1);
  S->decoded[S->ndecoded++] = c;
}

static int b2_pass(b2_store *S, int32_t *ids, int max, bool *again) {
  S->ndecoded = 0;
  uint32_t kept = 0;
  for (uint32_t i = 0; i < S->nwaiting; i++) {
    b2_cell *c = S->waiting[i];
    uint8_t s = __atomic_fetch_or(&c->state, B2_R, __ATOMIC_ACQ_REL);
    if (s & B2_W) {
      S->readsWaitedAgain++;
      S->waiting[kept++] = c;
    } else {
      b2_decode(S, c);
    }
  }
  S->nwaiting = kept;
  bool late = false;
  int64_t t0 = sb_now();
  for (uint32_t k = 0; k < S->nobserved; k++) {
    uint32_t i = (S->scanFrom + k) % S->nobserved;
    if (k > 0 && (k & 63) == 0 && sb_now() - t0 > B2_PASS_NS) {
      late = true;
      S->scanFrom = i;
      break;
    }
    b2_cell *c = S->observed[i];
    uint8_t s = __atomic_load_n(&c->state, __ATOMIC_ACQUIRE);
    if ((s & B2_C) == 0 || (s & B2_R) != 0) continue;
    s = __atomic_fetch_or(&c->state, B2_R, __ATOMIC_ACQ_REL);
    if (s & B2_W) {
      S->readsWaited++;
      S->waiting[S->nwaiting++] = c;
    } else {
      b2_decode(S, c);
    }
  }
  int n = 0;
  for (uint32_t i = 0; i < S->ndecoded; i++) {
    b2_cell *c = S->decoded[i];
    __atomic_fetch_and(&c->state, (uint8_t)~(B2_R | B2_C), __ATOMIC_ACQ_REL);
    if (n < max) ids[n++] = (int32_t)c->id;
  }
  if (late) S->outOfTime++;
  *again = S->nwaiting > 0 || late;
  return n;
}

static void b2_observe(b2_store *S, b2_cell *c) {
  __atomic_fetch_or(&c->state, B2_O, __ATOMIC_ACQ_REL);
  S->observed[S->nobserved++] = c;
}

static int64_t b2_reserved(b2_store *S) {
  int64_t m = sizeof(b2_store) + 3 * (int64_t)(1 + SB_BULK_N) * sizeof(b2_cell *);
  for (int k = 0; k < 2; k++) {
    b2_writer *w = &S->w[k];
    m += (int64_t)w->nchunks * SB_CHUNK + (int64_t)w->capchunks * sizeof(uint8_t *);
    m += (int64_t)w->capcells * sizeof(b2_cell) + (int64_t)(w->indexMask + 1) * sizeof(b2_cell *);
  }
  return m;
}

static int64_t b2_live(b2_store *S) {
  int64_t m = (int64_t)S->nobserved * sizeof(b2_cell *);
  for (int k = 0; k < 2; k++) {
    b2_writer *w = &S->w[k];
    m += (int64_t)w->ncells * sizeof(b2_cell) + (int64_t)(w->indexMask + 1) * sizeof(b2_cell *);
    for (uint32_t i = 0; i < w->ncells; i++) m += w->cells[i].cap;
  }
  return m;
}

#define chat_model_apply sbm_apply
#define chat_model_put_subs_total sbm_put_subs_total
#define chat_model_observe sbm_observe
#define chat_model_unobserve sbm_unobserve
#define chat_model_pass_begin sbm_pass_begin
#define chat_model_pass_end sbm_pass_end
#define chat_model_set_rendering sbm_set_rendering
#define chat_model_chunk sbm_chunk
#define chat_model_open sbm_open
#define chat_model_close sbm_close
#define chat_model_wait sbm_wait
#define chat_model_wait_cancel sbm_wait_cancel
#define chat_model_wake_main_queue sbm_wake_main_queue
#define chat_model_event_fd sbm_event_fd
#define simplex_model_test_state sbm_test_state
#define simplex_model_test_write_begin sbm_test_write_begin
#define simplex_model_test_write_end sbm_test_write_end
#define simplex_model_test_write_delay sbm_test_write_delay
#define simplex_model_test_apply_count sbm_test_apply_count
#define simplex_model_test_reset sbm_test_reset
#include "chat_model.c"

static int64_t sbm_refused[2], sbm_pause_ns[2], sbm_apply_ns[2], sbm_deferred_passes, sbm_out_of_time, sbm_seen_wake, sbm_seen_cancel;

static void sbm_put(const chat_model_write *ws, uint32_t n, const uint8_t *blocks, sb_samples *waits, int k) {
  uint32_t done = 0, pause = 1000;
  int64_t since = 0;
  for (;;) {
    int64_t t0 = sb_now();
    int r = sbm_apply(ws + done, n - done, blocks);
    int64_t t1 = sb_now();
    sbm_apply_ns[k] += t1 - t0;
    if (r < 0) abort();
    done += (uint32_t)r;
    if (done == n) break;
    if (since == 0) since = t1;
    sbm_refused[k]++;
    sb_sleep_us(pause);
    sbm_pause_ns[k] += sb_now() - t1;
    if (pause < 16000) pause *= 2;
  }
  if (since != 0) sb_add(waits, sb_now() - since);
}

static int sbm_pass(int32_t *ids, int max, bool *again) {
  const chat_model_read *reads;
  int count;
  int r = sbm_pass_begin(&reads, &count);
  if (r == 1) sbm_deferred_passes++;
  uint8_t buf[64];
  int64_t start = sb_now();
  int decoded = 0, n = 0;
  while (decoded < count && (decoded == 0 || sb_now() - start < B2_PASS_NS)) {
    const chat_model_read *rd = &reads[decoded++];
    int64_t id = rd->type == 0 ? SB_INDICATOR : SB_BULK + rd->type - 1;
    if (rd->size > 0) {
      int size;
      int64_t t0 = sb_now();
      memcpy(buf, sbm_chunk(rd->type, rd->chunk, &size) + rd->off, rd->size < 64 ? rd->size : 64);
      int64_t t1 = sb_now();
      sb_add(&sb_read_ns, t1 - t0);
      sb_reads++;
      sb_on_value(id, buf, t1);
    }
    if (n < max) ids[n++] = (int32_t)id;
  }
  sbm_pass_end(decoded);
  if (decoded < count) sbm_out_of_time++;
  *again = r == 1 || decoded < count;
  return n;
}

static int64_t sbm_reserved(void) {
  int64_t m = (int64_t)sizeof store + (int64_t)store.typeCount * (sizeof(part) + sizeof(uint32_t) + 1 + sizeof(chat_model_read));
  for (uint32_t t = 0; t < store.typeCount; t++) m += (int64_t)store.parts[t].nchunks * CHAT_MODEL_CHUNK_SIZE;
  return m;
}

static int64_t sbm_live(void) {
  int64_t m = (int64_t)store.typeCount * (sizeof(part) + sizeof(uint32_t) + 1 + sizeof(chat_model_read));
  for (uint32_t t = 0; t < store.typeCount; t++) {
    cell *c = &store.parts[t].root;
    if (c->value.chunk != NO_CHUNK) m += 16u << class_of(c->size);
  }
  return m;
}

static int sb_scheme;
static int sb_load;
static sa_store *sb_cur_a;
static pb_store *sb_cur_b;
static b2_store *sb_cur_b2;
static int sb_in_pass;
static int32_t sb_ids[1 + SB_MAX_IDS];
static sb_samples sb_w1_wait, sb_w2_wait;

static void sb_indicator_block(uint8_t *block, int64_t counter, int64_t rate) {
  int64_t v[4] = {sb_scheme * 10 + sb_load, counter, sb_now(), rate};
  memcpy(block, v, sizeof v);
}

static void sb_bulk_block(uint8_t *block, int64_t k, int j) {
  memset(block, 0, 64);
  int64_t v[2] = {k, j};
  memcpy(block, v, sizeof v);
}

static int sb_bulk_stop;
static int64_t sb_w2_batches;

static void *sb_bulk_run(void *arg) {
  uint8_t *blocks = calloc(SB_BULK_N, 64);
  chat_model_write *ws = calloc(SB_BULK_N, sizeof(chat_model_write));
  pb_value *vals = calloc(SB_BULK_N, sizeof(pb_value));
  if (blocks == NULL || ws == NULL || vals == NULL) abort();
  for (int64_t k = 1; !__atomic_load_n(&sb_bulk_stop, __ATOMIC_ACQUIRE); k++) {
    for (int j = 0; j < SB_BULK_N; j++) {
      sb_bulk_block(blocks + 64 * j, k, j);
      ws[j] = sb_scheme == 5
        ? (chat_model_write){1 + (uint32_t)j, CHAT_MODEL_PUT, 0, (uint32_t)(64 * j), 64}
        : (chat_model_write){0, CHAT_MODEL_PUT, SB_BULK + j, (uint32_t)(64 * j), 64};
      vals[j] = (pb_value){SB_BULK + j, blocks + 64 * j, 64};
    }
    int64_t t0 = sb_now();
    if (sb_scheme == 1) sa_apply(sb_cur_a, ws, SB_BULK_N, blocks);
    else if (sb_scheme == 5) sbm_put(ws, SB_BULK_N, blocks, &sb_w2_wait, 1);
    else if (sb_scheme == 4) b2_batch(&sb_cur_b2->w[1], vals, SB_BULK_N, &sb_w2_wait);
    else pb_batch(sb_cur_b, &sb_cur_b->w[1], vals, SB_BULK_N, &sb_w2_wait);
    sb_add(&sb_w2_ns, sb_now() - t0);
    sb_w2_batches++;
  }
  free(blocks);
  free(ws);
  free(vals);
  return NULL;
}

JNIEXPORT jint JNICALL
Java_chat_simplex_common_platform_CoreKt_benchEventFd(JNIEnv *env, jclass clazz) {
#ifdef __ANDROID__
  int fd = sbm_event_fd();
  __atomic_store_n(&sb_efd, fd, __ATOMIC_RELEASE);
  return fd;
#else
  return -1;
#endif
}

JNIEXPORT jlong JNICALL
Java_chat_simplex_common_platform_CoreKt_benchAckWake(JNIEnv *env, jclass clazz) {
#ifdef __ANDROID__
  uint64_t count = 0;
  int fd = __atomic_load_n(&sb_efd, __ATOMIC_ACQUIRE);
  if (fd >= 0 && read(fd, &count, sizeof count) != sizeof count) count = 0;
  return (jlong)count;
#else
  return 0;
#endif
}

JNIEXPORT jint JNICALL
Java_chat_simplex_common_platform_CoreKt_benchWait(JNIEnv *env, jclass clazz, jlongArray seenArray) {
  jlong seen;
  (*env)->GetLongArrayRegion(env, seenArray, 0, 1, &seen);
  for (;;) {
    if (__atomic_load_n(&sb_scheme, __ATOMIC_SEQ_CST) == 5) {
      if (sbm_wait(&sbm_seen_wake, &sbm_seen_cancel)) return 1;
      continue;
    }
    pthread_mutex_lock(&sb_wmu);
    while (sb_wseq == seen && __atomic_load_n(&sb_scheme, __ATOMIC_SEQ_CST) != 5) pthread_cond_wait(&sb_wcv, &sb_wmu);
    bool woken = sb_wseq != seen;
    seen = sb_wseq;
    pthread_mutex_unlock(&sb_wmu);
    if (woken) {
      (*env)->SetLongArrayRegion(env, seenArray, 0, 1, &seen);
      return 1;
    }
  }
}

JNIEXPORT void JNICALL
Java_chat_simplex_common_platform_CoreKt_benchSetup(JNIEnv *env, jclass clazz, jint scheme, jint load) {
  __atomic_store_n(&sb_scheme, 0, __ATOMIC_SEQ_CST);
  while (__atomic_load_n(&sb_in_pass, __ATOMIC_SEQ_CST)) sched_yield();
  sb_samples_reset(&sb_read_ns, 1000000);
  sb_samples_reset(&sb_lat_ns, 100000);
  sb_samples_reset(&sb_w1_ns, 100000);
  sb_samples_reset(&sb_w2_ns, 1000000);
  sb_samples_reset(&sb_w1_wait, 100000);
  sb_samples_reset(&sb_w2_wait, 1000000);
  sb_passes = sb_reads = sb_coalesced = sb_last_counter = sb_refused = sb_w2_batches = 0;
  __atomic_store_n(&sb_signals, 0, __ATOMIC_RELAXED);
  sb_load = load;
  uint8_t block[64];
  memset(sb_observed_a, 0, sizeof sb_observed_a);
  sb_observed_a[SB_INDICATOR] = 1;
  if (load == 3)
    for (int j = 0; j < SB_BULK_N; j++) sb_observed_a[SB_BULK + j] = 1;
  if (scheme == 1) {
    sa_store *S = sa_create();
    chat_model_write *ws = calloc(1 + SB_BULK_N, sizeof(chat_model_write));
    uint8_t *blocks = calloc(1 + SB_BULK_N, 64);
    if (ws == NULL || blocks == NULL) abort();
    sb_indicator_block(blocks, 0, 100);
    ws[0] = (chat_model_write){0, CHAT_MODEL_PUT, SB_INDICATOR, 0, 32};
    for (int j = 0; j < SB_BULK_N; j++) {
      sb_bulk_block(blocks + 64 * (1 + j), 0, j);
      ws[1 + j] = (chat_model_write){0, CHAT_MODEL_PUT, SB_BULK + j, (uint32_t)(64 * (1 + j)), 64};
    }
    sa_apply(S, ws, 1 + SB_BULK_N, blocks);
    sa_swap(S);
    S->notifiedCount = 0;
    free(ws);
    free(blocks);
    sb_cur_a = S;
  } else if (scheme == 4) {
    b2_store *S = calloc(1, sizeof(b2_store));
    if (S == NULL) abort();
    b2_writer_init(&S->w[0], 1);
    b2_writer_init(&S->w[1], SB_BULK_N);
    S->observed = calloc(1 + SB_BULK_N, sizeof(b2_cell *));
    S->waiting = calloc(1 + SB_BULK_N, sizeof(b2_cell *));
    S->decoded = calloc(1 + SB_BULK_N, sizeof(b2_cell *));
    pb_value *vals = calloc(SB_BULK_N, sizeof(pb_value));
    uint8_t *blocks = calloc(SB_BULK_N, 64);
    if (S->observed == NULL || S->waiting == NULL || S->decoded == NULL || vals == NULL || blocks == NULL) abort();
    sb_indicator_block(block, 0, 100);
    pb_value v = {SB_INDICATOR, block, 32};
    b2_batch(&S->w[0], &v, 1, &sb_w1_wait);
    for (int j = 0; j < SB_BULK_N; j++) {
      sb_bulk_block(blocks + 64 * j, 0, j);
      vals[j] = (pb_value){SB_BULK + j, blocks + 64 * j, 64};
    }
    b2_batch(&S->w[1], vals, SB_BULK_N, &sb_w2_wait);
    free(vals);
    free(blocks);
    for (int k = 0; k < 2; k++)
      for (uint32_t i = 0; i < S->w[k].ncells; i++) S->w[k].cells[i].state = 0;
    b2_observe(S, b2_find(&S->w[0], SB_INDICATOR));
    if (load == 3)
      for (int j = 0; j < SB_BULK_N; j++) b2_observe(S, b2_find(&S->w[1], SB_BULK + j));
    sb_samples_reset(&sb_w1_wait, 100000);
    sb_samples_reset(&sb_w2_wait, 1000000);
    sb_cur_b2 = S;
  } else if (scheme == 5) {
    sbm_test_reset();
    if (sbm_open(1 + SB_BULK_N) != 0) abort();
    chat_model_write *ws = calloc(1 + SB_BULK_N, sizeof(chat_model_write));
    uint8_t *blocks = calloc(1 + SB_BULK_N, 64);
    if (ws == NULL || blocks == NULL) abort();
    sb_indicator_block(blocks, 0, 100);
    ws[0] = (chat_model_write){0, CHAT_MODEL_PUT, 0, 0, 32};
    for (int j = 0; j < SB_BULK_N; j++) {
      sb_bulk_block(blocks + 64 * (1 + j), 0, j);
      ws[1 + j] = (chat_model_write){1 + (uint32_t)j, CHAT_MODEL_PUT, 0, (uint32_t)(64 * (1 + j)), 64};
    }
    if (sbm_apply(ws, 1 + SB_BULK_N, blocks) != 1 + SB_BULK_N) abort();
    free(ws);
    free(blocks);
    const chat_model_read *reads;
    int count, opened = 0;
    for (uint32_t t = 0; t < (load == 3 ? 1 + SB_BULK_N : 1); t++) {
      sbm_observe(t, 0, &reads, &count);
      opened += count;
    }
    sbm_pass_end(opened);
    sbm_refused[0] = sbm_refused[1] = sbm_pause_ns[0] = sbm_pause_ns[1] = sbm_apply_ns[0] = sbm_apply_ns[1] = 0;
    sbm_deferred_passes = sbm_out_of_time = 0;
  } else {
    pb_store *S = calloc(1, sizeof(pb_store));
    if (S == NULL) abort();
    S->askedOnly = scheme == 3;
    pb_writer_init(&S->w[0], 1);
    pb_writer_init(&S->w[1], SB_BULK_N);
    sb_indicator_block(block, 0, 100);
    pb_value v = {SB_INDICATOR, block, 32};
    pb_batch(S, &S->w[0], &v, 1, &sb_w1_wait);
    pb_value *vals = calloc(SB_BULK_N, sizeof(pb_value));
    uint8_t *blocks = calloc(SB_BULK_N, 64);
    if (vals == NULL || blocks == NULL) abort();
    for (int j = 0; j < SB_BULK_N; j++) {
      sb_bulk_block(blocks + 64 * j, 0, j);
      vals[j] = (pb_value){SB_BULK + j, blocks + 64 * j, 64};
    }
    pb_batch(S, &S->w[1], vals, SB_BULK_N, &sb_w2_wait);
    free(vals);
    free(blocks);
    for (int k = 0; k < 2; k++) {
      memset(S->w[k].bits, 0, S->w[k].nwords * sizeof(uint64_t));
      memset(S->w[k].summary, 0, S->w[k].nsummary * sizeof(uint64_t));
      S->w[k].visit = 0;
    }
    pb_observe(&S->w[0], pb_find(&S->w[0], SB_INDICATOR));
    if (load == 3)
      for (int j = 0; j < SB_BULK_N; j++) pb_observe(&S->w[1], pb_find(&S->w[1], SB_BULK + j));
    sb_samples_reset(&sb_w1_wait, 100000);
    sb_samples_reset(&sb_w2_wait, 1000000);
    sb_cur_b = S;
  }
  __atomic_exchange_n(&sb_wake_pending, 0, __ATOMIC_ACQ_REL);
  __atomic_store_n(&sb_scheme, scheme, __ATOMIC_SEQ_CST);
  pthread_mutex_lock(&sb_wmu);
  pthread_cond_broadcast(&sb_wcv);
  pthread_mutex_unlock(&sb_wmu);
  sbm_wait_cancel();
}

JNIEXPORT jlongArray JNICALL
Java_chat_simplex_common_platform_CoreKt_benchRun(JNIEnv *env, jclass clazz, jint seconds) {
  const int64_t rate = 100;
  int64_t n = rate * seconds, interval = 1000000000 / rate;
  pthread_t bulk;
  bool bulkRunning = sb_load >= 2;
  __atomic_store_n(&sb_bulk_stop, 0, __ATOMIC_RELEASE);
  if (bulkRunning) pthread_create(&bulk, NULL, sb_bulk_run, NULL);
  uint8_t block[64];
  int64_t t0 = sb_now();
  for (int64_t i = 0; i < n; i++) {
    int64_t target = t0 + i * interval, t;
    while ((t = sb_now()) < target)
      if (target - t > 2000000) usleep((useconds_t)((target - t - 1000000) / 1000));
    sb_indicator_block(block, i + 1, rate);
    int64_t a = sb_now();
    if (sb_scheme == 1) {
      chat_model_write w = {0, CHAT_MODEL_PUT, SB_INDICATOR, 0, 32};
      sa_apply(sb_cur_a, &w, 1, block);
    } else if (sb_scheme == 5) {
      chat_model_write w = {0, CHAT_MODEL_PUT, 0, 0, 32};
      sbm_put(&w, 1, block, &sb_w1_wait, 0);
    } else if (sb_scheme == 4) {
      pb_value v = {SB_INDICATOR, block, 32};
      b2_batch(&sb_cur_b2->w[0], &v, 1, &sb_w1_wait);
    } else {
      pb_value v = {SB_INDICATOR, block, 32};
      pb_batch(sb_cur_b, &sb_cur_b->w[0], &v, 1, &sb_w1_wait);
    }
    sb_add(&sb_w1_ns, sb_now() - a);
  }
  int64_t elapsed = sb_now() - t0;
  if (bulkRunning) {
    __atomic_store_n(&sb_bulk_stop, 1, __ATOMIC_RELEASE);
    pthread_join(bulk, NULL);
  }
  jlong out[12];
  int64_t q[5];
  sb_quantiles(&sb_w1_ns, q);
  for (int i = 0; i < 5; i++) out[i] = q[i];
  sb_quantiles(&sb_w2_ns, q);
  for (int i = 0; i < 5; i++) out[5 + i] = q[i];
  out[10] = sb_w2_batches;
  out[11] = elapsed;
  jlongArray result = (*env)->NewLongArray(env, 12);
  (*env)->SetLongArrayRegion(env, result, 0, 12, out);
  return result;
}

JNIEXPORT jintArray JNICALL
Java_chat_simplex_common_platform_CoreKt_benchPass(JNIEnv *env, jclass clazz) {
  __atomic_store_n(&sb_in_pass, 1, __ATOMIC_SEQ_CST);
  int scheme = __atomic_load_n(&sb_scheme, __ATOMIC_SEQ_CST);
  __atomic_exchange_n(&sb_wake_pending, 0, __ATOMIC_ACQ_REL);
  bool again = false;
  int n = 0;
  if (scheme == 1) n = sa_pass(sb_cur_a, sb_ids + 1, SB_MAX_IDS);
  else if (scheme == 5) n = sbm_pass(sb_ids + 1, SB_MAX_IDS, &again);
  else if (scheme == 4) n = b2_pass(sb_cur_b2, sb_ids + 1, SB_MAX_IDS, &again);
  else if (scheme != 0) n = pb_pass(sb_cur_b, sb_ids + 1, SB_MAX_IDS, &again);
  if (scheme != 0) sb_passes++;
  if (n < 0) {
    sb_refused++;
    n = 0;
  }
  __atomic_store_n(&sb_in_pass, 0, __ATOMIC_SEQ_CST);
  sb_ids[0] = again ? 1 : 0;
  jintArray result = (*env)->NewIntArray(env, 1 + n);
  (*env)->SetIntArrayRegion(env, result, 0, 1 + n, sb_ids);
  return result;
}

JNIEXPORT jlongArray JNICALL
Java_chat_simplex_common_platform_CoreKt_benchStats(JNIEnv *env, jclass clazz) {
  int scheme = __atomic_exchange_n(&sb_scheme, 0, __ATOMIC_SEQ_CST);
  while (__atomic_load_n(&sb_in_pass, __ATOMIC_SEQ_CST)) sched_yield();
  jlong out[39];
  int64_t q[5];
  memset(out, 0, sizeof out);
  out[0] = sb_passes;
  out[1] = sb_reads;
  sb_quantiles(&sb_read_ns, q);
  for (int i = 0; i < 5; i++) out[2 + i] = q[i];
  sb_quantiles(&sb_lat_ns, q);
  for (int i = 0; i < 5; i++) out[7 + i] = q[i];
  out[12] = sb_coalesced;
  out[13] = sb_refused;
  out[14] = __atomic_load_n(&sb_signals, __ATOMIC_RELAXED);
  out[15] = scheme == 1 ? sa_reserved(sb_cur_a) : scheme == 4 ? b2_reserved(sb_cur_b2) : scheme == 5 ? sbm_reserved() : pb_reserved(sb_cur_b);
  out[16] = scheme == 1 ? sa_live(sb_cur_a) : scheme == 4 ? b2_live(sb_cur_b2) : scheme == 5 ? sbm_live() : pb_live(sb_cur_b);
  out[17] = sb_last_counter;
  if (scheme == 2 || scheme == 3) {
    out[18] = sb_cur_b->w[0].skips;
    out[19] = sb_cur_b->w[1].skips;
    out[20] = sb_cur_b->w[0].peakRetired;
    out[21] = sb_cur_b->w[1].peakRetired;
  }
  if (scheme == 4) {
    out[30] = sb_cur_b2->readsWaited;
    out[31] = sb_cur_b2->readsWaitedAgain;
    out[32] = sb_cur_b2->outOfTime;
    out[33] = sb_cur_b2->w[0].foundR;
    out[34] = sb_cur_b2->w[1].foundR;
  }
  if (scheme == 5) {
    out[30] = sbm_deferred_passes;
    out[32] = sbm_out_of_time;
    out[33] = sbm_refused[0];
    out[34] = sbm_refused[1];
    out[35] = sbm_pause_ns[0];
    out[36] = sbm_pause_ns[1];
    out[37] = sbm_apply_ns[0];
    out[38] = sbm_apply_ns[1];
  }
  if (scheme != 1) {
    sb_quantiles(&sb_w1_wait, q);
    out[22] = q[0];
    out[23] = q[1];
    out[24] = q[3];
    out[25] = q[4];
    sb_quantiles(&sb_w2_wait, q);
    out[26] = q[0];
    out[27] = q[1];
    out[28] = q[3];
    out[29] = q[4];
  }
  jlongArray result = (*env)->NewLongArray(env, 39);
  (*env)->SetLongArrayRegion(env, result, 0, 39, out);
  return result;
}
