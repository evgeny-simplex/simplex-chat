#include <math.h>
#include <stddef.h>

#include "layout.h"

static int text;

static bc_size measure(void *context, float width, bc_mode mode) {
  (void)context;
  return (bc_size){mode == BC_UNBOUNDED ? 120.0f : width, 20.0f};
}

__attribute__((visibility("default"))) float lb_probe(float width, int rtl) {
  bc_tree *tree = bc_new(measure, 5);
  bc_style root = {.direction = BC_COLUMN, .size = {[BC_X] = {BC_POINTS, width}}};
  bc_style row = {.direction = BC_ROW, .pack = BC_PACK_BETWEEN, .padding = {[BC_START] = 8}, .gap = 4};
  bc_style image = {.size = {[BC_X] = {BC_PERCENT, 30}}, .ratio = 1.5f, .margin = {[BC_END] = 4}};
  bc_style label = {.flex = BC_GROW, .weight = 1, .max = {[BC_X] = {BC_PERCENT, 84}}, .align = BC_ALIGN_START};
  bc_style meta = {
      .overlay = true,
      .inset = {[BC_END] = {BC_POINTS, 10}, [BC_BOTTOM] = {BC_POINTS, 6}},
      .size = {[BC_Y] = {BC_POINTS, 16}},
  };
  int r = bc_add(tree, -1, &root, NULL);
  int ro = bc_add(tree, r, &row, NULL);
  bc_add(tree, ro, &image, NULL);
  int t = bc_add(tree, ro, &label, &text);
  bc_add(tree, ro, &meta, NULL);
  bc_layout(tree, width, INFINITY, rtl != 0);
  bc_dirty(tree, t);
  bc_layout(tree, width, INFINITY, rtl != 0);
  float result = bc_frame_of(tree, r).height + bc_frame_of(tree, t).x;
  bc_free(tree);
  return result;
}
