#include <android/log.h>
#include <jni.h>
#include <math.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "gen.h"
#include "simplex_layout.h"
#include "stream.h"

#define STREAM 1
#define POINT_SCALE_UNROUNDED 0x1p32f

void hs_init_with_rtsopts(int *argc, char **argv[]);

extern void __svfscanf(void) {}
extern void __vfwscanf(void) {}
extern void __memset_chk_fail(void) {}
extern void __strcpy_chk_generic(void) {}
extern void __strcat_chk_generic(void) {}
extern void __libc_globals(void) {}
extern void __rel_iplt_start(void) {}

enum { OP_CREATE = 1, OP_DROP, OP_MOVE, OP_FRAME, OP_CHILDREN, OP_PAINT, OP_A11Y, OP_INPUT, OP_LIST };

typedef struct {
  bool live, dirty, shown;
  uint8_t kind;
  float x, y, w, h;
  uint32_t parent;
  uint64_t key;
  uint32_t *kids;
  uint32_t nkids, capKids;
  int32_t role, maxLines;
} node;

static node *nodes;
static uint32_t nnodes;
static uint32_t *dirty;
static uint32_t ndirty, capDirty;
static int32_t *ops;
static uint32_t nops, capOps;
static SimplexLayoutTree *tree;
static float widthDp, pixelDp;
static uint64_t framesEmitted, framesWithinPixel, changeKinds[6], childResizeOnePx;
static float maxChildResizePx;
static jobject side;
static jfloatArray outArr;
static jmethodID mTextStyle, mSetText, mMeasure, mSetLabel, mForget, mPublish;
static atomic_int stopping;
static uint32_t opCounts[SIMPLEX_STREAM_OPS], blocks, measures, layoutErrors, javaErrors;
static uint64_t recordsTotal;

static void log_line(const char *line) {
  __android_log_write(ANDROID_LOG_INFO, "stream", line);
}

static bool live(uint32_t id) {
  return id < nnodes && nodes[id].live;
}

static void ensure(uint32_t id) {
  if (id < nnodes) return;
  uint32_t n = nnodes > 0 ? nnodes : 1024;
  while (n <= id) n *= 2;
  nodes = realloc(nodes, (size_t)n * sizeof *nodes);
  memset(nodes + nnodes, 0, (size_t)(n - nnodes) * sizeof *nodes);
  nnodes = n;
}

static void push(int32_t v) {
  if (nops == capOps) {
    capOps = capOps > 0 ? 2 * capOps : 4096;
    ops = realloc(ops, (size_t)capOps * sizeof *ops);
  }
  ops[nops++] = v;
}

static int32_t bits(float f) {
  int32_t i;
  memcpy(&i, &f, sizeof i);
  return i;
}

static void java_check(JNIEnv *env) {
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    javaErrors++;
  }
}

static void layout_check(SimplexLayoutResult r) {
  if (r != SIMPLEX_LAYOUT_OK) layoutErrors++;
}

static void mark_dirty(uint32_t id) {
  if (nodes[id].dirty) return;
  nodes[id].dirty = true;
  if (ndirty == capDirty) {
    capDirty = capDirty > 0 ? 2 * capDirty : 256;
    dirty = realloc(dirty, (size_t)capDirty * sizeof *dirty);
  }
  dirty[ndirty++] = id;
}

static bool before(uint32_t a, uint32_t b) {
  return nodes[a].key < nodes[b].key || (nodes[a].key == nodes[b].key && a < b);
}

static void kid_add(uint32_t parent, uint32_t id) {
  node *p = &nodes[parent];
  if (p->nkids == p->capKids) {
    p->capKids = p->capKids > 0 ? 2 * p->capKids : 4;
    p->kids = realloc(p->kids, (size_t)p->capKids * sizeof *p->kids);
  }
  uint32_t lo = 0, hi = p->nkids;
  while (lo < hi) {
    uint32_t mid = (lo + hi) / 2;
    if (before(p->kids[mid], id)) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  memmove(p->kids + lo + 1, p->kids + lo, (size_t)(p->nkids - lo) * sizeof *p->kids);
  p->kids[lo] = id;
  p->nkids++;
  mark_dirty(parent);
}

static void kid_remove(uint32_t parent, uint32_t id) {
  node *p = &nodes[parent];
  for (uint32_t i = 0; i < p->nkids; i++) {
    if (p->kids[i] == id) {
      memmove(p->kids + i, p->kids + i + 1, (size_t)(p->nkids - i - 1) * sizeof *p->kids);
      p->nkids--;
      mark_dirty(parent);
      return;
    }
  }
}

static void kill_node(JNIEnv *env, uint32_t id) {
  node *x = &nodes[id];
  for (uint32_t i = 0; i < x->nkids; i++) kill_node(env, x->kids[i]);
  if (x->kind == SIMPLEX_STREAM_KIND_TEXT) {
    (*env)->CallVoidMethod(env, side, mForget, (jint)id);
    java_check(env);
  }
  free(x->kids);
  x->kids = NULL;
  x->nkids = x->capKids = 0;
  x->live = false;
}

static void text_style(JNIEnv *env, uint32_t id) {
  (*env)->CallVoidMethod(env, side, mTextStyle, (jint)id, (jint)nodes[id].role, (jint)nodes[id].maxLines);
  java_check(env);
  layout_check(simplex_layout_text_changed(tree, id));
}

static void apply_style(JNIEnv *env, uint32_t id, const simplex_stream_style_rec *s) {
  SimplexLayoutValue v = {s->unit == SIMPLEX_STREAM_U_PERCENT ? SIMPLEX_LAYOUT_PERCENT : s->unit == SIMPLEX_STREAM_U_AUTO ? SIMPLEX_LAYOUT_AUTO : SIMPLEX_LAYOUT_POINTS, s->value};
  SimplexLayoutEdge edge = (SimplexLayoutEdge)s->edge;
  switch (s->prop) {
    case SIMPLEX_STREAM_S_DIRECTION:
      layout_check(simplex_layout_style_enum(tree, id, SIMPLEX_LAYOUT_S_FLEX_DIRECTION, (int32_t)s->value));
      break;
    case SIMPLEX_STREAM_S_JUSTIFY:
      layout_check(simplex_layout_style_enum(tree, id, SIMPLEX_LAYOUT_S_JUSTIFY, (int32_t)s->value));
      break;
    case SIMPLEX_STREAM_S_ALIGN_ITEMS:
      layout_check(simplex_layout_style_enum(tree, id, SIMPLEX_LAYOUT_S_ALIGN_ITEMS, (int32_t)s->value));
      break;
    case SIMPLEX_STREAM_S_ALIGN_SELF:
      layout_check(simplex_layout_style_enum(tree, id, SIMPLEX_LAYOUT_S_ALIGN_SELF, (int32_t)s->value));
      break;
    case SIMPLEX_STREAM_S_GROW:
      layout_check(simplex_layout_style_float(tree, id, SIMPLEX_LAYOUT_S_GROW, s->value));
      break;
    case SIMPLEX_STREAM_S_SHRINK:
      layout_check(simplex_layout_style_float(tree, id, SIMPLEX_LAYOUT_S_SHRINK, s->value));
      break;
    case SIMPLEX_STREAM_S_WIDTH:
      layout_check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, v));
      break;
    case SIMPLEX_STREAM_S_HEIGHT:
      layout_check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, v));
      break;
    case SIMPLEX_STREAM_S_MIN_WIDTH:
      layout_check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_MIN_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, v));
      break;
    case SIMPLEX_STREAM_S_MIN_HEIGHT:
      layout_check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_MIN_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, v));
      break;
    case SIMPLEX_STREAM_S_MARGIN:
      layout_check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_MARGIN, edge, v));
      break;
    case SIMPLEX_STREAM_S_PADDING:
      layout_check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_PADDING, edge, v));
      break;
    case SIMPLEX_STREAM_S_GAP:
      layout_check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_GAP, SIMPLEX_LAYOUT_EDGE_ALL, v));
      break;
    case SIMPLEX_STREAM_S_TEXT_ROLE:
      nodes[id].role = (int32_t)s->value;
      text_style(env, id);
      break;
    case SIMPLEX_STREAM_S_MAX_LINES:
      nodes[id].maxLines = (int32_t)s->value;
      text_style(env, id);
      break;
    default:
      layoutErrors++;
  }
}

static jbyteArray bytes_of(JNIEnv *env, const char *p, uint32_t len) {
  jbyteArray a = (*env)->NewByteArray(env, (jsize)len);
  (*env)->SetByteArrayRegion(env, a, 0, (jsize)len, (const jbyte *)p);
  return a;
}

static void apply_text(JNIEnv *env, const simplex_stream_block *b, uint32_t id, const simplex_stream_text_rec *t) {
  jbyteArray text = bytes_of(env, simplex_stream_pool(b, t->off), t->len);
  jintArray runs = (*env)->NewIntArray(env, (jsize)(t->runCount * 4));
  const simplex_stream_run *r = (const simplex_stream_run *)simplex_stream_pool(b, t->runsOff);
  for (uint32_t i = 0; i < t->runCount; i++) {
    jint v[4] = {(jint)r[i].start, (jint)r[i].end, r[i].style, r[i].role};
    (*env)->SetIntArrayRegion(env, runs, (jsize)(i * 4), 4, v);
  }
  (*env)->CallVoidMethod(env, side, mSetText, (jint)id, text, runs);
  java_check(env);
  (*env)->DeleteLocalRef(env, text);
  (*env)->DeleteLocalRef(env, runs);
  layout_check(simplex_layout_text_changed(tree, id));
}

static void apply_block(JNIEnv *env, const simplex_stream_block *b, uint32_t *records) {
  for (const simplex_stream_rec *r = simplex_stream_first(b); r != NULL; r = simplex_stream_next(b, r)) {
    if (r->op == SIMPLEX_STREAM_NOP) continue;
    (*records)++;
    if (r->op < SIMPLEX_STREAM_OPS) opCounts[r->op]++;
    uint32_t id = r->node;
    if (r->op != SIMPLEX_STREAM_NODE_NEW && !live(id)) continue;
    switch (r->op) {
      case SIMPLEX_STREAM_NODE_NEW: {
        const simplex_stream_new_rec *n = (const simplex_stream_new_rec *)r;
        ensure(id);
        node *x = &nodes[id];
        free(x->kids);
        memset(x, 0, sizeof *x);
        x->live = true;
        x->kind = (uint8_t)n->kind;
        x->parent = n->parent;
        x->key = n->key;
        layout_check(n->kind == SIMPLEX_STREAM_KIND_TEXT ? simplex_layout_text(tree, id, id) : simplex_layout_box(tree, id));
        if (live(n->parent)) kid_add(n->parent, id);
        push(OP_CREATE);
        push((int32_t)id);
        push(n->kind);
        push((int32_t)n->parent);
        push(n->animation);
        break;
      }
      case SIMPLEX_STREAM_NODE_MOVE: {
        const simplex_stream_move_rec *m = (const simplex_stream_move_rec *)r;
        node *x = &nodes[id];
        if (live(x->parent)) kid_remove(x->parent, id);
        x->parent = m->parent;
        x->key = m->key;
        if (live(m->parent)) kid_add(m->parent, id);
        push(OP_MOVE);
        push((int32_t)id);
        push(m->animation);
        break;
      }
      case SIMPLEX_STREAM_NODE_DROP: {
        if (live(nodes[id].parent)) kid_remove(nodes[id].parent, id);
        layout_check(simplex_layout_remove(tree, id));
        kill_node(env, id);
        push(OP_DROP);
        push((int32_t)id);
        push(((const simplex_stream_drop_rec *)r)->animation);
        break;
      }
      case SIMPLEX_STREAM_STYLE:
        apply_style(env, id, (const simplex_stream_style_rec *)r);
        break;
      case SIMPLEX_STREAM_PAINT: {
        const simplex_stream_paint_rec *p = (const simplex_stream_paint_rec *)r;
        push(OP_PAINT);
        push((int32_t)id);
        push(p->background);
        push(bits(p->radius));
        break;
      }
      case SIMPLEX_STREAM_TEXT:
        apply_text(env, b, id, (const simplex_stream_text_rec *)r);
        break;
      case SIMPLEX_STREAM_A11Y: {
        const simplex_stream_a11y_rec *a = (const simplex_stream_a11y_rec *)r;
        jbyteArray label = bytes_of(env, simplex_stream_pool(b, a->labelOff), a->labelLen);
        (*env)->CallVoidMethod(env, side, mSetLabel, (jint)id, label);
        java_check(env);
        (*env)->DeleteLocalRef(env, label);
        push(OP_A11Y);
        push((int32_t)id);
        push(a->role);
        push(a->actions);
        break;
      }
      case SIMPLEX_STREAM_INPUT: {
        const simplex_stream_input_rec *in = (const simplex_stream_input_rec *)r;
        push(OP_INPUT);
        push((int32_t)id);
        push((int32_t)in->tap);
        push((int32_t)in->longPress);
        break;
      }
      case SIMPLEX_STREAM_LIST: {
        const simplex_stream_list_rec *l = (const simplex_stream_list_rec *)r;
        push(OP_LIST);
        push((int32_t)id);
        push((int32_t)l->count);
        push((int32_t)l->from);
        push((int32_t)l->to);
        break;
      }
    }
  }
}

static void flush_children(void) {
  for (uint32_t i = 0; i < ndirty; i++) {
    node *x = &nodes[dirty[i]];
    x->dirty = false;
    if (!x->live) continue;
    layout_check(simplex_layout_set_children(tree, dirty[i], x->kids, (int32_t)x->nkids));
    push(OP_CHILDREN);
    push((int32_t)dirty[i]);
    push((int32_t)x->nkids);
    for (uint32_t k = 0; k < x->nkids; k++) push((int32_t)x->kids[k]);
  }
  ndirty = 0;
}

static void layout_emit(void) {
  static SimplexLayoutNode *changed;
  static int32_t capChanged;
  if (!live(GEN_ROOT)) return;
  layout_check(simplex_layout_layout(tree, GEN_ROOT, widthDp, INFINITY, SIMPLEX_LAYOUT_LTR));
  int32_t n = simplex_layout_changed(tree, NULL, 0);
  if (n > capChanged) {
    capChanged = n * 2;
    changed = realloc(changed, (size_t)capChanged * sizeof *changed);
  }
  n = simplex_layout_changed(tree, changed, capChanged);
  for (int32_t i = 0; i < n; i++) {
    SimplexLayoutFrame f;
    if (simplex_layout_frame(tree, changed[i], &f) != SIMPLEX_LAYOUT_OK) continue;
    node *x = &nodes[changed[i]];
    float eps = pixelDp / 4;
    if (x->shown && fabsf(f.x - x->x) < eps && fabsf(f.y - x->y) < eps && fabsf(f.width - x->w) < eps && fabsf(f.height - x->h) < eps) {
      framesWithinPixel++;
      continue;
    }
    if (x->shown) {
      bool moved = f.x != x->x || f.y != x->y, resized = f.width != x->w || f.height != x->h;
      int k = x->parent == GEN_ROOT ? 0 : 3;
      if (moved && resized) {
        changeKinds[k + 2]++;
      } else if (resized) {
        changeKinds[k + 1]++;
      } else {
        changeKinds[k]++;
      }
      float d = fmaxf(fabsf(f.width - x->w), fabsf(f.height - x->h)) / pixelDp;
      if (k == 3 && resized && d > maxChildResizePx) maxChildResizePx = d;
      if (k == 3 && resized && d <= 1.01f) childResizeOnePx++;
    }
    x->shown = true;
    x->x = f.x;
    x->y = f.y;
    x->w = f.width;
    x->h = f.height;
    framesEmitted++;
    push(OP_FRAME);
    push((int32_t)changed[i]);
    push(bits(f.x));
    push(bits(f.y));
    push(bits(f.width));
    push(bits(f.height));
  }
}

static SimplexLayoutTextMetrics measure(void *ctx, int64_t textId, float maxWidth, SimplexLayoutWidthMode mode, float scale, SimplexLayoutDirection direction) {
  (void)scale;
  (void)direction;
  JNIEnv *env = ctx;
  measures++;
  (*env)->CallVoidMethod(env, side, mMeasure, (jint)textId, (jfloat)(isfinite(maxWidth) ? maxWidth : -1), (jint)mode);
  java_check(env);
  jfloat o[7];
  (*env)->GetFloatArrayRegion(env, outArr, 0, 7, o);
  SimplexLayoutTextMetrics m = {o[0], o[1], o[2], o[3], o[4], o[5], (int32_t)o[6], SIMPLEX_LAYOUT_LTR};
  return m;
}

static void *start_haskell(void) {
  char *argv[] = {"spike", "+RTS", "-A4m", "-kc4k", "-xn", "-T", "-RTS", NULL};
  int argc = 7;
  char **pargv = argv;
  uint64_t t = simplex_stream_now();
  hs_init_with_rtsopts(&argc, &pargv);
  char line[128];
  snprintf(line, sizeof line, "producer: Haskell, runtime started in %.2f ms, options -A4m -kc4k -xn -T", (simplex_stream_now() - t) / 1e6);
  log_line(line);
  return simplex_gen_hs_start(STREAM, log_line);
}

JNIEXPORT void JNICALL Java_chat_simplex_spike_Native_layoutLoop(JNIEnv *env, jclass cls, jobject sideObj, jfloat density, jfloat width, jboolean haskell) {
  (void)cls;
  side = (*env)->NewGlobalRef(env, sideObj);
  jclass c = (*env)->GetObjectClass(env, side);
  mTextStyle = (*env)->GetMethodID(env, c, "textStyle", "(III)V");
  mSetText = (*env)->GetMethodID(env, c, "setText", "(I[B[I)V");
  mMeasure = (*env)->GetMethodID(env, c, "measure", "(IFI)V");
  mSetLabel = (*env)->GetMethodID(env, c, "setLabel", "(I[B)V");
  mForget = (*env)->GetMethodID(env, c, "forget", "(I)V");
  mPublish = (*env)->GetMethodID(env, c, "publish", "([IJJJIIIJI)V");
  outArr = (*env)->NewGlobalRef(env, (*env)->GetObjectField(env, side, (*env)->GetFieldID(env, c, "out", "[F")));
  widthDp = width;
  pixelDp = 1 / density;
  tree = simplex_layout_tree_new(measure, env, POINT_SCALE_UNROUNDED);
  if (simplex_stream_open(STREAM, 64 * 1024) != 0) {
    log_line("error: the stream did not open");
    return;
  }
  void *hsgen = NULL;
  if (haskell) {
    hsgen = start_haskell();
  } else {
    log_line("producer: C");
    if (simplex_gen_start(STREAM, log_line) != 0) {
      log_line("error: the generator did not start");
      return;
    }
  }
  uint32_t s = STREAM;
  while (!atomic_load(&stopping)) {
    if (!simplex_stream_wait(&s, 1, 100000000)) continue;
    simplex_stream_block *b = simplex_stream_take(STREAM);
    if (b == NULL) continue;
    uint64_t tTake = simplex_stream_now();
    uint32_t records = 0, bytes = b->used + b->poolUsed, seq = b->seq;
    uint64_t opened = b->opened;
    nops = 0;
    measures = 0;
    apply_block(env, b, &records);
    simplex_stream_return(b);
    flush_children();
    uint64_t tApplied = simplex_stream_now();
    layout_emit();
    uint64_t tLaidOut = simplex_stream_now();
    blocks++;
    recordsTotal += records;
    jintArray arr = (*env)->NewIntArray(env, (jsize)nops);
    (*env)->SetIntArrayRegion(env, arr, 0, (jsize)nops, ops);
    (*env)->CallVoidMethod(env, side, mPublish, arr, (jlong)tTake, (jlong)tApplied, (jlong)tLaidOut, (jint)bytes, (jint)records, (jint)seq, (jlong)opened, (jint)measures);
    java_check(env);
    (*env)->DeleteLocalRef(env, arr);
  }
  if (hsgen != NULL) {
    simplex_gen_hs_stop(hsgen);
  } else {
    simplex_gen_stop();
  }
}

JNIEXPORT jint JNICALL Java_chat_simplex_spike_Native_event(JNIEnv *env, jclass cls, jint op, jint node, jint a, jint b) {
  (void)env;
  (void)cls;
  simplex_stream_ev e = {{(uint16_t)op, (uint16_t)sizeof(simplex_stream_ev), (uint32_t)node}, (uint32_t)a, (uint32_t)b};
  return simplex_stream_event(STREAM, &e, sizeof(simplex_stream_ev));
}

JNIEXPORT void JNICALL Java_chat_simplex_spike_Native_stop(JNIEnv *env, jclass cls) {
  (void)env;
  (void)cls;
  atomic_store(&stopping, 1);
}

JNIEXPORT void JNICALL Java_chat_simplex_spike_Native_report(JNIEnv *env, jclass cls) {
  (void)env;
  (void)cls;
  static const char *names[SIMPLEX_STREAM_OPS] = {"NOP", "NODE_NEW", "NODE_MOVE", "NODE_DROP", "STYLE", "PAINT", "TEXT", "A11Y", "INPUT", "FIELD", "HINT", "LIST"};
  char line[512];
  int n = snprintf(line, sizeof line, "records applied in %u blocks, %llu records:", blocks, (unsigned long long)recordsTotal);
  for (int i = 1; i < SIMPLEX_STREAM_OPS && n < (int)sizeof line; i++) n += snprintf(line + n, sizeof line - (size_t)n, " %s=%u", names[i], opCounts[i]);
  log_line(line);
  snprintf(line, sizeof line, "layout errors %u, java errors %u", layoutErrors, javaErrors);
  log_line(line);
  snprintf(line, sizeof line, "frames listed as changed by the engine: emitted %llu, within a quarter pixel of the emitted frame %llu", (unsigned long long)framesEmitted, (unsigned long long)framesWithinPixel);
  log_line(line);
  snprintf(line, sizeof line, "changed frames: rows moved %llu, rows resized %llu, rows moved and resized %llu; descendants moved %llu, resized %llu, moved and resized %llu; descendant resizes of at most one pixel %llu, largest %.2f px",
           (unsigned long long)changeKinds[0], (unsigned long long)changeKinds[1], (unsigned long long)changeKinds[2], (unsigned long long)changeKinds[3],
           (unsigned long long)changeKinds[4], (unsigned long long)changeKinds[5], (unsigned long long)childResizeOnePx, (double)maxChildResizePx);
  log_line(line);
}
