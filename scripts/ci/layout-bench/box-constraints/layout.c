#include "layout.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  float min[2], max[2], base[2];
} bc_limits;

typedef struct {
  bc_style style;
  void *text;
  int parent, first, last, next;
  bool dirty, fresh;
  bc_limits limits;
  float lo[2], hi[2], size[2], pos[2], final[2];
  bc_frame frame;
} bc_node;

struct bc_tree {
  bc_measure measure;
  bc_node *nodes;
  int count, capacity;
};

static float bound(float value, float lo, float hi) {
  return fmaxf(lo, fminf(value, hi));
}

static float resolve(bc_length length, float base, float fallback) {
  switch (length.unit) {
    case BC_POINTS:
      return length.value;
    case BC_PERCENT:
      return isfinite(base) ? length.value * base * 0.01f : fallback;
    default:
      return fallback;
  }
}

static float margins(const bc_style *s, int axis) {
  return s->margin[axis] + s->margin[axis + 2];
}

static bool fills(const bc_style *s, int cross) {
  return s->align == BC_STRETCH && s->size[cross].unit == BC_AUTO;
}

static void measure(bc_tree *t, int i, const bc_limits *limits);

static void measure_child(bc_tree *t, int k, int m, float main_lo, float main_hi, const bc_limits *inner) {
  const bc_style *s = &t->nodes[k].style;
  int c = 1 - m;
  bc_limits limits = {{0, 0}, {0, 0}, {inner->base[BC_X], inner->base[BC_Y]}};
  limits.min[m] = fmaxf(0, main_lo - margins(s, m));
  limits.max[m] = fmaxf(0, main_hi - margins(s, m));
  limits.max[c] = fmaxf(0, inner->max[c] - margins(s, c));
  limits.min[c] = fills(s, c) && inner->min[c] == inner->max[c] ? limits.max[c] : 0;
  measure(t, k, &limits);
}

static void extend(float content[2], const bc_node *n, int m) {
  int c = 1 - m;
  content[m] += n->size[m] + margins(&n->style, m);
  content[c] = fmaxf(content[c], n->size[c] + margins(&n->style, c));
}

static void measure_children(bc_tree *t, int i, const bc_limits *inner, float content[2]) {
  const bc_style *s = &t->nodes[i].style;
  int m = s->direction == BC_ROW ? BC_X : BC_Y, c = 1 - m, count = 0;
  float weights = 0;
  for (int k = t->nodes[i].first; k >= 0; k = t->nodes[k].next) {
    const bc_style *cs = &t->nodes[k].style;
    count += !cs->overlay;
    weights += cs->overlay || cs->flex == BC_RIGID ? 0 : cs->weight;
  }
  float gaps = count > 1 ? s->gap * (count - 1) : 0, rest = inner->max[m] - gaps;
  content[m] = gaps;
  content[c] = 0;
  for (int k = t->nodes[i].first; k >= 0; k = t->nodes[k].next) {
    bc_node *child = &t->nodes[k];
    if (child->style.overlay || child->style.flex != BC_RIGID) continue;
    measure_child(t, k, m, 0, rest, inner);
    rest -= child->size[m] + margins(&child->style, m);
    extend(content, child, m);
  }
  for (int k = t->nodes[i].first; k >= 0; k = t->nodes[k].next) {
    bc_node *child = &t->nodes[k];
    if (child->style.overlay || child->style.flex == BC_RIGID) continue;
    float share = child->style.weight > 0 ? fmaxf(rest, 0) * child->style.weight / weights : 0;
    measure_child(t, k, m, child->style.flex == BC_GROW && isfinite(share) ? share : 0, share, inner);
    extend(content, child, m);
  }
}

static void measure(bc_tree *t, int i, const bc_limits *limits) {
  bc_node *n = &t->nodes[i];
  if (!n->dirty && memcmp(&n->limits, limits, sizeof *limits) == 0) return;
  const bc_style *s = &n->style;
  n->limits = *limits;
  n->dirty = false;
  n->fresh = true;
  for (int a = 0; a < 2; a++) {
    float lo = resolve(s->min[a], limits->base[a], 0);
    float hi = resolve(s->max[a], limits->base[a], INFINITY);
    float fixed = resolve(s->size[a], limits->base[a], NAN);
    n->lo[a] = bound(isnan(fixed) ? limits->min[a] : fixed, lo, hi);
    n->hi[a] = isnan(fixed) ? bound(limits->max[a], lo, hi) : n->lo[a];
  }
  if (s->ratio > 0) {
    if (n->lo[BC_X] < n->hi[BC_X] && n->lo[BC_Y] == n->hi[BC_Y]) {
      n->lo[BC_X] = n->hi[BC_X] = bound(n->hi[BC_Y] * s->ratio, n->lo[BC_X], n->hi[BC_X]);
    } else if (isfinite(n->hi[BC_X])) {
      n->lo[BC_X] = n->hi[BC_X];
      n->lo[BC_Y] = n->hi[BC_Y] = bound(n->hi[BC_X] / s->ratio, n->lo[BC_Y], n->hi[BC_Y]);
    }
  }
  float pad[2], content[2];
  bc_limits inner;
  for (int a = 0; a < 2; a++) {
    pad[a] = s->padding[a] + s->padding[a + 2];
    inner.min[a] = fmaxf(0, n->lo[a] - pad[a]);
    inner.max[a] = inner.base[a] = fmaxf(0, n->hi[a] - pad[a]);
  }
  if (n->text) {
    bc_mode mode = inner.min[BC_X] == inner.max[BC_X] ? BC_EXACTLY : isfinite(inner.max[BC_X]) ? BC_AT_MOST : BC_UNBOUNDED;
    bc_size measured = t->measure(n->text, inner.max[BC_X], mode);
    content[BC_X] = measured.width;
    content[BC_Y] = measured.height;
  } else {
    measure_children(t, i, &inner, content);
  }
  for (int a = 0; a < 2; a++) n->size[a] = bound(content[a] + pad[a], n->lo[a], n->hi[a]);
}

static void place(bc_tree *t, int i, float width, float height);

static float inset_position(const bc_style *s, int a, float container, float size) {
  float lead = resolve(s->inset[a], container, NAN), trail = resolve(s->inset[a + 2], container, NAN);
  if (!isnan(lead)) return lead + s->margin[a];
  if (!isnan(trail)) return container - trail - s->margin[a + 2] - size;
  return s->margin[a];
}

static void place_overlay(bc_tree *t, int k, const float container[2]) {
  bc_node *child = &t->nodes[k];
  const bc_style *s = &child->style;
  bc_limits limits;
  for (int a = 0; a < 2; a++) {
    limits.min[a] = 0;
    limits.max[a] = fmaxf(0, container[a] - margins(s, a));
    limits.base[a] = container[a];
  }
  measure(t, k, &limits);
  for (int a = 0; a < 2; a++) child->pos[a] = inset_position(s, a, container[a], child->size[a]);
  place(t, k, child->size[BC_X], child->size[BC_Y]);
}

static void place(bc_tree *t, int i, float width, float height) {
  bc_node *n = &t->nodes[i];
  if (!n->fresh && n->final[BC_X] == width && n->final[BC_Y] == height) return;
  n->fresh = false;
  n->final[BC_X] = width;
  n->final[BC_Y] = height;
  const bc_style *s = &n->style;
  int m = s->direction == BC_ROW ? BC_X : BC_Y, c = 1 - m, count = 0;
  float inner[2] = {width - s->padding[BC_START] - s->padding[BC_END], height - s->padding[BC_TOP] - s->padding[BC_BOTTOM]};
  float free = inner[m];
  for (int k = n->first; k >= 0; k = t->nodes[k].next) {
    const bc_node *child = &t->nodes[k];
    if (child->style.overlay) continue;
    count++;
    free -= child->size[m] + margins(&child->style, m);
  }
  free -= count > 1 ? s->gap * (count - 1) : 0;
  float pos = s->padding[m], step = s->gap;
  if (s->pack == BC_PACK_CENTER) pos += free / 2;
  if (s->pack == BC_PACK_END) pos += free;
  if (s->pack == BC_PACK_BETWEEN && count > 1 && free > 0) step += free / (count - 1);
  for (int k = n->first; k >= 0; k = t->nodes[k].next) {
    bc_node *child = &t->nodes[k];
    const bc_style *cs = &child->style;
    if (cs->overlay) {
      place_overlay(t, k, n->final);
      continue;
    }
    float size[2];
    size[m] = child->size[m];
    size[c] = fills(cs, c) ? bound(inner[c] - margins(cs, c), child->lo[c], child->hi[c]) : child->size[c];
    float space = inner[c] - margins(cs, c) - size[c];
    child->pos[c] = s->padding[c] + cs->margin[c] + (cs->align == BC_ALIGN_CENTER ? space / 2 : cs->align == BC_ALIGN_END ? space : 0);
    child->pos[m] = pos + cs->margin[m];
    pos += margins(cs, m) + size[m] + step;
    place(t, k, size[BC_X], size[BC_Y]);
  }
}

static double grid(double value, bool up, bool down) {
  double whole = floor(value), fraction = value - whole;
  if (fraction < 0.0001) return whole;
  if (fraction > 0.9999 || up) return whole + 1;
  if (down) return whole;
  return whole + (fraction - 0.5 > -0.0001 ? 1 : 0);
}

static float grid_size(double start, double size, bool text) {
  if (text && fabs(round(size) - size) < 0.0001) return (float)round(size);
  return (float)(grid(start + size, text, false) - grid(start, false, text));
}

static void finish(bc_tree *t, int i, double left, double top, float parent_width, bool rtl) {
  bc_node *n = &t->nodes[i];
  bool text = n->text != NULL;
  float x = rtl ? parent_width - n->pos[BC_X] - n->final[BC_X] : n->pos[BC_X];
  double absolute_x = left + x, absolute_y = top + n->pos[BC_Y];
  n->frame.x = (float)grid(x, false, text);
  n->frame.y = (float)grid(n->pos[BC_Y], false, text);
  n->frame.width = grid_size(absolute_x, n->final[BC_X], text);
  n->frame.height = grid_size(absolute_y, n->final[BC_Y], text);
  for (int k = n->first; k >= 0; k = t->nodes[k].next) finish(t, k, absolute_x, absolute_y, n->final[BC_X], rtl);
}

bc_tree *bc_new(bc_measure measure, int capacity) {
  bc_tree *t = calloc(1, sizeof *t);
  if (t == NULL) return NULL;
  t->measure = measure;
  t->nodes = capacity > 0 ? malloc((size_t)capacity * sizeof *t->nodes) : NULL;
  t->capacity = t->nodes != NULL ? capacity : 0;
  return t;
}

void bc_free(bc_tree *t) {
  free(t->nodes);
  free(t);
}

int bc_add(bc_tree *t, int parent, const bc_style *style, void *text) {
  if (t->count == t->capacity) {
    int capacity = t->capacity > 0 ? 2 * t->capacity : 64;
    bc_node *nodes = realloc(t->nodes, (size_t)capacity * sizeof *nodes);
    if (nodes == NULL) return -1;
    t->nodes = nodes;
    t->capacity = capacity;
  }
  int i = t->count++;
  bc_node *n = &t->nodes[i];
  memset(n, 0, sizeof *n);
  n->style = *style;
  n->text = text;
  n->parent = parent;
  n->first = n->last = n->next = -1;
  n->dirty = true;
  if (parent >= 0) {
    bc_node *p = &t->nodes[parent];
    if (p->last >= 0) t->nodes[p->last].next = i;
    else p->first = i;
    p->last = i;
  }
  return i;
}

void bc_dirty(bc_tree *t, int node) {
  for (; node >= 0 && !t->nodes[node].dirty; node = t->nodes[node].parent) t->nodes[node].dirty = true;
}

void bc_layout(bc_tree *t, float width, float height, bool rtl) {
  bc_limits limits = {
      {isfinite(width) ? width : 0, isfinite(height) ? height : 0},
      {width, height},
      {width, height},
  };
  measure(t, 0, &limits);
  place(t, 0, t->nodes[0].size[BC_X], t->nodes[0].size[BC_Y]);
  finish(t, 0, 0, 0, t->nodes[0].final[BC_X], rtl);
}

bc_frame bc_frame_of(const bc_tree *t, int node) {
  return t->nodes[node].frame;
}
