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

static uint32_t sb_task;
static uint8_t sb_observed_a[SB_IDS];
static sb_samples sb_read_ns, sb_lat_ns, sb_w1_ns, sb_w2_ns;
static int64_t sb_passes, sb_reads, sb_reads_retried, sb_retries, sb_coalesced, sb_last_counter, sb_refused;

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

typedef struct {
  uint32_t seq;
  uint8_t observed;
  uint8_t queued;
  uint16_t pad;
  uint32_t size;
  uint32_t cap;
  uint8_t *data;
  int64_t id;
} sb_cell;

typedef struct { uint8_t *block; uint32_t cap; uint32_t task; } sb_retired;

typedef struct {
  uint8_t **chunks;
  uint32_t nchunks, capchunks, bumpOff;
  uint8_t *free[SB_CLASSES];
  sb_retired *retired;
  uint32_t nretired, capretired;
  sb_cell **index;
  uint32_t indexMask, indexCount;
  sb_cell **ring;
  uint32_t ringMask;
  uint8_t pad0[64];
  uint32_t head;
  uint8_t pad1[64];
  uint32_t tail;
  uint8_t pad2[64];
} sb_writer;

typedef struct { sb_writer w[2]; } sb_store;

static uint8_t *sb_alloc(sb_writer *w, uint32_t size, uint32_t *cap) {
  uint32_t k = sb_class_of(size), c = 16u << k;
  *cap = c;
  uint8_t *b = w->free[k];
  if (b != NULL) {
    memcpy(&w->free[k], b, sizeof(uint8_t *));
    memset(b, 0, c);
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

static void sb_free_block(sb_writer *w, uint8_t *b, uint32_t cap) {
  uint32_t k = sb_class_of(cap);
  memcpy(b, &w->free[k], sizeof(uint8_t *));
  w->free[k] = b;
}

static void sb_retire(sb_writer *w, uint8_t *b, uint32_t cap) {
  if (w->nretired == w->capretired) {
    w->capretired = w->capretired ? 2 * w->capretired : 16;
    w->retired = realloc(w->retired, w->capretired * sizeof(sb_retired));
    if (w->retired == NULL) abort();
  }
  w->retired[w->nretired++] = (sb_retired){b, cap, __atomic_load_n(&sb_task, __ATOMIC_SEQ_CST)};
}

static void sb_reclaim(sb_writer *w) {
  uint32_t task = __atomic_load_n(&sb_task, __ATOMIC_SEQ_CST);
  uint32_t kept = 0;
  for (uint32_t i = 0; i < w->nretired; i++) {
    sb_retired r = w->retired[i];
    if (task > r.task) sb_free_block(w, r.block, r.cap);
    else w->retired[kept++] = r;
  }
  w->nretired = kept;
}

static sb_cell *sb_find(sb_writer *w, int64_t id) {
  for (uint32_t s = sb_slot_of(id, w->indexMask);; s = (s + 1) & w->indexMask) {
    sb_cell *c = w->index[s];
    if (c == NULL || c->id == id) return c;
  }
}

static void sb_index_insert(sb_writer *w, sb_cell *c) {
  if (2 * (w->indexCount + 1) > w->indexMask + 1) {
    uint32_t cap = 2 * (w->indexMask + 1);
    sb_cell **n = calloc(cap, sizeof(sb_cell *));
    if (n == NULL) abort();
    for (uint32_t i = 0; i <= w->indexMask; i++) {
      sb_cell *o = w->index[i];
      if (o == NULL) continue;
      uint32_t s = sb_slot_of(o->id, cap - 1);
      while (n[s] != NULL) s = (s + 1) & (cap - 1);
      n[s] = o;
    }
    free(w->index);
    w->index = n;
    w->indexMask = cap - 1;
  }
  uint32_t s = sb_slot_of(c->id, w->indexMask);
  while (w->index[s] != NULL) s = (s + 1) & w->indexMask;
  w->index[s] = c;
  w->indexCount++;
}

static void sb_writer_init(sb_writer *w, uint32_t cells) {
  memset(w, 0, sizeof *w);
  w->indexMask = 15;
  w->index = calloc(16, sizeof(sb_cell *));
  uint32_t ring = 16;
  while (ring < 2 * cells) ring *= 2;
  w->ring = calloc(ring, sizeof(sb_cell *));
  if (w->index == NULL || w->ring == NULL) abort();
  w->ringMask = ring - 1;
}

static sb_cell *sb_create(sb_writer *w, int64_t id, const uint8_t *bytes, uint32_t size) {
  uint32_t hc, dc;
  sb_cell *c = (sb_cell *)sb_alloc(w, sizeof(sb_cell), &hc);
  uint8_t *d = sb_alloc(w, size, &dc);
  memcpy(d, bytes, size);
  c->id = id;
  c->data = d;
  c->size = size;
  c->cap = dc;
  sb_index_insert(w, c);
  return c;
}

static bool sb_write(sb_writer *w, int64_t id, const uint8_t *bytes, uint32_t size) {
  sb_cell *c = sb_find(w, id);
  if (c == NULL) {
    sb_create(w, id, bytes, size);
    return false;
  }
  if (size == c->size && memcmp(c->data, bytes, size) == 0) return false;
  uint32_t s = c->seq;
  if (size <= c->cap) {
    __atomic_store_n(&c->seq, s + 1, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
    memcpy(c->data, bytes, size);
    __atomic_store_n(&c->size, size, __ATOMIC_RELAXED);
    __atomic_store_n(&c->seq, s + 2, __ATOMIC_RELEASE);
  } else {
    uint32_t cap, oldCap = c->cap;
    uint8_t *b = sb_alloc(w, size, &cap), *old = c->data;
    memcpy(b, bytes, size);
    __atomic_store_n(&c->seq, s + 1, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
    __atomic_store_n(&c->data, b, __ATOMIC_RELAXED);
    __atomic_store_n(&c->size, size, __ATOMIC_RELAXED);
    c->cap = cap;
    __atomic_store_n(&c->seq, s + 2, __ATOMIC_RELEASE);
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    sb_retire(w, old, oldCap);
  }
  __atomic_thread_fence(__ATOMIC_SEQ_CST);
  if (!__atomic_load_n(&c->observed, __ATOMIC_RELAXED)) return false;
  if (!__atomic_exchange_n(&c->queued, 1, __ATOMIC_ACQ_REL)) {
    uint32_t t = w->tail;
    w->ring[t & w->ringMask] = c;
    __atomic_store_n(&w->tail, t + 1, __ATOMIC_RELEASE);
  }
  return true;
}

static void sb_read_cell(sb_cell *c, uint8_t *buf) {
  bool retried = false;
  for (int spins = 0;; spins++) {
    uint32_t s1 = __atomic_load_n(&c->seq, __ATOMIC_ACQUIRE);
    if ((s1 & 1) == 0) {
      uint8_t *d = __atomic_load_n(&c->data, __ATOMIC_RELAXED);
      uint32_t n = __atomic_load_n(&c->size, __ATOMIC_RELAXED);
      memcpy(buf, d, n < 64 ? n : 64);
      __atomic_thread_fence(__ATOMIC_ACQUIRE);
      if (__atomic_load_n(&c->seq, __ATOMIC_RELAXED) == s1) {
        if (retried) sb_reads_retried++;
        return;
      }
    }
    retried = true;
    sb_retries++;
    if (spins > 64) sched_yield();
  }
}

static int sb_pass(sb_store *S, int32_t *ids, int max) {
  uint8_t buf[64];
  int n = 0;
  for (int k = 0; k < 2; k++) {
    sb_writer *w = &S->w[k];
    uint32_t tail = __atomic_load_n(&w->tail, __ATOMIC_ACQUIRE);
    for (uint32_t i = w->head; i != tail; i++) {
      sb_cell *c = w->ring[i & w->ringMask];
      __atomic_store_n(&c->queued, 0, __ATOMIC_RELAXED);
      __atomic_thread_fence(__ATOMIC_SEQ_CST);
      int64_t t0 = sb_now();
      sb_read_cell(c, buf);
      int64_t t1 = sb_now();
      sb_add(&sb_read_ns, t1 - t0);
      sb_reads++;
      sb_on_value(c->id, buf, t1);
      if (n < max) ids[n++] = (int32_t)c->id;
    }
    __atomic_store_n(&w->head, tail, __ATOMIC_RELEASE);
  }
  return n;
}

static int64_t sb_reserved(sb_store *S) {
  int64_t m = sizeof(sb_store);
  for (int k = 0; k < 2; k++) {
    sb_writer *w = &S->w[k];
    m += (int64_t)w->nchunks * SB_CHUNK + (int64_t)w->capchunks * sizeof(uint8_t *);
    m += (int64_t)(w->indexMask + 1 + w->ringMask + 1) * sizeof(sb_cell *) + (int64_t)w->capretired * sizeof(sb_retired);
  }
  return m;
}

static int64_t sb_live(sb_store *S) {
  int64_t m = 0;
  for (int k = 0; k < 2; k++) {
    sb_writer *w = &S->w[k];
    m += (int64_t)(w->indexMask + 1 + w->ringMask + 1) * sizeof(sb_cell *) + (int64_t)w->capretired * sizeof(sb_retired);
    for (uint32_t s = 0; s <= w->indexMask; s++)
      if (w->index[s] != NULL) m += (16u << sb_class_of(sizeof(sb_cell))) + w->index[s]->cap;
  }
  return m;
}

static int sb_scheme;
static int sb_load;
static sa_store *sb_cur_a;
static sb_store *sb_cur_b;
static int sb_in_pass;
static int32_t sb_ids[SB_MAX_IDS];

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
  if (blocks == NULL || ws == NULL) abort();
  for (int64_t k = 1; !__atomic_load_n(&sb_bulk_stop, __ATOMIC_ACQUIRE); k++) {
    for (int j = 0; j < SB_BULK_N; j++) {
      sb_bulk_block(blocks + 64 * j, k, j);
      ws[j] = (chat_model_write){0, CHAT_MODEL_PUT, SB_BULK + j, (uint32_t)(64 * j), 64};
    }
    int64_t t0 = sb_now();
    if (sb_scheme == 1) {
      sa_apply(sb_cur_a, ws, SB_BULK_N, blocks);
    } else {
      sb_writer *w = &sb_cur_b->w[1];
      bool observed = false;
      for (int j = 0; j < SB_BULK_N; j++) observed |= sb_write(w, SB_BULK + j, blocks + 64 * j, 64);
      if (observed) sb_signal();
      if (w->nretired > 0) sb_reclaim(w);
    }
    sb_add(&sb_w2_ns, sb_now() - t0);
    sb_w2_batches++;
  }
  free(blocks);
  free(ws);
  return NULL;
}

JNIEXPORT jint JNICALL
Java_chat_simplex_common_platform_CoreKt_benchEventFd(JNIEnv *env, jclass clazz) {
#ifdef __ANDROID__
  int fd = __atomic_load_n(&sb_efd, __ATOMIC_ACQUIRE);
  if (fd < 0) {
    fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    __atomic_store_n(&sb_efd, fd, __ATOMIC_RELEASE);
  }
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
  pthread_mutex_lock(&sb_wmu);
  while (sb_wseq == seen) pthread_cond_wait(&sb_wcv, &sb_wmu);
  seen = sb_wseq;
  pthread_mutex_unlock(&sb_wmu);
  (*env)->SetLongArrayRegion(env, seenArray, 0, 1, &seen);
  return 1;
}

JNIEXPORT void JNICALL
Java_chat_simplex_common_platform_CoreKt_benchSetup(JNIEnv *env, jclass clazz, jint scheme, jint load) {
  __atomic_store_n(&sb_scheme, 0, __ATOMIC_SEQ_CST);
  while (__atomic_load_n(&sb_in_pass, __ATOMIC_SEQ_CST)) sched_yield();
  sb_samples_reset(&sb_read_ns, 1000000);
  sb_samples_reset(&sb_lat_ns, 100000);
  sb_samples_reset(&sb_w1_ns, 100000);
  sb_samples_reset(&sb_w2_ns, 1000000);
  sb_passes = sb_reads = sb_reads_retried = sb_retries = sb_coalesced = sb_last_counter = sb_refused = sb_w2_batches = 0;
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
  } else {
    sb_store *S = calloc(1, sizeof(sb_store));
    if (S == NULL) abort();
    sb_writer_init(&S->w[0], 1);
    sb_writer_init(&S->w[1], SB_BULK_N);
    sb_indicator_block(block, 0, 100);
    sb_create(&S->w[0], SB_INDICATOR, block, 32);
    for (int j = 0; j < SB_BULK_N; j++) {
      sb_bulk_block(block, 0, j);
      sb_create(&S->w[1], SB_BULK + j, block, 64);
    }
    sb_find(&S->w[0], SB_INDICATOR)->observed = 1;
    if (load == 3)
      for (int j = 0; j < SB_BULK_N; j++) sb_find(&S->w[1], SB_BULK + j)->observed = 1;
    sb_cur_b = S;
  }
  __atomic_exchange_n(&sb_wake_pending, 0, __ATOMIC_ACQ_REL);
  __atomic_store_n(&sb_scheme, scheme, __ATOMIC_SEQ_CST);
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
    } else {
      sb_writer *w = &sb_cur_b->w[0];
      if (sb_write(w, SB_INDICATOR, block, 32)) sb_signal();
      if (w->nretired > 0) sb_reclaim(w);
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
  int n = 0;
  if (scheme == 1) n = sa_pass(sb_cur_a, sb_ids, SB_MAX_IDS);
  else if (scheme == 2) n = sb_pass(sb_cur_b, sb_ids, SB_MAX_IDS);
  if (scheme != 0) sb_passes++;
  if (n < 0) {
    sb_refused++;
    n = 0;
  }
  __atomic_add_fetch(&sb_task, 1, __ATOMIC_SEQ_CST);
  __atomic_store_n(&sb_in_pass, 0, __ATOMIC_SEQ_CST);
  jintArray result = (*env)->NewIntArray(env, n);
  (*env)->SetIntArrayRegion(env, result, 0, n, sb_ids);
  return result;
}

JNIEXPORT jlongArray JNICALL
Java_chat_simplex_common_platform_CoreKt_benchStats(JNIEnv *env, jclass clazz) {
  int scheme = __atomic_exchange_n(&sb_scheme, 0, __ATOMIC_SEQ_CST);
  while (__atomic_load_n(&sb_in_pass, __ATOMIC_SEQ_CST)) sched_yield();
  jlong out[21];
  int64_t q[5];
  out[0] = sb_passes;
  out[1] = sb_reads;
  out[2] = sb_reads_retried;
  out[3] = sb_retries;
  sb_quantiles(&sb_read_ns, q);
  for (int i = 0; i < 5; i++) out[4 + i] = q[i];
  sb_quantiles(&sb_lat_ns, q);
  for (int i = 0; i < 5; i++) out[9 + i] = q[i];
  out[14] = sb_coalesced;
  out[15] = sb_refused;
  out[16] = __atomic_load_n(&sb_signals, __ATOMIC_RELAXED);
  out[17] = scheme == 1 ? sa_reserved(sb_cur_a) : sb_reserved(sb_cur_b);
  out[18] = scheme == 1 ? sa_live(sb_cur_a) : sb_live(sb_cur_b);
  out[19] = sb_last_counter;
  out[20] = scheme;
  jlongArray result = (*env)->NewLongArray(env, 21);
  (*env)->SetLongArrayRegion(env, result, 0, 21, out);
  return result;
}
