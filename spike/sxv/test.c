#define _POSIX_C_SOURCE 200809L

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "sxv.h"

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
  int count, byOp[SXV_OPS];
  const sxv_rec *last[SXV_OPS];
} census;

static census count(const sxv_block *b) {
  census c;
  memset(&c, 0, sizeof c);
  for (const sxv_rec *r = sxv_first(b); r != NULL; r = sxv_next(b, r)) {
    if (r->op == SXV_NOP) continue;
    c.count++;
    if (r->op < SXV_OPS) {
      c.byOp[r->op]++;
      c.last[r->op] = r;
    }
  }
  return c;
}

static void test_records(void) {
  CHECK(sxv_open(1, 256) == 0);
  CHECK(sxv_take(1) == NULL);
  sxv_run bold = {0, 5, SXV_RUN_BOLD, 0};
  sxv_begin(1);
  CHECK(sxv_node_new(1, 10, SXV_KIND_BOX, 0, 0, SXV_ANIM_NONE) == 0);
  CHECK(sxv_node_new(1, 11, SXV_KIND_TEXT, 10, 7, SXV_ANIM_DEFAULT) == 0);
  CHECK(sxv_node_new(1, 11, SXV_KIND_TEXT, 10, 7, SXV_ANIM_DEFAULT) != 0);
  CHECK(sxv_style(1, 10, SXV_S_PADDING, SXV_E_ALL, SXV_U_POINTS, 8) == 0);
  CHECK(sxv_text(1, 11, "Hello world", 11, &bold, 1) == 0);
  sxv_end(1);
  sxv_block *b = sxv_take(1);
  CHECK(b != NULL);
  CHECK(b->magic == SXV_MAGIC && b->stream == 1 && b->seq == 1 && b->opened != 0);
  census c = count(b);
  CHECK(c.count == 4);
  const sxv_rec *r = sxv_first(b);
  CHECK(r->op == SXV_NODE_NEW && r->node == 10);
  r = sxv_next(b, r);
  CHECK(r->op == SXV_NODE_NEW && r->node == 11 && ((const sxv_new_rec *)r)->parent == 10 && ((const sxv_new_rec *)r)->key == 7);
  const sxv_text_rec *t = (const sxv_text_rec *)c.last[SXV_TEXT];
  CHECK(t->len == 11 && memcmp(sxv_pool(b, t->off), "Hello world", 11) == 0);
  CHECK(t->runCount == 1 && ((const sxv_run *)sxv_pool(b, t->runsOff))->style == SXV_RUN_BOLD);
  sxv_return(b);
  sxv_close(1);
}

static void test_merge(void) {
  CHECK(sxv_open(2, 256) == 0);
  sxv_begin(2);
  sxv_node_new(2, 5, SXV_KIND_TEXT, 1, 1, SXV_ANIM_NONE);
  sxv_end(2);
  sxv_return(sxv_take(2));

  sxv_begin(2);
  sxv_style(2, 5, SXV_S_WIDTH, SXV_E_ALL, SXV_U_POINTS, 10);
  sxv_style(2, 5, SXV_S_MARGIN, SXV_E_TOP, SXV_U_POINTS, 3);
  sxv_style(2, 5, SXV_S_WIDTH, SXV_E_ALL, SXV_U_POINTS, 20);
  sxv_style(2, 5, SXV_S_MARGIN, SXV_E_START, SXV_U_POINTS, 4);
  sxv_text(2, 5, "a", 1, NULL, 0);
  sxv_text(2, 5, "bb", 2, NULL, 0);
  sxv_node_move(2, 5, 1, 9, SXV_ANIM_DEFAULT);
  sxv_node_move(2, 5, 1, 3, SXV_ANIM_DEFAULT);
  sxv_end(2);
  sxv_block *b = sxv_take(2);
  census c = count(b);
  CHECK(c.count == 5);
  CHECK(c.byOp[SXV_STYLE] == 3 && c.byOp[SXV_TEXT] == 1 && c.byOp[SXV_NODE_MOVE] == 1);
  const sxv_text_rec *t = (const sxv_text_rec *)c.last[SXV_TEXT];
  CHECK(t->len == 2 && memcmp(sxv_pool(b, t->off), "bb", 2) == 0);
  CHECK(((const sxv_move_rec *)c.last[SXV_NODE_MOVE])->key == 3);
  const sxv_rec *r = sxv_first(b);
  CHECK(r->op == SXV_STYLE && ((const sxv_style_rec *)r)->value == 20);
  CHECK(b->seq == 2);
  sxv_return(b);

  sxv_begin(2);
  sxv_node_new(2, 6, SXV_KIND_BOX, 1, 50, SXV_ANIM_DEFAULT);
  sxv_node_move(2, 6, 1, 2, SXV_ANIM_DEFAULT);
  sxv_end(2);
  b = sxv_take(2);
  c = count(b);
  CHECK(c.count == 1 && c.byOp[SXV_NODE_NEW] == 1 && ((const sxv_new_rec *)c.last[SXV_NODE_NEW])->key == 2);
  CHECK(b->seq == 3);
  sxv_return(b);
  sxv_close(2);
}

static void test_drop(void) {
  CHECK(sxv_open(3, 256) == 0);
  sxv_begin(3);
  sxv_node_new(3, 20, SXV_KIND_BOX, 1, 1, SXV_ANIM_NONE);
  sxv_end(3);
  sxv_return(sxv_take(3));

  sxv_begin(3);
  sxv_node_new(3, 30, SXV_KIND_BOX, 1, 2, SXV_ANIM_DEFAULT);
  sxv_node_new(3, 31, SXV_KIND_TEXT, 30, 1, SXV_ANIM_NONE);
  sxv_node_new(3, 32, SXV_KIND_BOX, 31, 1, SXV_ANIM_NONE);
  sxv_text(3, 31, "x", 1, NULL, 0);
  sxv_style(3, 30, SXV_S_GROW, SXV_E_ALL, SXV_U_POINTS, 1);
  sxv_style(3, 20, SXV_S_GROW, SXV_E_ALL, SXV_U_POINTS, 1);
  sxv_node_drop(3, 30, SXV_ANIM_DEFAULT);
  sxv_text(3, 20, "kept", 4, NULL, 0);
  sxv_end(3);
  sxv_block *b = sxv_take(3);
  census c = count(b);
  CHECK(c.count == 2 && c.byOp[SXV_STYLE] == 1 && c.byOp[SXV_TEXT] == 1);
  CHECK(c.last[SXV_STYLE]->node == 20 && c.last[SXV_TEXT]->node == 20);
  sxv_return(b);

  sxv_begin(3);
  sxv_text(3, 20, "y", 1, NULL, 0);
  sxv_style(3, 20, SXV_S_GROW, SXV_E_ALL, SXV_U_POINTS, 2);
  sxv_node_new(3, 21, SXV_KIND_TEXT, 20, 1, SXV_ANIM_NONE);
  sxv_node_drop(3, 20, SXV_ANIM_DEFAULT);
  CHECK(sxv_node_drop(3, 20, SXV_ANIM_DEFAULT) != 0);
  sxv_node_new(3, 20, SXV_KIND_BOX, 1, 1, SXV_ANIM_DEFAULT);
  sxv_text(3, 20, "z", 1, NULL, 0);
  sxv_end(3);
  b = sxv_take(3);
  c = count(b);
  CHECK(c.count == 3 && c.byOp[SXV_NODE_DROP] == 1 && c.byOp[SXV_NODE_NEW] == 1 && c.byOp[SXV_TEXT] == 1);
  CHECK(((const sxv_drop_rec *)c.last[SXV_NODE_DROP])->animation == SXV_ANIM_DEFAULT);
  const sxv_rec *r = sxv_first(b);
  while (r->op == SXV_NOP) r = sxv_next(b, r);
  CHECK(r->op == SXV_NODE_DROP);
  sxv_return(b);
  sxv_close(3);
}

static const sxv_rec *first_live(const sxv_block *b, const sxv_rec *r) {
  while (r != NULL && r->op == SXV_NOP) r = sxv_next(b, r);
  return r;
}

static void test_move_parent(void) {
  CHECK(sxv_open(6, 256) == 0);
  sxv_begin(6);
  sxv_node_new(6, 41, SXV_KIND_BOX, 1, 1, SXV_ANIM_NONE);
  sxv_node_new(6, 40, SXV_KIND_BOX, 41, 1, SXV_ANIM_NONE);
  sxv_end(6);
  sxv_return(sxv_take(6));

  sxv_begin(6);
  sxv_node_move(6, 40, 41, 5, SXV_ANIM_DEFAULT);
  sxv_node_new(6, 42, SXV_KIND_BOX, 1, 2, SXV_ANIM_NONE);
  sxv_node_move(6, 40, 42, 6, SXV_ANIM_DEFAULT);
  sxv_node_move(6, 40, 42, 7, SXV_ANIM_NONE);
  sxv_end(6);
  sxv_block *b = sxv_take(6);
  census c = count(b);
  CHECK(c.count == 2 && c.byOp[SXV_NODE_NEW] == 1 && c.byOp[SXV_NODE_MOVE] == 1);
  const sxv_rec *r = first_live(b, sxv_first(b));
  CHECK(r->op == SXV_NODE_NEW && r->node == 42);
  r = first_live(b, sxv_next(b, r));
  const sxv_move_rec *m = (const sxv_move_rec *)r;
  CHECK(r->op == SXV_NODE_MOVE && r->node == 40 && m->parent == 42 && m->key == 7 && m->animation == SXV_ANIM_NONE);
  sxv_return(b);

  sxv_begin(6);
  sxv_node_new(6, 43, SXV_KIND_BOX, 41, 1, SXV_ANIM_NONE);
  sxv_node_move(6, 43, 42, 3, SXV_ANIM_DEFAULT);
  sxv_node_move(6, 43, 41, 4, SXV_ANIM_DEFAULT);
  sxv_end(6);
  b = sxv_take(6);
  c = count(b);
  CHECK(c.count == 2 && c.byOp[SXV_NODE_NEW] == 1 && c.byOp[SXV_NODE_MOVE] == 1);
  m = (const sxv_move_rec *)c.last[SXV_NODE_MOVE];
  CHECK(m->h.node == 43 && m->parent == 41 && m->key == 4);
  sxv_return(b);
  sxv_close(6);
}

static void test_swap(void) {
  CHECK(sxv_open(4, 128) == 0);
  sxv_begin(4);
  sxv_node_new(4, 1, SXV_KIND_BOX, 0, 0, SXV_ANIM_NONE);
  sxv_end(4);
  sxv_block *b1 = sxv_take(4);
  CHECK(b1 != NULL && b1->seq == 1);
  sxv_begin(4);
  sxv_node_new(4, 2, SXV_KIND_BOX, 1, 0, SXV_ANIM_NONE);
  sxv_end(4);
  CHECK(sxv_take(4) == NULL);
  sxv_return(b1);
  sxv_block *b2 = sxv_take(4);
  CHECK(b2 != NULL && b2 != b1 && b2->seq == 2 && count(b2).count == 1 && sxv_first(b2)->node == 2);
  sxv_return(b2);
  CHECK(sxv_take(4) == NULL);

  sxv_begin(4);
  char text[300];
  for (uint32_t i = 0; i < 2000; i++) {
    snprintf(text, sizeof text, "text of node %u, long enough to fill the pool %0200u", i, i);
    sxv_style(4, 100 + i, SXV_S_WIDTH, SXV_E_ALL, SXV_U_POINTS, (float)i);
    sxv_text(4, 100 + i, text, (uint32_t)strlen(text), NULL, 0);
  }
  sxv_end(4);
  sxv_block *b = sxv_take(4);
  census c = count(b);
  CHECK(c.count == 4000);
  int good = 0;
  for (const sxv_rec *r = sxv_first(b); r != NULL; r = sxv_next(b, r)) {
    uint32_t i = r->node - 100;
    snprintf(text, sizeof text, "text of node %u, long enough to fill the pool %0200u", i, i);
    if (r->op == SXV_TEXT) good += memcmp(sxv_pool(b, ((const sxv_text_rec *)r)->off), text, strlen(text)) == 0;
    if (r->op == SXV_STYLE) good += ((const sxv_style_rec *)r)->value == (float)i;
  }
  CHECK(good == 4000);
  sxv_return(b);

  sxv_ev tap = {{SXV_EV_TAP, sizeof(sxv_ev), 7}, 1, 0};
  sxv_ev range = {{SXV_EV_RANGE, sizeof(sxv_ev), 1}, 0, 80};
  CHECK(sxv_event(4, &tap, sizeof tap) == 0);
  CHECK(sxv_event(4, &range, sizeof range) == 0);
  CHECK(sxv_event(4, &range, 12) != 0);
  CHECK(sxv_take(4) == NULL);
  sxv_block *e = sxv_take_events(4);
  CHECK(e != NULL && count(e).count == 2);
  const sxv_rec *r = sxv_first(e);
  CHECK(r->op == SXV_EV_TAP && r->node == 7 && ((const sxv_ev *)r)->a == 1);
  r = sxv_next(e, r);
  CHECK(r->op == SXV_EV_RANGE && ((const sxv_ev *)r)->b == 80);
  sxv_return(e);
  sxv_close(4);
}

enum { TXNS = 200000 };

static void *write_many(void *arg) {
  (void)arg;
  for (uint32_t i = 1; i <= TXNS; i++) {
    sxv_begin(5);
    sxv_style(5, 1, SXV_S_WIDTH, SXV_E_ALL, SXV_U_POINTS, (float)i);
    sxv_text(5, 2, (const char *)&i, sizeof i, NULL, 0);
    sxv_style(5, 3, SXV_S_HEIGHT, SXV_E_ALL, SXV_U_POINTS, (float)i);
    sxv_end(5);
  }
  return NULL;
}

static void test_threads(void) {
  CHECK(sxv_open(5, 256) == 0);
  pthread_t w;
  pthread_create(&w, NULL, write_many, NULL);
  uint32_t id = 5, blocks = 0, torn = 0, last = 0, backwards = 0, seq = 0, gaps = 0;
  while (last < TXNS) {
    if (!sxv_wait(&id, 1, 1000000000)) break;
    sxv_block *b = sxv_take(5);
    if (b == NULL) continue;
    blocks++;
    if (b->seq != seq + 1) gaps++;
    seq = b->seq;
    float width = -1, height = -2;
    uint32_t text = 0;
    for (const sxv_rec *r = sxv_first(b); r != NULL; r = sxv_next(b, r)) {
      if (r->op == SXV_STYLE && r->node == 1) width = ((const sxv_style_rec *)r)->value;
      if (r->op == SXV_STYLE && r->node == 3) height = ((const sxv_style_rec *)r)->value;
      if (r->op == SXV_TEXT) memcpy(&text, sxv_pool(b, ((const sxv_text_rec *)r)->off), sizeof text);
    }
    if (width != height || (float)text != width) torn++;
    if (text <= last) backwards++;
    last = text;
    sxv_return(b);
  }
  pthread_join(w, NULL);
  printf("threads: %u transactions taken in %u blocks\n", TXNS, blocks);
  CHECK(last == TXNS);
  CHECK(torn == 0 && backwards == 0 && gaps == 0);
  CHECK(blocks > 1);
  sxv_close(5);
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
