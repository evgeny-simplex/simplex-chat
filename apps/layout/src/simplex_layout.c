#include "simplex_layout.h"

#include <math.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#include "layout.h"

typedef struct {
  SimplexLayoutTree *tree;
  int64_t id;
  float width, scale;
  SimplexLayoutWidthMode mode;
  bool measured;
} SimplexLayoutText;

typedef struct {
  SimplexLayoutNode id;
  bool live;
  SimplexLayoutAlign items, self;
  SimplexLayoutTextWidth text_width;
  simplex_box_length basis;
  SimplexLayoutText *text;
  uint32_t mark;
} SimplexLayoutEntry;

typedef struct {
  SimplexLayoutNode id;
  int index;
} SimplexLayoutSlot;

struct SimplexLayoutTree {
  simplex_box_tree *engine;
  SimplexLayoutMeasure measure;
  void *ctx;
  SimplexLayoutDirection direction;
  SimplexLayoutEntry *entries;
  int nentries;
  SimplexLayoutSlot *slots;
  int nslots, used;
  uint32_t stamp;
};

static uint32_t hash(SimplexLayoutNode id) {
  uint32_t h = id;
  h ^= h >> 16;
  h *= 0x7feb352dU;
  h ^= h >> 15;
  h *= 0x846ca68bU;
  h ^= h >> 16;
  return h;
}

static int find(const SimplexLayoutTree *t, SimplexLayoutNode id) {
  if (t->nslots == 0) return -1;
  uint32_t mask = (uint32_t)t->nslots - 1;
  for (uint32_t s = hash(id) & mask;; s = (s + 1) & mask) {
    if (t->slots[s].index < 0) return -1;
    if (t->slots[s].id == id) return t->slots[s].index;
  }
}

static void put(SimplexLayoutSlot *slots, int nslots, SimplexLayoutNode id, int index) {
  uint32_t mask = (uint32_t)nslots - 1, s = hash(id) & mask;
  while (slots[s].index >= 0) s = (s + 1) & mask;
  slots[s].id = id;
  slots[s].index = index;
}

static bool insert(SimplexLayoutTree *t, SimplexLayoutNode id, int index) {
  if (2 * (t->used + 1) > t->nslots) {
    int nslots = t->nslots > 0 ? 2 * t->nslots : 64;
    SimplexLayoutSlot *slots = malloc((size_t)nslots * sizeof *slots);
    if (slots == NULL) return false;
    for (int s = 0; s < nslots; s++) slots[s].index = -1;
    for (int s = 0; s < t->nslots; s++) {
      if (t->slots[s].index >= 0) put(slots, nslots, t->slots[s].id, t->slots[s].index);
    }
    free(t->slots);
    t->slots = slots;
    t->nslots = nslots;
  }
  put(t->slots, t->nslots, id, index);
  t->used++;
  return true;
}

static void erase(SimplexLayoutTree *t, SimplexLayoutNode id) {
  uint32_t mask = (uint32_t)t->nslots - 1, hole = hash(id) & mask;
  while (t->slots[hole].index < 0 || t->slots[hole].id != id) hole = (hole + 1) & mask;
  for (uint32_t j = (hole + 1) & mask; t->slots[j].index >= 0; j = (j + 1) & mask) {
    uint32_t home = hash(t->slots[j].id) & mask;
    if (((j - home) & mask) >= ((j - hole) & mask)) {
      t->slots[hole] = t->slots[j];
      hole = j;
    }
  }
  t->slots[hole].index = -1;
  t->used--;
}

static bool reserve(SimplexLayoutTree *t, int count) {
  if (count <= t->nentries) return true;
  int nentries = t->nentries > 0 ? 2 * t->nentries : 64;
  while (nentries < count) nentries *= 2;
  SimplexLayoutEntry *entries = realloc(t->entries, (size_t)nentries * sizeof *entries);
  if (entries == NULL) return false;
  memset(entries + t->nentries, 0, (size_t)(nentries - t->nentries) * sizeof *entries);
  t->entries = entries;
  t->nentries = nentries;
  return true;
}

static uint32_t next_stamp(SimplexLayoutTree *t) {
  if (++t->stamp == 0) {
    for (int i = 0; i < t->nentries; i++) t->entries[i].mark = 0;
    t->stamp = 1;
  }
  return t->stamp;
}

static simplex_box_metrics measure_text(void *text, float width, simplex_box_mode mode, float scale) {
  SimplexLayoutText *x = text;
  SimplexLayoutTree *t = x->tree;
  x->width = width;
  x->mode = (SimplexLayoutWidthMode)mode;
  x->scale = scale;
  x->measured = true;
  SimplexLayoutTextMetrics m = t->measure(t->ctx, x->id, width, x->mode, scale, t->direction);
  simplex_box_metrics r = {m.width, m.height, m.firstBaseline, m.lastBaseline, m.lastLineEnd, m.longestLine, m.lineCount, m.direction == SIMPLEX_LAYOUT_RTL};
  return r;
}

static simplex_box_frame no_range(void *text, float width, float scale, int from, int to) {
  (void)text;
  (void)width;
  (void)scale;
  (void)from;
  (void)to;
  simplex_box_frame none = {0, 0, 0, 0};
  return none;
}

SimplexLayoutTree *simplex_layout_tree_new(SimplexLayoutMeasure measure, void *ctx, float pointScale) {
  if (measure == NULL || !isfinite(pointScale) || pointScale <= 0) return NULL;
  SimplexLayoutTree *t = calloc(1, sizeof *t);
  if (t == NULL) return NULL;
  t->engine = simplex_box_new(measure_text, no_range, 0);
  if (t->engine == NULL) {
    free(t);
    return NULL;
  }
  simplex_box_set_point_scale(t->engine, pointScale);
  t->measure = measure;
  t->ctx = ctx;
  return t;
}

void simplex_layout_tree_free(SimplexLayoutTree *t) {
  if (t == NULL) return;
  for (int i = 0; i < t->nentries; i++) {
    if (t->entries[i].live) free(t->entries[i].text);
  }
  simplex_box_free(t->engine);
  free(t->entries);
  free(t->slots);
  free(t);
}

static SimplexLayoutResult add_node(SimplexLayoutTree *t, SimplexLayoutNode id, SimplexLayoutText *text) {
  if (find(t, id) >= 0) return SIMPLEX_LAYOUT_BAD_ARG;
  simplex_box_style style = simplex_box_default_style();
  int i = simplex_box_add(t->engine, -1, &style, text);
  if (i < 0) return SIMPLEX_LAYOUT_BAD_TREE;
  if (!reserve(t, i + 1) || !insert(t, id, i)) {
    simplex_box_remove(t->engine, i);
    return SIMPLEX_LAYOUT_BAD_TREE;
  }
  SimplexLayoutEntry *e = &t->entries[i];
  memset(e, 0, sizeof *e);
  e->id = id;
  e->live = true;
  e->items = SIMPLEX_LAYOUT_ALIGN_STRETCH;
  e->self = SIMPLEX_LAYOUT_ALIGN_AUTO;
  e->text_width = SIMPLEX_LAYOUT_TEXT_CSS;
  e->basis = style.basis;
  e->text = text;
  return SIMPLEX_LAYOUT_OK;
}

SimplexLayoutResult simplex_layout_box(SimplexLayoutTree *t, SimplexLayoutNode node) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  return add_node(t, node, NULL);
}

SimplexLayoutResult simplex_layout_text(SimplexLayoutTree *t, SimplexLayoutNode node, int64_t textId) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  if (find(t, node) >= 0) return SIMPLEX_LAYOUT_BAD_ARG;
  SimplexLayoutText *text = calloc(1, sizeof *text);
  if (text == NULL) return SIMPLEX_LAYOUT_BAD_TREE;
  text->tree = t;
  text->id = textId;
  SimplexLayoutResult result = add_node(t, node, text);
  if (result != SIMPLEX_LAYOUT_OK) free(text);
  return result;
}

static simplex_box_align engine_align(SimplexLayoutAlign align) {
  switch (align) {
    case SIMPLEX_LAYOUT_ALIGN_START:
      return SIMPLEX_BOX_ALIGN_START;
    case SIMPLEX_LAYOUT_ALIGN_CENTER:
      return SIMPLEX_BOX_ALIGN_CENTER;
    case SIMPLEX_LAYOUT_ALIGN_END:
      return SIMPLEX_BOX_ALIGN_END;
    default:
      return SIMPLEX_BOX_STRETCH;
  }
}

static void apply(SimplexLayoutTree *t, int i) {
  const SimplexLayoutEntry *e = &t->entries[i];
  int parent = simplex_box_parent(t->engine, i);
  SimplexLayoutAlign align = e->self != SIMPLEX_LAYOUT_ALIGN_AUTO ? e->self : parent >= 0 ? t->entries[parent].items : SIMPLEX_LAYOUT_ALIGN_STRETCH;
  simplex_box_style s = simplex_box_style_of(t->engine, i);
  s.align = engine_align(align);
  s.longest = e->text_width == SIMPLEX_LAYOUT_TEXT_FIT;
  s.basis = e->basis;
  if (e->basis.unit == SIMPLEX_BOX_AUTO && e->text_width == SIMPLEX_LAYOUT_TEXT_FIT) s.basis.unit = SIMPLEX_BOX_FIT;
  simplex_box_set_style(t->engine, i, &s);
}

static void apply_children(SimplexLayoutTree *t, int i) {
  for (int k = simplex_box_first(t->engine, i); k >= 0; k = simplex_box_next(t->engine, k)) apply(t, k);
}

SimplexLayoutResult simplex_layout_style_enum(SimplexLayoutTree *t, SimplexLayoutNode node, SimplexLayoutEnumStyle style, int32_t value) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, node);
  if (i < 0) return SIMPLEX_LAYOUT_NO_NODE;
  SimplexLayoutEntry *e = &t->entries[i];
  simplex_box_style s = simplex_box_style_of(t->engine, i);
  switch (style) {
    case SIMPLEX_LAYOUT_S_FLEX_DIRECTION:
      if (value != SIMPLEX_LAYOUT_FLEX_COLUMN && value != SIMPLEX_LAYOUT_FLEX_ROW) return SIMPLEX_LAYOUT_BAD_ARG;
      s.direction = value == SIMPLEX_LAYOUT_FLEX_ROW ? SIMPLEX_BOX_ROW : SIMPLEX_BOX_COLUMN;
      break;
    case SIMPLEX_LAYOUT_S_WRAP:
      if (value != SIMPLEX_LAYOUT_NO_WRAP && value != SIMPLEX_LAYOUT_WRAP) return SIMPLEX_LAYOUT_BAD_ARG;
      s.wrap = value == SIMPLEX_LAYOUT_WRAP;
      break;
    case SIMPLEX_LAYOUT_S_JUSTIFY:
      if (value < SIMPLEX_LAYOUT_JUSTIFY_START || value > SIMPLEX_LAYOUT_JUSTIFY_SPACE_BETWEEN) return SIMPLEX_LAYOUT_BAD_ARG;
      s.pack = value == SIMPLEX_LAYOUT_JUSTIFY_CENTER ? SIMPLEX_BOX_PACK_CENTER : value == SIMPLEX_LAYOUT_JUSTIFY_END ? SIMPLEX_BOX_PACK_END : value == SIMPLEX_LAYOUT_JUSTIFY_SPACE_BETWEEN ? SIMPLEX_BOX_PACK_BETWEEN : SIMPLEX_BOX_PACK_START;
      break;
    case SIMPLEX_LAYOUT_S_ALIGN_ITEMS:
      if (value < SIMPLEX_LAYOUT_ALIGN_STRETCH || value > SIMPLEX_LAYOUT_ALIGN_END) return SIMPLEX_LAYOUT_BAD_ARG;
      e->items = (SimplexLayoutAlign)value;
      apply_children(t, i);
      return SIMPLEX_LAYOUT_OK;
    case SIMPLEX_LAYOUT_S_ALIGN_SELF:
      if (value < SIMPLEX_LAYOUT_ALIGN_AUTO || value > SIMPLEX_LAYOUT_ALIGN_END) return SIMPLEX_LAYOUT_BAD_ARG;
      e->self = (SimplexLayoutAlign)value;
      apply(t, i);
      return SIMPLEX_LAYOUT_OK;
    case SIMPLEX_LAYOUT_S_POSITION_TYPE:
      if (value != SIMPLEX_LAYOUT_POSITION_RELATIVE && value != SIMPLEX_LAYOUT_POSITION_ABSOLUTE) return SIMPLEX_LAYOUT_BAD_ARG;
      s.overlay = value == SIMPLEX_LAYOUT_POSITION_ABSOLUTE;
      break;
    case SIMPLEX_LAYOUT_S_TEXT_WIDTH:
      if (e->text == NULL || (value != SIMPLEX_LAYOUT_TEXT_CSS && value != SIMPLEX_LAYOUT_TEXT_FIT)) return SIMPLEX_LAYOUT_BAD_ARG;
      e->text_width = (SimplexLayoutTextWidth)value;
      apply(t, i);
      return SIMPLEX_LAYOUT_OK;
    default:
      return SIMPLEX_LAYOUT_BAD_ARG;
  }
  simplex_box_set_style(t->engine, i, &s);
  return SIMPLEX_LAYOUT_OK;
}

SimplexLayoutResult simplex_layout_style_float(SimplexLayoutTree *t, SimplexLayoutNode node, SimplexLayoutFloatStyle style, float value) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, node);
  if (i < 0) return SIMPLEX_LAYOUT_NO_NODE;
  if (!isfinite(value) || value < 0) return SIMPLEX_LAYOUT_BAD_ARG;
  simplex_box_style s = simplex_box_style_of(t->engine, i);
  switch (style) {
    case SIMPLEX_LAYOUT_S_GROW:
      s.grow = value;
      break;
    case SIMPLEX_LAYOUT_S_SHRINK:
      s.shrink = value;
      break;
    case SIMPLEX_LAYOUT_S_ASPECT_RATIO:
      s.ratio = value;
      break;
    default:
      return SIMPLEX_LAYOUT_BAD_ARG;
  }
  simplex_box_set_style(t->engine, i, &s);
  return SIMPLEX_LAYOUT_OK;
}

static bool length_of(SimplexLayoutValue value, bool percent, bool automatic, simplex_box_length *out) {
  out->offset = 0;
  out->value = value.value;
  switch (value.unit) {
    case SIMPLEX_LAYOUT_POINTS:
      out->unit = SIMPLEX_BOX_POINTS;
      return isfinite(value.value);
    case SIMPLEX_LAYOUT_PERCENT:
      out->unit = SIMPLEX_BOX_PERCENT;
      return percent && isfinite(value.value);
    case SIMPLEX_LAYOUT_AUTO:
      out->unit = SIMPLEX_BOX_AUTO;
      out->value = 0;
      return automatic;
    default:
      return false;
  }
}

static int edge_sides(SimplexLayoutEdge edge, int sides[4]) {
  switch (edge) {
    case SIMPLEX_LAYOUT_EDGE_TOP:
      sides[0] = SIMPLEX_BOX_TOP;
      return 1;
    case SIMPLEX_LAYOUT_EDGE_BOTTOM:
      sides[0] = SIMPLEX_BOX_BOTTOM;
      return 1;
    case SIMPLEX_LAYOUT_EDGE_START:
      sides[0] = SIMPLEX_BOX_START;
      return 1;
    case SIMPLEX_LAYOUT_EDGE_END:
      sides[0] = SIMPLEX_BOX_END;
      return 1;
    case SIMPLEX_LAYOUT_EDGE_HORIZONTAL:
      sides[0] = SIMPLEX_BOX_START;
      sides[1] = SIMPLEX_BOX_END;
      return 2;
    case SIMPLEX_LAYOUT_EDGE_VERTICAL:
      sides[0] = SIMPLEX_BOX_TOP;
      sides[1] = SIMPLEX_BOX_BOTTOM;
      return 2;
    case SIMPLEX_LAYOUT_EDGE_ALL:
      sides[0] = SIMPLEX_BOX_START;
      sides[1] = SIMPLEX_BOX_TOP;
      sides[2] = SIMPLEX_BOX_END;
      sides[3] = SIMPLEX_BOX_BOTTOM;
      return 4;
    default:
      return 0;
  }
}

SimplexLayoutResult simplex_layout_style_value(SimplexLayoutTree *t, SimplexLayoutNode node, SimplexLayoutValueStyle style, SimplexLayoutEdge edge, SimplexLayoutValue value) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, node);
  if (i < 0) return SIMPLEX_LAYOUT_NO_NODE;
  simplex_box_style s = simplex_box_style_of(t->engine, i);
  simplex_box_length length;
  int sides[4], count = edge_sides(edge, sides);
  bool edged = style == SIMPLEX_LAYOUT_S_MARGIN || style == SIMPLEX_LAYOUT_S_PADDING || style == SIMPLEX_LAYOUT_S_INSET;
  if (count == 0 || (!edged && edge != SIMPLEX_LAYOUT_EDGE_ALL)) return SIMPLEX_LAYOUT_BAD_ARG;
  switch (style) {
    case SIMPLEX_LAYOUT_S_BASIS:
      if (!length_of(value, true, true, &length) || length.value < 0) return SIMPLEX_LAYOUT_BAD_ARG;
      t->entries[i].basis = length;
      apply(t, i);
      return SIMPLEX_LAYOUT_OK;
    case SIMPLEX_LAYOUT_S_WIDTH:
    case SIMPLEX_LAYOUT_S_HEIGHT:
    case SIMPLEX_LAYOUT_S_MIN_WIDTH:
    case SIMPLEX_LAYOUT_S_MIN_HEIGHT:
    case SIMPLEX_LAYOUT_S_MAX_WIDTH:
    case SIMPLEX_LAYOUT_S_MAX_HEIGHT: {
      if (!length_of(value, true, true, &length) || length.value < 0) return SIMPLEX_LAYOUT_BAD_ARG;
      int axis = style == SIMPLEX_LAYOUT_S_WIDTH || style == SIMPLEX_LAYOUT_S_MIN_WIDTH || style == SIMPLEX_LAYOUT_S_MAX_WIDTH ? SIMPLEX_BOX_X : SIMPLEX_BOX_Y;
      simplex_box_length *field = style == SIMPLEX_LAYOUT_S_WIDTH || style == SIMPLEX_LAYOUT_S_HEIGHT ? &s.size[axis] : style == SIMPLEX_LAYOUT_S_MIN_WIDTH || style == SIMPLEX_LAYOUT_S_MIN_HEIGHT ? &s.min[axis] : &s.max[axis];
      *field = length;
      break;
    }
    case SIMPLEX_LAYOUT_S_GAP:
      if (!length_of(value, false, false, &length) || length.value < 0) return SIMPLEX_LAYOUT_BAD_ARG;
      s.gap = length.value;
      break;
    case SIMPLEX_LAYOUT_S_MARGIN:
    case SIMPLEX_LAYOUT_S_PADDING:
      if (!length_of(value, false, false, &length) || (style == SIMPLEX_LAYOUT_S_PADDING && length.value < 0)) return SIMPLEX_LAYOUT_BAD_ARG;
      for (int k = 0; k < count; k++) (style == SIMPLEX_LAYOUT_S_MARGIN ? s.margin : s.padding)[sides[k]] = length.value;
      break;
    case SIMPLEX_LAYOUT_S_INSET:
      if (!length_of(value, true, true, &length)) return SIMPLEX_LAYOUT_BAD_ARG;
      for (int k = 0; k < count; k++) s.inset[sides[k]] = length;
      break;
    default:
      return SIMPLEX_LAYOUT_BAD_ARG;
  }
  simplex_box_set_style(t->engine, i, &s);
  return SIMPLEX_LAYOUT_OK;
}

SimplexLayoutResult simplex_layout_set_children(SimplexLayoutTree *t, SimplexLayoutNode parent, const SimplexLayoutNode *children, int32_t count) {
  if (t == NULL || count < 0 || (count > 0 && children == NULL)) return SIMPLEX_LAYOUT_BAD_ARG;
  int p = find(t, parent);
  if (p < 0) return SIMPLEX_LAYOUT_NO_NODE;
  if (t->entries[p].text != NULL && count > 0) return SIMPLEX_LAYOUT_BAD_ARG;
  int previous = 0;
  for (int k = simplex_box_first(t->engine, p); k >= 0; k = simplex_box_next(t->engine, k)) previous++;
  int *indices = malloc((size_t)(count + previous + 1) * sizeof *indices);
  if (indices == NULL) return SIMPLEX_LAYOUT_BAD_TREE;
  uint32_t ancestors = next_stamp(t);
  for (int k = p; k >= 0; k = simplex_box_parent(t->engine, k)) t->entries[k].mark = ancestors;
  uint32_t seen = next_stamp(t);
  SimplexLayoutResult result = SIMPLEX_LAYOUT_OK;
  for (int j = 0; j < count && result == SIMPLEX_LAYOUT_OK; j++) {
    int c = find(t, children[j]);
    if (c < 0) {
      result = SIMPLEX_LAYOUT_NO_NODE;
    } else if (t->entries[c].mark == ancestors) {
      result = SIMPLEX_LAYOUT_CYCLE;
    } else if (t->entries[c].mark == seen) {
      result = SIMPLEX_LAYOUT_BAD_ARG;
    } else {
      t->entries[c].mark = seen;
      indices[j] = c;
    }
  }
  if (result == SIMPLEX_LAYOUT_OK) {
    int *old = indices + count, j = 0;
    for (int k = simplex_box_first(t->engine, p); k >= 0; k = simplex_box_next(t->engine, k)) old[j++] = k;
    simplex_box_set_children(t->engine, p, indices, count);
    for (j = 0; j < previous; j++) apply(t, old[j]);
    for (j = 0; j < count; j++) apply(t, indices[j]);
  }
  free(indices);
  return result;
}

SimplexLayoutResult simplex_layout_text_changed(SimplexLayoutTree *t, SimplexLayoutNode text) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, text);
  if (i < 0) return SIMPLEX_LAYOUT_NO_NODE;
  if (t->entries[i].text == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  simplex_box_dirty(t->engine, i);
  return SIMPLEX_LAYOUT_OK;
}

SimplexLayoutResult simplex_layout_trail(SimplexLayoutTree *t, SimplexLayoutNode text, SimplexLayoutNode trailer, SimplexLayoutTrailRule rule) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, text), r = find(t, trailer);
  if (i < 0 || r < 0) return SIMPLEX_LAYOUT_NO_NODE;
  if (t->entries[i].text == NULL || i == r) return SIMPLEX_LAYOUT_BAD_ARG;
  if (rule != SIMPLEX_LAYOUT_TRAIL_BELOW_IF_DIRECTIONS_DIFFER && rule != SIMPLEX_LAYOUT_TRAIL_BELOW_IF_RTL) return SIMPLEX_LAYOUT_BAD_ARG;
  simplex_box_trail(t->engine, i, r, rule == SIMPLEX_LAYOUT_TRAIL_BELOW_IF_RTL ? SIMPLEX_BOX_TRAIL_BELOW_IF_RTL : SIMPLEX_BOX_TRAIL_BELOW_IF_DIRECTIONS_DIFFER);
  return SIMPLEX_LAYOUT_OK;
}

static bool engine_prop(SimplexLayoutProp prop, simplex_box_prop *out) {
  static const simplex_box_prop props[] = {SIMPLEX_BOX_P_W, SIMPLEX_BOX_P_H, SIMPLEX_BOX_P_MINW, SIMPLEX_BOX_P_MAXW, SIMPLEX_BOX_P_MINH, SIMPLEX_BOX_P_MAXH, SIMPLEX_BOX_P_X, SIMPLEX_BOX_P_R, SIMPLEX_BOX_P_Y, SIMPLEX_BOX_P_B, SIMPLEX_BOX_P_CX, SIMPLEX_BOX_P_CY, SIMPLEX_BOX_P_BL};
  if (prop < SIMPLEX_LAYOUT_WIDTH || prop > SIMPLEX_LAYOUT_LAST_BASELINE) return false;
  *out = props[prop];
  return true;
}

SimplexLayoutResult simplex_layout_ref(SimplexLayoutTree *t, SimplexLayoutNode target, SimplexLayoutProp prop, SimplexLayoutNode source, SimplexLayoutProp sourceProp, float factor, float offset) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, target), s = find(t, source);
  if (i < 0 || s < 0) return SIMPLEX_LAYOUT_NO_NODE;
  simplex_box_prop to, from;
  if (!engine_prop(prop, &to) || !engine_prop(sourceProp, &from) || !isfinite(factor) || !isfinite(offset)) return SIMPLEX_LAYOUT_BAD_ARG;
  bool size = to <= SIMPLEX_BOX_P_MAXH;
  if (size ? from != SIMPLEX_BOX_P_W && from != SIMPLEX_BOX_P_H : from >= SIMPLEX_BOX_P_MINW && from <= SIMPLEX_BOX_P_MAXH) return SIMPLEX_LAYOUT_BAD_ARG;
  simplex_box_term term = {s, from, factor};
  switch (simplex_box_ref(t->engine, i, to, &term, 1, offset)) {
    case SIMPLEX_BOX_OK:
      return SIMPLEX_LAYOUT_OK;
    case SIMPLEX_BOX_CYCLE:
      return SIMPLEX_LAYOUT_CYCLE;
    default:
      return SIMPLEX_LAYOUT_BAD_TREE;
  }
}

static void forget(SimplexLayoutTree *t, int i) {
  for (int k = simplex_box_first(t->engine, i); k >= 0; k = simplex_box_next(t->engine, k)) forget(t, k);
  SimplexLayoutEntry *e = &t->entries[i];
  erase(t, e->id);
  free(e->text);
  e->text = NULL;
  e->live = false;
}

SimplexLayoutResult simplex_layout_remove(SimplexLayoutTree *t, SimplexLayoutNode node) {
  if (t == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, node);
  if (i < 0) return SIMPLEX_LAYOUT_NO_NODE;
  forget(t, i);
  simplex_box_remove(t->engine, i);
  return SIMPLEX_LAYOUT_OK;
}

SimplexLayoutResult simplex_layout_layout(SimplexLayoutTree *t, SimplexLayoutNode root, float width, float height, SimplexLayoutDirection direction) {
  if (t == NULL || isnan(width) || isnan(height) || width < 0 || height < 0) return SIMPLEX_LAYOUT_BAD_ARG;
  if (direction != SIMPLEX_LAYOUT_LTR && direction != SIMPLEX_LAYOUT_RTL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, root);
  if (i < 0) return SIMPLEX_LAYOUT_NO_NODE;
  if (simplex_box_parent(t->engine, i) >= 0) return SIMPLEX_LAYOUT_BAD_ARG;
  t->direction = direction;
  switch (simplex_box_layout(t->engine, i, width, height, direction == SIMPLEX_LAYOUT_RTL)) {
    case SIMPLEX_BOX_OK:
      return SIMPLEX_LAYOUT_OK;
    case SIMPLEX_BOX_BAD_REF:
      return SIMPLEX_LAYOUT_BAD_REF;
    default:
      return SIMPLEX_LAYOUT_BAD_TREE;
  }
}

SimplexLayoutResult simplex_layout_frame(const SimplexLayoutTree *t, SimplexLayoutNode node, SimplexLayoutFrame *frame) {
  if (t == NULL || frame == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, node);
  if (i < 0) return SIMPLEX_LAYOUT_NO_NODE;
  simplex_box_frame f = simplex_box_frame_of(t->engine, i);
  simplex_box_metrics m = simplex_box_metrics_of(t->engine, i);
  bool text = t->entries[i].text != NULL;
  frame->x = f.x;
  frame->y = f.y;
  frame->width = f.width;
  frame->height = f.height;
  frame->firstBaseline = text ? m.first_baseline : 0;
  frame->lastBaseline = text ? m.last_baseline : 0;
  return SIMPLEX_LAYOUT_OK;
}

SimplexLayoutResult simplex_layout_text_call(const SimplexLayoutTree *t, SimplexLayoutNode text, float *maxWidth, SimplexLayoutWidthMode *widthMode, float *scale) {
  if (t == NULL || maxWidth == NULL || widthMode == NULL || scale == NULL) return SIMPLEX_LAYOUT_BAD_ARG;
  int i = find(t, text);
  if (i < 0) return SIMPLEX_LAYOUT_NO_NODE;
  const SimplexLayoutText *x = t->entries[i].text;
  if (x == NULL || !x->measured) return SIMPLEX_LAYOUT_BAD_ARG;
  *maxWidth = x->width;
  *widthMode = x->mode;
  *scale = x->scale;
  return SIMPLEX_LAYOUT_OK;
}

int32_t simplex_layout_changed(const SimplexLayoutTree *t, SimplexLayoutNode *out, int32_t capacity) {
  if (t == NULL) return 0;
  const int *changed;
  int count = simplex_box_changed(t->engine, &changed), listed = 0;
  for (int k = 0; k < count; k++) {
    const SimplexLayoutEntry *e = &t->entries[changed[k]];
    if (!e->live) continue;
    if (out != NULL && listed < capacity) out[listed] = e->id;
    listed++;
  }
  return listed;
}
