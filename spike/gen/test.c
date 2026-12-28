#define _POSIX_C_SOURCE 200809L

#include <stdio.h>
#include <string.h>

#include "HsFFI.h"
#include "gen.h"
#include "stream.h"

enum { C_STREAM = 1, HS_STREAM = 2 };

void hs_init_with_rtsopts(int *argc, char **argv[]);

static const char *names[SIMPLEX_STREAM_OPS] = {"NOP", "NODE_NEW", "NODE_MOVE", "NODE_DROP", "STYLE", "PAINT", "TEXT", "A11Y", "INPUT", "FIELD", "HINT", "LIST"};
static uint32_t blocks, records, ops[SIMPLEX_STREAM_OPS], differences, gapBlocks, gapBytes;
static uint64_t bytes;
static void *hs;

static void say(const char *line) {
  printf("%s\n", line);
}

static void first_difference(const char *step, const simplex_stream_block *a, const simplex_stream_block *b) {
  const simplex_stream_rec *x = simplex_stream_first(a), *y = simplex_stream_first(b);
  for (; x != NULL && y != NULL; x = simplex_stream_next(a, x), y = simplex_stream_next(b, y)) {
    if (x->size != y->size || memcmp(x, y, x->size) != 0) {
      printf("%s, block %u: records differ at offset %u: C op %u node %u, Haskell op %u node %u\n", step, blocks, (uint32_t)((const uint8_t *)x - (const uint8_t *)a), x->op, x->node, y->op, y->node);
      return;
    }
  }
  const uint8_t *p = (const uint8_t *)a + a->poolOff, *q = (const uint8_t *)b + b->poolOff;
  uint32_t i = 0;
  while (i < a->poolUsed && i < b->poolUsed && p[i] == q[i]) i++;
  printf("%s, block %u: records %u and %u bytes, pools %u and %u bytes, first pool difference at %u\n", step, blocks, a->used, b->used, a->poolUsed, b->poolUsed, i);
}

static int same_range(const simplex_stream_block *a, const simplex_stream_block *b, uint32_t off, uint32_t len, uint8_t *referenced) {
  if (off + len > a->poolUsed) return 0;
  memset(referenced + off, 1, len);
  return memcmp(simplex_stream_pool(a, off), simplex_stream_pool(b, off), len) == 0;
}

static int same_pool_content(const simplex_stream_block *a, const simplex_stream_block *b) {
  static uint8_t referenced[1 << 22];
  if (a->poolUsed > sizeof referenced) return 0;
  memset(referenced, 0, a->poolUsed);
  int same = 1;
  for (const simplex_stream_rec *r = simplex_stream_first(a); r != NULL; r = simplex_stream_next(a, r)) {
    if (r->op == SIMPLEX_STREAM_TEXT) {
      const simplex_stream_text_rec *t = (const simplex_stream_text_rec *)r;
      same &= same_range(a, b, t->off, t->len, referenced) & same_range(a, b, t->runsOff, t->runCount * (uint32_t)sizeof(simplex_stream_run), referenced);
    } else if (r->op == SIMPLEX_STREAM_A11Y) {
      const simplex_stream_a11y_rec *l = (const simplex_stream_a11y_rec *)r;
      same &= same_range(a, b, l->labelOff, l->labelLen, referenced);
    }
  }
  uint32_t gaps = 0;
  for (uint32_t i = 0; i < a->poolUsed; i++) gaps += !referenced[i] && *simplex_stream_pool(a, i) != *simplex_stream_pool(b, i);
  if (gaps > 0) {
    gapBlocks++;
    gapBytes += gaps;
  }
  return same;
}

static void compare(const char *step) {
  simplex_stream_block *a = simplex_stream_take(C_STREAM), *b = simplex_stream_take(HS_STREAM);
  if (a == NULL && b == NULL) return;
  blocks++;
  if (a == NULL || b == NULL) {
    differences++;
    printf("%s, block %u: only the %s generator wrote a block\n", step, blocks, a != NULL ? "C" : "Haskell");
  } else if (a->used != b->used || a->poolUsed != b->poolUsed || memcmp(simplex_stream_first(a), simplex_stream_first(b), a->used) != 0 || !same_pool_content(a, b)) {
    differences++;
    first_difference(step, a, b);
  } else {
    for (const simplex_stream_rec *r = simplex_stream_first(a); r != NULL; r = simplex_stream_next(a, r)) {
      if (r->op == SIMPLEX_STREAM_NOP) continue;
      records++;
      if (r->op < SIMPLEX_STREAM_OPS) ops[r->op]++;
    }
    bytes += a->used + a->poolUsed;
  }
  simplex_stream_return(a);
  simplex_stream_return(b);
}

static void event(uint16_t op, uint32_t node, uint32_t a, uint32_t b) {
  simplex_stream_ev e = {{op, (uint16_t)sizeof(simplex_stream_ev), node}, a, b};
  simplex_stream_event(C_STREAM, &e, sizeof e);
  simplex_stream_event(HS_STREAM, &e, sizeof e);
}

static void ticks(int n, int every, const char *step) {
  for (int i = 1; i <= n; i++) {
    simplex_gen_tick();
    simplex_gen_hs_tick(hs);
    if (i % every == 0) compare(step);
  }
  compare(step);
}

static uint32_t row(uint32_t c) {
  return 16 + c * 16;
}

int main(void) {
  char *argv[] = {"gen-test", "+RTS", "-A4m", "-kc4k", "-xn", "-RTS", NULL};
  int argc = 6;
  char **pargv = argv;
  hs_init_with_rtsopts(&argc, &pargv);
  if (simplex_stream_open(C_STREAM, 64 * 1024) != 0 || simplex_stream_open(HS_STREAM, 64 * 1024) != 0) return 2;
  simplex_gen_init(C_STREAM, say);
  hs = simplex_gen_hs_new(HS_STREAM, say);
  simplex_gen_open();
  simplex_gen_hs_open(hs);
  compare("open");
  for (uint32_t to = 80; to <= 280; to += 40) {
    event(SIMPLEX_STREAM_EV_RANGE, GEN_ROOT, 0, to);
    ticks(1, 1, "range");
  }
  event(SIMPLEX_STREAM_EV_COMMAND, 0, GEN_CMD_BURST, 0);
  ticks(100, 1, "burst, a block per change");
  event(SIMPLEX_STREAM_EV_COMMAND, 0, GEN_CMD_BURST, 0);
  ticks(100, 7, "burst, changes merged in blocks of 7 ticks");
  event(SIMPLEX_STREAM_EV_COMMAND, 0, GEN_CMD_CHURN, 0);
  ticks(400, 10, "churn, a block per change");
  event(SIMPLEX_STREAM_EV_COMMAND, 0, GEN_CMD_CHURN, 0);
  ticks(400, 30, "churn, changes merged in blocks of 30 ticks");
  uint32_t taps[] = {0, 7, 14, 21, 300, 5000};
  for (size_t i = 0; i < sizeof taps / sizeof taps[0]; i++) {
    event(SIMPLEX_STREAM_EV_TAP, row(taps[i]), GEN_ACTION_OPEN, 0);
    ticks(1, 1, "tap");
  }
  event(SIMPLEX_STREAM_EV_TAP, 5, GEN_ACTION_OPEN, 0);
  event(SIMPLEX_STREAM_EV_ACTION, row(28), GEN_A11Y_READ, 0);
  event(SIMPLEX_STREAM_EV_ACTION, row(35), GEN_A11Y_DELETE, 0);
  event(SIMPLEX_STREAM_EV_ACTION, row(42), GEN_A11Y_PIN, 0);
  event(SIMPLEX_STREAM_EV_ACTION, row(500), GEN_A11Y_PIN, 0);
  event(SIMPLEX_STREAM_EV_ACTION, row(600), GEN_A11Y_DELETE, 0);
  event(SIMPLEX_STREAM_EV_ACTION, row(35), GEN_A11Y_PIN, 0);
  ticks(1, 1, "accessibility actions");
  event(SIMPLEX_STREAM_EV_RANGE, GEN_ROOT, 0, 2000);
  ticks(1, 1, "range to the end");
  event(SIMPLEX_STREAM_EV_COMMAND, 0, GEN_CMD_BURST, 0);
  event(SIMPLEX_STREAM_EV_COMMAND, 0, GEN_CMD_CHURN, 0);
  ticks(400, 3, "burst and churn together");
  event(SIMPLEX_STREAM_EV_COMMAND, 0, GEN_CMD_REPORT, 0);
  ticks(1, 1, "report");
  printf("blocks compared %u, records %u:", blocks, records);
  for (int op = 1; op < SIMPLEX_STREAM_OPS; op++) printf(" %s=%u", names[op], ops[op]);
  printf("; bytes %llu; blocks that differ %u; blocks with differing pool bytes that no record references %u, %u bytes\n", (unsigned long long)bytes, differences, gapBlocks, gapBytes);
  hs_exit();
  return differences == 0 && blocks > 0 ? 0 : 1;
}
