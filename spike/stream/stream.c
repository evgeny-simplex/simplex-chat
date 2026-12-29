#define _POSIX_C_SOURCE 200809L

#include "stream.h"

#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifndef WAKE_CLOCK
#ifdef _WIN32
#define WAKE_CLOCK CLOCK_REALTIME
#else
#define WAKE_CLOCK CLOCK_MONOTONIC
#endif
#endif

enum { FREE, BUSY };

typedef struct {
  uint64_t key;
  uint32_t off;
  uint32_t gen;
} slot;

typedef struct {
  atomic_int state;
  simplex_stream_block *pending;
  _Atomic(simplex_stream_block *) spare;
  uint32_t seq;
  bool merging;
  bool wasEmpty;
  slot *slots;
  uint32_t nslots, used, gen;
} channel;

typedef struct {
  bool open;
  atomic_int ready;
  channel down, up;
} stream;

static stream streams[SIMPLEX_STREAM_STREAMS];
static pthread_mutex_t wake_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t wake;
static pthread_once_t wake_once = PTHREAD_ONCE_INIT;

static void init_wake(void) {
  pthread_condattr_t a;
  pthread_condattr_init(&a);
  pthread_condattr_setclock(&a, WAKE_CLOCK);
  pthread_cond_init(&wake, &a);
  pthread_condattr_destroy(&a);
}

uint64_t simplex_stream_now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint64_t)ts.tv_sec * 1000000000u + (uint64_t)ts.tv_nsec;
}

static void acquire(channel *c) {
  for (unsigned spins = 0;; spins++) {
    int expected = FREE;
    if (atomic_compare_exchange_weak_explicit(&c->state, &expected, BUSY, memory_order_acquire, memory_order_relaxed)) return;
    if (spins >= 64) sched_yield();
  }
}

static void release(channel *c) {
  atomic_store_explicit(&c->state, FREE, memory_order_release);
}

static simplex_stream_block *block_new(uint32_t id, uint16_t flags, uint32_t capacity) {
  uint32_t records = (capacity / 2 + 7) & ~7u, pool = capacity / 2;
  if (records < 64) records = 64;
  if (pool < 64) pool = 64;
  uint32_t total = (uint32_t)sizeof(simplex_stream_block) + records + pool;
  simplex_stream_block *b = calloc(1, total);
  if (b == NULL) return NULL;
  b->magic = SIMPLEX_STREAM_MAGIC;
  b->version = SIMPLEX_STREAM_VERSION;
  b->flags = flags;
  b->stream = id;
  b->poolOff = (uint32_t)sizeof(simplex_stream_block) + records;
  b->capacity = total;
  return b;
}

static int channel_open(channel *c, uint32_t id, uint16_t flags, uint32_t capacity, bool merging) {
  memset(c, 0, sizeof *c);
  atomic_init(&c->state, FREE);
  c->pending = block_new(id, flags, capacity);
  simplex_stream_block *spare = block_new(id, flags, capacity);
  atomic_init(&c->spare, spare);
  c->merging = merging;
  c->gen = 1;
  return c->pending != NULL && spare != NULL ? 0 : -1;
}

static void channel_close(channel *c) {
  free(c->pending);
  free(atomic_load(&c->spare));
  free(c->slots);
  memset(c, 0, sizeof *c);
}

int simplex_stream_open(uint32_t id, uint32_t capacity) {
  pthread_once(&wake_once, init_wake);
  if (id >= SIMPLEX_STREAM_STREAMS || streams[id].open) return -1;
  stream *st = &streams[id];
  atomic_init(&st->ready, 0);
  if (channel_open(&st->down, id, 0, capacity, true) != 0 || channel_open(&st->up, id, SIMPLEX_STREAM_F_EVENTS, 1024, false) != 0) {
    channel_close(&st->down);
    channel_close(&st->up);
    return -1;
  }
  st->open = true;
  return 0;
}

void simplex_stream_close(uint32_t id) {
  if (id >= SIMPLEX_STREAM_STREAMS || !streams[id].open) return;
  channel_close(&streams[id].down);
  channel_close(&streams[id].up);
  streams[id].open = false;
}

static uint32_t hash64(uint64_t k) {
  k ^= k >> 33;
  k *= 0xff51afd7ed558ccdULL;
  k ^= k >> 33;
  return (uint32_t)k;
}

static uint64_t key_of(uint32_t node, uint16_t op, uint16_t prop) {
  return (uint64_t)node << 32 | (uint64_t)op << 16 | prop;
}

static slot *index_find(channel *c, uint64_t key) {
  if (c->nslots == 0) return NULL;
  uint32_t mask = c->nslots - 1;
  for (uint32_t s = hash64(key) & mask;; s = (s + 1) & mask) {
    if (c->slots[s].gen != c->gen) return NULL;
    if (c->slots[s].key == key) return &c->slots[s];
  }
}

static void index_place(slot *slots, uint32_t nslots, uint32_t gen, uint64_t key, uint32_t off) {
  uint32_t mask = nslots - 1, s = hash64(key) & mask;
  while (slots[s].gen == gen) s = (s + 1) & mask;
  slots[s].key = key;
  slots[s].off = off;
  slots[s].gen = gen;
}

static int index_put(channel *c, uint64_t key, uint32_t off) {
  if (2 * (c->used + 1) > c->nslots) {
    uint32_t nslots = c->nslots > 0 ? 2 * c->nslots : 256;
    slot *slots = calloc(nslots, sizeof *slots);
    if (slots == NULL) return -1;
    for (uint32_t s = 0; s < c->nslots; s++) {
      if (c->slots[s].gen == c->gen) index_place(slots, nslots, c->gen, c->slots[s].key, c->slots[s].off);
    }
    free(c->slots);
    c->slots = slots;
    c->nslots = nslots;
  }
  index_place(c->slots, c->nslots, c->gen, key, off);
  c->used++;
  return 0;
}

static void index_del(channel *c, uint64_t key) {
  if (c->nslots == 0) return;
  uint32_t mask = c->nslots - 1, hole = hash64(key) & mask;
  for (;; hole = (hole + 1) & mask) {
    if (c->slots[hole].gen != c->gen) return;
    if (c->slots[hole].key == key) break;
  }
  for (uint32_t j = (hole + 1) & mask; c->slots[j].gen == c->gen; j = (j + 1) & mask) {
    uint32_t home = hash64(c->slots[j].key) & mask;
    if (((j - home) & mask) >= ((j - hole) & mask)) {
      c->slots[hole] = c->slots[j];
      hole = j;
    }
  }
  c->slots[hole].gen = 0;
  c->used--;
}

static void index_reset(channel *c) {
  c->used = 0;
  if (++c->gen == 0) {
    memset(c->slots, 0, (size_t)c->nslots * sizeof *c->slots);
    c->gen = 1;
  }
}

static int grow(channel *c, uint32_t records, uint32_t pool) {
  simplex_stream_block *b = c->pending;
  uint32_t head = (uint32_t)sizeof(simplex_stream_block);
  uint32_t oldRecords = b->poolOff - head, oldPool = b->capacity - b->poolOff;
  uint32_t newRecords = oldRecords, newPool = oldPool;
  while (newRecords < records) newRecords *= 2;
  while (newPool < pool) newPool *= 2;
  if (newRecords == oldRecords && newPool == oldPool) return 0;
  simplex_stream_block *n = realloc(b, (size_t)head + newRecords + newPool);
  if (n == NULL) return -1;
  uint32_t poolOff = head + newRecords;
  if (poolOff != n->poolOff) memmove((uint8_t *)n + poolOff, (uint8_t *)n + n->poolOff, n->poolUsed);
  n->poolOff = poolOff;
  n->capacity = head + newRecords + newPool;
  c->pending = n;
  return 0;
}

static simplex_stream_rec *rec_at(channel *c, uint32_t off) {
  return (simplex_stream_rec *)((uint8_t *)c->pending + off);
}

static uint32_t off_of(channel *c, const simplex_stream_rec *r) {
  return (uint32_t)((const uint8_t *)r - (const uint8_t *)c->pending);
}

static uint16_t prop_of(const simplex_stream_rec *r) {
  if (r->op != SIMPLEX_STREAM_STYLE) return 0;
  const simplex_stream_style_rec *s = (const simplex_stream_style_rec *)r;
  return (uint16_t)(s->prop | s->edge << 8);
}

static simplex_stream_rec *append(channel *c, uint16_t op, uint16_t size, uint32_t node) {
  if (grow(c, c->pending->used + size, c->pending->poolUsed) != 0) return NULL;
  simplex_stream_block *b = c->pending;
  simplex_stream_rec *r = (simplex_stream_rec *)((uint8_t *)b + sizeof(simplex_stream_block) + b->used);
  memset(r, 0, size);
  r->op = op;
  r->size = size;
  r->node = node;
  b->used += size;
  if (b->opened == 0) b->opened = simplex_stream_now();
  return r;
}

static uint8_t *pool_reserve(channel *c, uint32_t len, uint32_t align, uint32_t *off) {
  uint32_t at = (c->pending->poolUsed + align - 1) & ~(align - 1);
  if (grow(c, c->pending->used, at + len) != 0) return NULL;
  simplex_stream_block *b = c->pending;
  memset((uint8_t *)b + b->poolOff + b->poolUsed, 0, at - b->poolUsed);
  b->poolUsed = at + len;
  *off = at;
  return (uint8_t *)b + b->poolOff + at;
}

static int pool_put(channel *c, const void *data, uint32_t len, uint32_t align, uint32_t *off) {
  uint8_t *p = pool_reserve(c, len, align, off);
  if (p == NULL) return -1;
  if (len > 0) memcpy(p, data, len);
  return 0;
}

static simplex_stream_rec *upsert(channel *c, uint16_t op, uint16_t prop, uint16_t size, uint32_t node) {
  uint64_t key = key_of(node, op, prop);
  slot *s = index_find(c, key);
  if (s != NULL) return rec_at(c, s->off);
  simplex_stream_rec *r = append(c, op, size, node);
  if (r == NULL || index_put(c, key, off_of(c, r)) != 0) return NULL;
  return r;
}

static void void_from(channel *c, uint32_t node, uint32_t from) {
  uint32_t end = (uint32_t)sizeof(simplex_stream_block) + c->pending->used;
  for (uint32_t off = from; off < end;) {
    simplex_stream_rec *r = rec_at(c, off);
    if (r->op == SIMPLEX_STREAM_NODE_NEW && r->node != node && ((simplex_stream_new_rec *)r)->parent == node) {
      void_from(c, r->node, off);
    } else if (r->op != SIMPLEX_STREAM_NOP && r->node == node) {
      index_del(c, key_of(node, r->op, prop_of(r)));
      r->op = SIMPLEX_STREAM_NOP;
    }
    off += r->size;
  }
}

static channel *writer(uint32_t id) {
  return id < SIMPLEX_STREAM_STREAMS && streams[id].open ? &streams[id].down : NULL;
}

int simplex_stream_begin(uint32_t id) {
  channel *c = writer(id);
  if (c == NULL) return -1;
  acquire(c);
  c->wasEmpty = c->pending->used == 0;
  return 0;
}

void simplex_stream_end(uint32_t id) {
  channel *c = writer(id);
  if (c == NULL) return;
  bool signal = c->wasEmpty && c->pending->used > 0;
  release(c);
  if (signal) {
    atomic_store(&streams[id].ready, 1);
    pthread_mutex_lock(&wake_lock);
    pthread_cond_broadcast(&wake);
    pthread_mutex_unlock(&wake_lock);
  }
}

simplex_stream_rec *simplex_stream_reserve(uint32_t id, uint32_t node, uint16_t op, uint16_t prop, uint16_t size) {
  channel *c = writer(id);
  if (c == NULL || op < SIMPLEX_STREAM_STYLE || op >= SIMPLEX_STREAM_OPS || size < sizeof(simplex_stream_rec) || size % 8 != 0) return NULL;
  return upsert(c, op, prop, size, node);
}

void *simplex_stream_pool_reserve(uint32_t id, uint32_t len, uint32_t align, uint32_t *off) {
  channel *c = writer(id);
  return c == NULL || align == 0 || (align & (align - 1)) != 0 ? NULL : pool_reserve(c, len, align, off);
}

int simplex_stream_node_new(uint32_t id, uint32_t node, uint16_t kind, uint32_t parent, uint64_t key, uint16_t animation) {
  channel *c = writer(id);
  if (c == NULL || index_find(c, key_of(node, SIMPLEX_STREAM_NODE_NEW, 0)) != NULL) return -1;
  simplex_stream_new_rec *r = (simplex_stream_new_rec *)append(c, SIMPLEX_STREAM_NODE_NEW, sizeof(simplex_stream_new_rec), node);
  if (r == NULL || index_put(c, key_of(node, SIMPLEX_STREAM_NODE_NEW, 0), off_of(c, &r->h)) != 0) return -1;
  r->kind = kind;
  r->animation = animation;
  r->parent = parent;
  r->key = key;
  return 0;
}

int simplex_stream_node_move(uint32_t id, uint32_t node, uint32_t parent, uint64_t key, uint16_t animation) {
  channel *c = writer(id);
  if (c == NULL) return -1;
  uint64_t moveKey = key_of(node, SIMPLEX_STREAM_NODE_MOVE, 0);
  slot *s = index_find(c, moveKey);
  if (s != NULL) {
    simplex_stream_move_rec *was = (simplex_stream_move_rec *)rec_at(c, s->off);
    if (was->parent == parent) {
      was->animation = animation;
      was->key = key;
      return 0;
    }
    index_del(c, moveKey);
    was->h.op = SIMPLEX_STREAM_NOP;
  } else {
    s = index_find(c, key_of(node, SIMPLEX_STREAM_NODE_NEW, 0));
    if (s != NULL && ((simplex_stream_new_rec *)rec_at(c, s->off))->parent == parent) {
      ((simplex_stream_new_rec *)rec_at(c, s->off))->key = key;
      return 0;
    }
  }
  simplex_stream_move_rec *m = (simplex_stream_move_rec *)append(c, SIMPLEX_STREAM_NODE_MOVE, sizeof(simplex_stream_move_rec), node);
  if (m == NULL || index_put(c, moveKey, off_of(c, &m->h)) != 0) return -1;
  m->parent = parent;
  m->animation = animation;
  m->key = key;
  return 0;
}

int simplex_stream_node_drop(uint32_t id, uint32_t node, uint16_t animation) {
  channel *c = writer(id);
  if (c == NULL) return -1;
  slot *s = index_find(c, key_of(node, SIMPLEX_STREAM_NODE_NEW, 0));
  if (s != NULL) {
    void_from(c, node, s->off);
    return 0;
  }
  if (index_find(c, key_of(node, SIMPLEX_STREAM_NODE_DROP, 0)) != NULL) return -1;
  void_from(c, node, (uint32_t)sizeof(simplex_stream_block));
  simplex_stream_drop_rec *d = (simplex_stream_drop_rec *)append(c, SIMPLEX_STREAM_NODE_DROP, sizeof(simplex_stream_drop_rec), node);
  if (d == NULL || index_put(c, key_of(node, SIMPLEX_STREAM_NODE_DROP, 0), off_of(c, &d->h)) != 0) return -1;
  d->animation = animation;
  return 0;
}

int simplex_stream_style(uint32_t id, uint32_t node, uint16_t prop, uint8_t edge, uint8_t unit, float value) {
  channel *c = writer(id);
  if (c == NULL) return -1;
  simplex_stream_style_rec *r = (simplex_stream_style_rec *)upsert(c, SIMPLEX_STREAM_STYLE, (uint16_t)(prop | edge << 8), sizeof(simplex_stream_style_rec), node);
  if (r == NULL) return -1;
  r->prop = prop;
  r->edge = edge;
  r->unit = unit;
  r->value = value;
  return 0;
}

int simplex_stream_paint(uint32_t id, uint32_t node, uint16_t background, uint16_t tint, float radius, float opacity) {
  channel *c = writer(id);
  if (c == NULL) return -1;
  simplex_stream_paint_rec *r = (simplex_stream_paint_rec *)upsert(c, SIMPLEX_STREAM_PAINT, 0, sizeof(simplex_stream_paint_rec), node);
  if (r == NULL) return -1;
  r->background = background;
  r->tint = tint;
  r->radius = radius;
  r->opacity = opacity;
  return 0;
}

int simplex_stream_text(uint32_t id, uint32_t node, const char *utf8, uint32_t len, const simplex_stream_run *runs, uint32_t runCount) {
  channel *c = writer(id);
  uint32_t off, runsOff;
  if (c == NULL || pool_put(c, utf8, len, 1, &off) != 0 || pool_put(c, runs, runCount * (uint32_t)sizeof(simplex_stream_run), 4, &runsOff) != 0) return -1;
  simplex_stream_text_rec *r = (simplex_stream_text_rec *)upsert(c, SIMPLEX_STREAM_TEXT, 0, sizeof(simplex_stream_text_rec), node);
  if (r == NULL) return -1;
  r->off = off;
  r->len = len;
  r->runCount = runCount;
  r->runsOff = runsOff;
  return 0;
}

int simplex_stream_a11y(uint32_t id, uint32_t node, uint16_t role, uint16_t actions, const char *label, uint32_t len) {
  channel *c = writer(id);
  uint32_t off;
  if (c == NULL || pool_put(c, label, len, 1, &off) != 0) return -1;
  simplex_stream_a11y_rec *r = (simplex_stream_a11y_rec *)upsert(c, SIMPLEX_STREAM_A11Y, 0, sizeof(simplex_stream_a11y_rec), node);
  if (r == NULL) return -1;
  r->role = role;
  r->actions = actions;
  r->labelOff = off;
  r->labelLen = len;
  return 0;
}

int simplex_stream_input(uint32_t id, uint32_t node, uint32_t tap, uint32_t longPress) {
  channel *c = writer(id);
  if (c == NULL) return -1;
  simplex_stream_input_rec *r = (simplex_stream_input_rec *)upsert(c, SIMPLEX_STREAM_INPUT, 0, sizeof(simplex_stream_input_rec), node);
  if (r == NULL) return -1;
  r->tap = tap;
  r->longPress = longPress;
  return 0;
}

int simplex_stream_list(uint32_t id, uint32_t node, uint32_t count, uint32_t from, uint32_t to) {
  channel *c = writer(id);
  if (c == NULL) return -1;
  simplex_stream_list_rec *r = (simplex_stream_list_rec *)upsert(c, SIMPLEX_STREAM_LIST, 0, sizeof(simplex_stream_list_rec), node);
  if (r == NULL) return -1;
  r->count = count;
  r->from = from;
  r->to = to;
  return 0;
}

static simplex_stream_block *take(stream *st, channel *c) {
  acquire(c);
  simplex_stream_block *b = c->pending, *spare = atomic_load(&c->spare);
  if (b->used == 0 || spare == NULL) {
    release(c);
    return NULL;
  }
  atomic_store(&c->spare, NULL);
  c->pending = spare;
  b->seq = ++c->seq;
  if (c->merging) index_reset(c);
  if (c == &st->down) atomic_store(&st->ready, 0);
  release(c);
  return b;
}

simplex_stream_block *simplex_stream_take(uint32_t id) {
  return id < SIMPLEX_STREAM_STREAMS && streams[id].open ? take(&streams[id], &streams[id].down) : NULL;
}

simplex_stream_block *simplex_stream_take_events(uint32_t id) {
  return id < SIMPLEX_STREAM_STREAMS && streams[id].open ? take(&streams[id], &streams[id].up) : NULL;
}

void simplex_stream_return(simplex_stream_block *b) {
  if (b == NULL || b->stream >= SIMPLEX_STREAM_STREAMS) return;
  stream *st = &streams[b->stream];
  channel *c = b->flags & SIMPLEX_STREAM_F_EVENTS ? &st->up : &st->down;
  b->used = 0;
  b->poolUsed = 0;
  b->opened = 0;
  atomic_store(&c->spare, b);
}

int simplex_stream_wait(const uint32_t *ids, uint32_t n, int64_t timeoutNs) {
  pthread_once(&wake_once, init_wake);
  struct timespec deadline;
  clock_gettime(WAKE_CLOCK, &deadline);
  deadline.tv_sec += (time_t)(timeoutNs / 1000000000);
  deadline.tv_nsec += (long)(timeoutNs % 1000000000);
  if (deadline.tv_nsec >= 1000000000) {
    deadline.tv_sec++;
    deadline.tv_nsec -= 1000000000;
  }
  int ready = 0;
  pthread_mutex_lock(&wake_lock);
  for (;;) {
    for (uint32_t i = 0; i < n && !ready; i++) ready = ids[i] < SIMPLEX_STREAM_STREAMS && atomic_load(&streams[ids[i]].ready);
    if (ready || pthread_cond_timedwait(&wake, &wake_lock, &deadline) == ETIMEDOUT) break;
  }
  pthread_mutex_unlock(&wake_lock);
  return ready;
}

int simplex_stream_event(uint32_t id, const void *rec, uint32_t size) {
  if (id >= SIMPLEX_STREAM_STREAMS || !streams[id].open || size < sizeof(simplex_stream_rec) || size % 8 != 0 || size > 0xffff) return -1;
  channel *c = &streams[id].up;
  const simplex_stream_rec *e = rec;
  acquire(c);
  simplex_stream_rec *r = append(c, e->op, (uint16_t)size, e->node);
  if (r != NULL) {
    memcpy(r, rec, size);
    r->size = (uint16_t)size;
  }
  release(c);
  return r != NULL ? 0 : -1;
}

const simplex_stream_rec *simplex_stream_first(const simplex_stream_block *b) {
  return b->used > 0 ? (const simplex_stream_rec *)((const uint8_t *)b + sizeof(simplex_stream_block)) : NULL;
}

const simplex_stream_rec *simplex_stream_next(const simplex_stream_block *b, const simplex_stream_rec *r) {
  uint32_t off = (uint32_t)((const uint8_t *)r - (const uint8_t *)b) + r->size;
  return off < sizeof(simplex_stream_block) + b->used ? (const simplex_stream_rec *)((const uint8_t *)b + off) : NULL;
}

const char *simplex_stream_pool(const simplex_stream_block *b, uint32_t off) {
  return (const char *)b + b->poolOff + off;
}
