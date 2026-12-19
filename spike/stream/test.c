#define _POSIX_C_SOURCE 200809L

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "stream.h"

static int failures, checks;

#define CHECK(cond)                                                \
  do {                                                             \
    checks++;                                                      \
    if (!(cond)) {                                                 \
      failures++;                                                  \
      fprintf(stderr, "%s:%d: failed: %s\n", __FILE__, __LINE__, #cond); \
    }                                                              \
  } while (0)

typedef struct {
  int count, byOp[SIMPLEX_STREAM_OPS];
  const simplex_stream_rec *last[SIMPLEX_STREAM_OPS];
} census;

static census count(const simplex_stream_block *b) {
  census c;
  memset(&c, 0, sizeof c);
  for (const simplex_stream_rec *r = simplex_stream_first(b); r != NULL; r = simplex_stream_next(b, r)) {
    if (r->op == SIMPLEX_STREAM_NOP) continue;
    c.count++;
    if (r->op < SIMPLEX_STREAM_OPS) {
      c.byOp[r->op]++;
      c.last[r->op] = r;
    }
  }
  return c;
}

static void test_records(void) {
  CHECK(simplex_stream_open(1, 256) == 0);
  CHECK(simplex_stream_take(1) == NULL);
  simplex_stream_run bold = {0, 5, SIMPLEX_STREAM_RUN_BOLD, 0};
  simplex_stream_begin(1);
  CHECK(simplex_stream_node_new(1, 10, SIMPLEX_STREAM_KIND_BOX, 0, 0, SIMPLEX_STREAM_ANIM_NONE) == 0);
  CHECK(simplex_stream_node_new(1, 11, SIMPLEX_STREAM_KIND_TEXT, 10, 7, SIMPLEX_STREAM_ANIM_DEFAULT) == 0);
  CHECK(simplex_stream_node_new(1, 11, SIMPLEX_STREAM_KIND_TEXT, 10, 7, SIMPLEX_STREAM_ANIM_DEFAULT) != 0);
  CHECK(simplex_stream_style(1, 10, SIMPLEX_STREAM_S_PADDING, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 8) == 0);
  CHECK(simplex_stream_text(1, 11, "Hello world", 11, &bold, 1) == 0);
  simplex_stream_end(1);
  simplex_stream_block *b = simplex_stream_take(1);
  CHECK(b != NULL);
  CHECK(b->magic == SIMPLEX_STREAM_MAGIC && b->stream == 1 && b->seq == 1 && b->opened != 0);
  census c = count(b);
  CHECK(c.count == 4);
  const simplex_stream_rec *r = simplex_stream_first(b);
  CHECK(r->op == SIMPLEX_STREAM_NODE_NEW && r->node == 10);
  r = simplex_stream_next(b, r);
  CHECK(r->op == SIMPLEX_STREAM_NODE_NEW && r->node == 11 && ((const simplex_stream_new_rec *)r)->parent == 10 && ((const simplex_stream_new_rec *)r)->key == 7);
  const simplex_stream_text_rec *t = (const simplex_stream_text_rec *)c.last[SIMPLEX_STREAM_TEXT];
  CHECK(t->len == 11 && memcmp(simplex_stream_pool(b, t->off), "Hello world", 11) == 0);
  CHECK(t->runCount == 1 && ((const simplex_stream_run *)simplex_stream_pool(b, t->runsOff))->style == SIMPLEX_STREAM_RUN_BOLD);
  simplex_stream_return(b);
  simplex_stream_close(1);
}

static void test_merge(void) {
  CHECK(simplex_stream_open(2, 256) == 0);
  simplex_stream_begin(2);
  simplex_stream_node_new(2, 5, SIMPLEX_STREAM_KIND_TEXT, 1, 1, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_end(2);
  simplex_stream_return(simplex_stream_take(2));

  simplex_stream_begin(2);
  simplex_stream_style(2, 5, SIMPLEX_STREAM_S_WIDTH, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 10);
  simplex_stream_style(2, 5, SIMPLEX_STREAM_S_MARGIN, SIMPLEX_STREAM_E_TOP, SIMPLEX_STREAM_U_POINTS, 3);
  simplex_stream_style(2, 5, SIMPLEX_STREAM_S_WIDTH, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 20);
  simplex_stream_style(2, 5, SIMPLEX_STREAM_S_MARGIN, SIMPLEX_STREAM_E_START, SIMPLEX_STREAM_U_POINTS, 4);
  simplex_stream_text(2, 5, "a", 1, NULL, 0);
  simplex_stream_text(2, 5, "bb", 2, NULL, 0);
  simplex_stream_node_move(2, 5, 1, 9, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_node_move(2, 5, 1, 3, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_end(2);
  simplex_stream_block *b = simplex_stream_take(2);
  census c = count(b);
  CHECK(c.count == 5);
  CHECK(c.byOp[SIMPLEX_STREAM_STYLE] == 3 && c.byOp[SIMPLEX_STREAM_TEXT] == 1 && c.byOp[SIMPLEX_STREAM_NODE_MOVE] == 1);
  const simplex_stream_text_rec *t = (const simplex_stream_text_rec *)c.last[SIMPLEX_STREAM_TEXT];
  CHECK(t->len == 2 && memcmp(simplex_stream_pool(b, t->off), "bb", 2) == 0);
  CHECK(((const simplex_stream_move_rec *)c.last[SIMPLEX_STREAM_NODE_MOVE])->key == 3);
  const simplex_stream_rec *r = simplex_stream_first(b);
  CHECK(r->op == SIMPLEX_STREAM_STYLE && ((const simplex_stream_style_rec *)r)->value == 20);
  CHECK(b->seq == 2);
  simplex_stream_return(b);

  simplex_stream_begin(2);
  simplex_stream_node_new(2, 6, SIMPLEX_STREAM_KIND_BOX, 1, 50, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_node_move(2, 6, 1, 2, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_end(2);
  b = simplex_stream_take(2);
  c = count(b);
  CHECK(c.count == 1 && c.byOp[SIMPLEX_STREAM_NODE_NEW] == 1 && ((const simplex_stream_new_rec *)c.last[SIMPLEX_STREAM_NODE_NEW])->key == 2);
  CHECK(b->seq == 3);
  simplex_stream_return(b);
  simplex_stream_close(2);
}

static void test_drop(void) {
  CHECK(simplex_stream_open(3, 256) == 0);
  simplex_stream_begin(3);
  simplex_stream_node_new(3, 20, SIMPLEX_STREAM_KIND_BOX, 1, 1, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_end(3);
  simplex_stream_return(simplex_stream_take(3));

  simplex_stream_begin(3);
  simplex_stream_node_new(3, 30, SIMPLEX_STREAM_KIND_BOX, 1, 2, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_node_new(3, 31, SIMPLEX_STREAM_KIND_TEXT, 30, 1, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_node_new(3, 32, SIMPLEX_STREAM_KIND_BOX, 31, 1, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_text(3, 31, "x", 1, NULL, 0);
  simplex_stream_style(3, 30, SIMPLEX_STREAM_S_GROW, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 1);
  simplex_stream_style(3, 20, SIMPLEX_STREAM_S_GROW, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 1);
  simplex_stream_node_drop(3, 30, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_text(3, 20, "kept", 4, NULL, 0);
  simplex_stream_end(3);
  simplex_stream_block *b = simplex_stream_take(3);
  census c = count(b);
  CHECK(c.count == 2 && c.byOp[SIMPLEX_STREAM_STYLE] == 1 && c.byOp[SIMPLEX_STREAM_TEXT] == 1);
  CHECK(c.last[SIMPLEX_STREAM_STYLE]->node == 20 && c.last[SIMPLEX_STREAM_TEXT]->node == 20);
  simplex_stream_return(b);

  simplex_stream_begin(3);
  simplex_stream_text(3, 20, "y", 1, NULL, 0);
  simplex_stream_style(3, 20, SIMPLEX_STREAM_S_GROW, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 2);
  simplex_stream_node_new(3, 21, SIMPLEX_STREAM_KIND_TEXT, 20, 1, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_node_drop(3, 20, SIMPLEX_STREAM_ANIM_DEFAULT);
  CHECK(simplex_stream_node_drop(3, 20, SIMPLEX_STREAM_ANIM_DEFAULT) != 0);
  simplex_stream_node_new(3, 20, SIMPLEX_STREAM_KIND_BOX, 1, 1, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_text(3, 20, "z", 1, NULL, 0);
  simplex_stream_end(3);
  b = simplex_stream_take(3);
  c = count(b);
  CHECK(c.count == 3 && c.byOp[SIMPLEX_STREAM_NODE_DROP] == 1 && c.byOp[SIMPLEX_STREAM_NODE_NEW] == 1 && c.byOp[SIMPLEX_STREAM_TEXT] == 1);
  CHECK(((const simplex_stream_drop_rec *)c.last[SIMPLEX_STREAM_NODE_DROP])->animation == SIMPLEX_STREAM_ANIM_DEFAULT);
  const simplex_stream_rec *r = simplex_stream_first(b);
  while (r->op == SIMPLEX_STREAM_NOP) r = simplex_stream_next(b, r);
  CHECK(r->op == SIMPLEX_STREAM_NODE_DROP);
  simplex_stream_return(b);
  simplex_stream_close(3);
}

static const simplex_stream_rec *first_live(const simplex_stream_block *b, const simplex_stream_rec *r) {
  while (r != NULL && r->op == SIMPLEX_STREAM_NOP) r = simplex_stream_next(b, r);
  return r;
}

static void test_move_parent(void) {
  CHECK(simplex_stream_open(6, 256) == 0);
  simplex_stream_begin(6);
  simplex_stream_node_new(6, 41, SIMPLEX_STREAM_KIND_BOX, 1, 1, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_node_new(6, 40, SIMPLEX_STREAM_KIND_BOX, 41, 1, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_end(6);
  simplex_stream_return(simplex_stream_take(6));

  simplex_stream_begin(6);
  simplex_stream_node_move(6, 40, 41, 5, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_node_new(6, 42, SIMPLEX_STREAM_KIND_BOX, 1, 2, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_node_move(6, 40, 42, 6, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_node_move(6, 40, 42, 7, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_end(6);
  simplex_stream_block *b = simplex_stream_take(6);
  census c = count(b);
  CHECK(c.count == 2 && c.byOp[SIMPLEX_STREAM_NODE_NEW] == 1 && c.byOp[SIMPLEX_STREAM_NODE_MOVE] == 1);
  const simplex_stream_rec *r = first_live(b, simplex_stream_first(b));
  CHECK(r->op == SIMPLEX_STREAM_NODE_NEW && r->node == 42);
  r = first_live(b, simplex_stream_next(b, r));
  const simplex_stream_move_rec *m = (const simplex_stream_move_rec *)r;
  CHECK(r->op == SIMPLEX_STREAM_NODE_MOVE && r->node == 40 && m->parent == 42 && m->key == 7 && m->animation == SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_return(b);

  simplex_stream_begin(6);
  simplex_stream_node_new(6, 43, SIMPLEX_STREAM_KIND_BOX, 41, 1, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_node_move(6, 43, 42, 3, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_node_move(6, 43, 41, 4, SIMPLEX_STREAM_ANIM_DEFAULT);
  simplex_stream_end(6);
  b = simplex_stream_take(6);
  c = count(b);
  CHECK(c.count == 2 && c.byOp[SIMPLEX_STREAM_NODE_NEW] == 1 && c.byOp[SIMPLEX_STREAM_NODE_MOVE] == 1);
  m = (const simplex_stream_move_rec *)c.last[SIMPLEX_STREAM_NODE_MOVE];
  CHECK(m->h.node == 43 && m->parent == 41 && m->key == 4);
  simplex_stream_return(b);
  simplex_stream_close(6);
}

static void test_swap(void) {
  CHECK(simplex_stream_open(4, 128) == 0);
  simplex_stream_begin(4);
  simplex_stream_node_new(4, 1, SIMPLEX_STREAM_KIND_BOX, 0, 0, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_end(4);
  simplex_stream_block *b1 = simplex_stream_take(4);
  CHECK(b1 != NULL && b1->seq == 1);
  simplex_stream_begin(4);
  simplex_stream_node_new(4, 2, SIMPLEX_STREAM_KIND_BOX, 1, 0, SIMPLEX_STREAM_ANIM_NONE);
  simplex_stream_end(4);
  CHECK(simplex_stream_take(4) == NULL);
  simplex_stream_return(b1);
  simplex_stream_block *b2 = simplex_stream_take(4);
  CHECK(b2 != NULL && b2 != b1 && b2->seq == 2 && count(b2).count == 1 && simplex_stream_first(b2)->node == 2);
  simplex_stream_return(b2);
  CHECK(simplex_stream_take(4) == NULL);

  simplex_stream_begin(4);
  char text[300];
  for (uint32_t i = 0; i < 2000; i++) {
    snprintf(text, sizeof text, "text of node %u, long enough to fill the pool %0200u", i, i);
    simplex_stream_style(4, 100 + i, SIMPLEX_STREAM_S_WIDTH, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, (float)i);
    simplex_stream_text(4, 100 + i, text, (uint32_t)strlen(text), NULL, 0);
  }
  simplex_stream_end(4);
  simplex_stream_block *b = simplex_stream_take(4);
  census c = count(b);
  CHECK(c.count == 4000);
  int good = 0;
  for (const simplex_stream_rec *r = simplex_stream_first(b); r != NULL; r = simplex_stream_next(b, r)) {
    uint32_t i = r->node - 100;
    snprintf(text, sizeof text, "text of node %u, long enough to fill the pool %0200u", i, i);
    if (r->op == SIMPLEX_STREAM_TEXT) good += memcmp(simplex_stream_pool(b, ((const simplex_stream_text_rec *)r)->off), text, strlen(text)) == 0;
    if (r->op == SIMPLEX_STREAM_STYLE) good += ((const simplex_stream_style_rec *)r)->value == (float)i;
  }
  CHECK(good == 4000);
  simplex_stream_return(b);

  simplex_stream_ev tap = {{SIMPLEX_STREAM_EV_TAP, sizeof(simplex_stream_ev), 7}, 1, 0};
  simplex_stream_ev range = {{SIMPLEX_STREAM_EV_RANGE, sizeof(simplex_stream_ev), 1}, 0, 80};
  CHECK(simplex_stream_event(4, &tap, sizeof tap) == 0);
  CHECK(simplex_stream_event(4, &range, sizeof range) == 0);
  CHECK(simplex_stream_event(4, &range, 12) != 0);
  CHECK(simplex_stream_take(4) == NULL);
  simplex_stream_block *e = simplex_stream_take_events(4);
  CHECK(e != NULL && count(e).count == 2);
  const simplex_stream_rec *r = simplex_stream_first(e);
  CHECK(r->op == SIMPLEX_STREAM_EV_TAP && r->node == 7 && ((const simplex_stream_ev *)r)->a == 1);
  r = simplex_stream_next(e, r);
  CHECK(r->op == SIMPLEX_STREAM_EV_RANGE && ((const simplex_stream_ev *)r)->b == 80);
  simplex_stream_return(e);
  simplex_stream_close(4);
}

enum { TXNS = 200000 };

static void *write_many(void *arg) {
  (void)arg;
  for (uint32_t i = 1; i <= TXNS; i++) {
    simplex_stream_begin(5);
    simplex_stream_style(5, 1, SIMPLEX_STREAM_S_WIDTH, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, (float)i);
    simplex_stream_text(5, 2, (const char *)&i, sizeof i, NULL, 0);
    simplex_stream_style(5, 3, SIMPLEX_STREAM_S_HEIGHT, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, (float)i);
    simplex_stream_end(5);
  }
  return NULL;
}

static void test_threads(void) {
  CHECK(simplex_stream_open(5, 256) == 0);
  pthread_t w;
  pthread_create(&w, NULL, write_many, NULL);
  uint32_t id = 5, blocks = 0, torn = 0, last = 0, backwards = 0, seq = 0, gaps = 0;
  while (last < TXNS) {
    if (!simplex_stream_wait(&id, 1, 1000000000)) break;
    simplex_stream_block *b = simplex_stream_take(5);
    if (b == NULL) continue;
    blocks++;
    if (b->seq != seq + 1) gaps++;
    seq = b->seq;
    float width = -1, height = -2;
    uint32_t text = 0;
    for (const simplex_stream_rec *r = simplex_stream_first(b); r != NULL; r = simplex_stream_next(b, r)) {
      if (r->op == SIMPLEX_STREAM_STYLE && r->node == 1) width = ((const simplex_stream_style_rec *)r)->value;
      if (r->op == SIMPLEX_STREAM_STYLE && r->node == 3) height = ((const simplex_stream_style_rec *)r)->value;
      if (r->op == SIMPLEX_STREAM_TEXT) memcpy(&text, simplex_stream_pool(b, ((const simplex_stream_text_rec *)r)->off), sizeof text);
    }
    if (width != height || (float)text != width) torn++;
    if (text <= last) backwards++;
    last = text;
    simplex_stream_return(b);
  }
  pthread_join(w, NULL);
  printf("threads: %u transactions taken in %u blocks\n", TXNS, blocks);
  CHECK(last == TXNS);
  CHECK(torn == 0 && backwards == 0 && gaps == 0);
  CHECK(blocks > 1);
  simplex_stream_close(5);
}

int main(void) {
  test_records();
  test_merge();
  test_drop();
  test_move_parent();
  test_swap();
  test_threads();
  printf("%d checks, %d failures\n", checks, failures);
  return failures == 0 ? 0 : 1;
}
