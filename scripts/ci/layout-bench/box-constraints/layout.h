#ifndef BC_LAYOUT_H
#define BC_LAYOUT_H

#include <stdbool.h>

enum { BC_X, BC_Y };
enum { BC_START, BC_TOP, BC_END, BC_BOTTOM };

typedef enum { BC_COLUMN, BC_ROW } bc_direction;
typedef enum { BC_STRETCH, BC_ALIGN_START, BC_ALIGN_CENTER, BC_ALIGN_END } bc_align;
typedef enum { BC_PACK_START, BC_PACK_CENTER, BC_PACK_END, BC_PACK_BETWEEN } bc_pack;
typedef enum { BC_RIGID, BC_GROW, BC_SHRINK } bc_flex;
typedef enum { BC_EXACTLY, BC_AT_MOST, BC_UNBOUNDED } bc_mode;
typedef enum { BC_AUTO, BC_POINTS, BC_PERCENT } bc_unit;

typedef struct {
  bc_unit unit;
  float value;
} bc_length;

typedef struct {
  bc_direction direction;
  bc_length size[2], min[2], max[2], inset[4];
  float margin[4], padding[4];
  float gap, ratio, weight;
  bc_flex flex;
  bc_align align;
  bc_pack pack;
  bool overlay;
} bc_style;

typedef struct {
  float width, height;
} bc_size;

typedef struct {
  float x, y, width, height;
} bc_frame;

typedef bc_size (*bc_measure)(void *text, float width, bc_mode mode);

typedef struct bc_tree bc_tree;

bc_tree *bc_new(bc_measure measure, int capacity);
void bc_free(bc_tree *tree);
int bc_add(bc_tree *tree, int parent, const bc_style *style, void *text);
void bc_dirty(bc_tree *tree, int node);
void bc_layout(bc_tree *tree, float width, float height, bool rtl);
bc_frame bc_frame_of(const bc_tree *tree, int node);

#endif
