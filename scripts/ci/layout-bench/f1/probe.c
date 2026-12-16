#include <math.h>
#include <stddef.h>

#include "layout.h"

static int text;

static bc_metrics measure(void *context, float width, bc_mode mode, float scale) {
  (void)context;
  bc_metrics m = {mode == BC_UNBOUNDED ? 120.0f * scale : width, 20.0f * scale, 15, 15, 40, 120, 1, false};
  return m;
}

static bc_frame range(void *context, float width, float scale, int from, int to) {
  (void)context;
  bc_frame f = {(float)from * 8 * scale, 0, (float)(to - from) * 8 * scale, width > 0 ? 20 : 0};
  return f;
}

__attribute__((visibility("default"))) float lb_probe(float width, int rtl) {
  static const bc_track tracks[2] = {{BC_TRACK_MAX, 0}, {BC_TRACK_FR, 1}};
  bc_tree *tree = bc_new(measure, range, 16);
  bc_style root = bc_default_style(), row = bc_default_style(), label = bc_default_style(), grid = bc_default_style();
  bc_style cell = bc_default_style(), alt = bc_default_style(), solve = bc_default_style(), item = bc_default_style();
  bc_style trailer = bc_default_style(), menu = bc_default_style();
  root.size[BC_X] = (bc_length){BC_POINTS, width, 0};
  row.direction = BC_ROW;
  row.wrap = rtl > 1;
  label.grow = 1;
  label.shrink = 1;
  label.max[BC_X] = (bc_length){BC_PERCENT, 84, -40};
  grid.kind = BC_GRID;
  grid.tracks = tracks;
  grid.ntracks = 2;
  cell.column = 1;
  alt.kind = BC_ALT;
  solve.kind = BC_SOLVE;
  item.fit = 0.5f;
  trailer.overlay = true;
  menu.overlay = true;
  menu.anchor = 2;
  menu.clamp = true;
  menu.range_from = 0;
  menu.range_to = 1;
  int r = bc_add(tree, -1, &root, NULL);
  int ro = bc_add(tree, r, &row, NULL);
  label.trail = 4;
  int t = bc_add(tree, ro, &label, &text);
  bc_add(tree, ro, &item, &text);
  bc_add(tree, ro, &trailer, &text);
  int g = bc_add(tree, r, &grid, NULL);
  bc_add(tree, g, &item, &text);
  bc_add(tree, g, &cell, &text);
  int a = bc_add(tree, r, &alt, NULL);
  bc_add(tree, a, &item, &text);
  int s = bc_add(tree, r, &solve, NULL);
  int s1 = bc_add(tree, s, &item, &text);
  int s2 = bc_add(tree, s, &item, &text);
  bc_add(tree, r, &menu, NULL);
  bc_term term = {t, BC_P_W, 1};
  bc_ref(tree, s1, BC_P_MAXW, &term, 1, 0);
  bc_sterm rel[2] = {{s2, BC_V_L, 0, 1}, {s1, BC_V_R, 0, -1}};
  bc_relation(tree, s, rel, 2, -8, 1, -1);
  bc_layout(tree, width, INFINITY, rtl != 0);
  bc_dirty(tree, t);
  bc_layout(tree, width, INFINITY, rtl != 0);
  float result = bc_frame_of(tree, r).height + bc_frame_of(tree, t).x;
  bc_free(tree);
  return result;
}
