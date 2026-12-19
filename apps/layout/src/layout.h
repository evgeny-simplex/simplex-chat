#ifndef SIMPLEX_BOX_H
#define SIMPLEX_BOX_H

#include <stdbool.h>
#include <stdint.h>

enum { SIMPLEX_BOX_X, SIMPLEX_BOX_Y };
enum { SIMPLEX_BOX_START, SIMPLEX_BOX_TOP, SIMPLEX_BOX_END, SIMPLEX_BOX_BOTTOM };

#define SIMPLEX_BOX_PARENT (-2)

typedef enum { SIMPLEX_BOX_COLUMN, SIMPLEX_BOX_ROW } simplex_box_direction;
typedef enum { SIMPLEX_BOX_FLOW, SIMPLEX_BOX_GRID, SIMPLEX_BOX_ALT, SIMPLEX_BOX_SOLVE } simplex_box_kind;
typedef enum { SIMPLEX_BOX_STRETCH, SIMPLEX_BOX_ALIGN_START, SIMPLEX_BOX_ALIGN_CENTER, SIMPLEX_BOX_ALIGN_END } simplex_box_align;
typedef enum { SIMPLEX_BOX_PACK_START, SIMPLEX_BOX_PACK_CENTER, SIMPLEX_BOX_PACK_END, SIMPLEX_BOX_PACK_BETWEEN } simplex_box_pack;
typedef enum { SIMPLEX_BOX_EXACTLY, SIMPLEX_BOX_AT_MOST, SIMPLEX_BOX_UNBOUNDED } simplex_box_mode;
typedef enum { SIMPLEX_BOX_AUTO, SIMPLEX_BOX_POINTS, SIMPLEX_BOX_PERCENT, SIMPLEX_BOX_FIT } simplex_box_unit;
typedef enum { SIMPLEX_BOX_TRACK_POINTS, SIMPLEX_BOX_TRACK_MAX, SIMPLEX_BOX_TRACK_FR } simplex_box_track_kind;
typedef enum { SIMPLEX_BOX_TRAIL_BELOW_IF_DIRECTIONS_DIFFER, SIMPLEX_BOX_TRAIL_BELOW_IF_RTL } simplex_box_trail_rule;
typedef enum { SIMPLEX_BOX_ABOVE, SIMPLEX_BOX_BELOW, SIMPLEX_BOX_EITHER } simplex_box_side;
typedef enum { SIMPLEX_BOX_LT, SIMPLEX_BOX_LE, SIMPLEX_BOX_EQ, SIMPLEX_BOX_GE, SIMPLEX_BOX_GT } simplex_box_op;
typedef enum { SIMPLEX_BOX_COND_NONE, SIMPLEX_BOX_COND_SIZE, SIMPLEX_BOX_COND_ENV, SIMPLEX_BOX_COND_MARK } simplex_box_cond_kind;
typedef enum { SIMPLEX_BOX_AVAILABLE_WIDTH, SIMPLEX_BOX_AVAILABLE_HEIGHT, SIMPLEX_BOX_CONSTANT } simplex_box_operand;
typedef enum {
  SIMPLEX_BOX_P_W, SIMPLEX_BOX_P_H, SIMPLEX_BOX_P_MINW, SIMPLEX_BOX_P_MAXW, SIMPLEX_BOX_P_MINH, SIMPLEX_BOX_P_MAXH,
  SIMPLEX_BOX_P_X, SIMPLEX_BOX_P_Y, SIMPLEX_BOX_P_R, SIMPLEX_BOX_P_B, SIMPLEX_BOX_P_CX, SIMPLEX_BOX_P_CY, SIMPLEX_BOX_P_BL
} simplex_box_prop;
typedef enum { SIMPLEX_BOX_V_L, SIMPLEX_BOX_V_T, SIMPLEX_BOX_V_R, SIMPLEX_BOX_V_B, SIMPLEX_BOX_V_W, SIMPLEX_BOX_V_H, SIMPLEX_BOX_V_CX, SIMPLEX_BOX_V_CY, SIMPLEX_BOX_V_FREE } simplex_box_var;

typedef struct {
  simplex_box_unit unit;
  float value, offset;
} simplex_box_length;

typedef struct {
  simplex_box_track_kind kind;
  float value;
} simplex_box_track;

typedef struct {
  simplex_box_cond_kind kind;
  simplex_box_operand left, right;
  simplex_box_op op;
  int subject;
  float factor, value;
  bool negate;
} simplex_box_cond;

typedef struct {
  simplex_box_kind kind;
  simplex_box_direction direction;
  simplex_box_length size[2], min[2], max[2], inset[4], basis;
  float margin[4], padding[4];
  float gap, ratio, ratio_max, grow, shrink;
  simplex_box_align align;
  simplex_box_pack pack;
  bool overlay, wrap, longest, mark;
  int row, column, ntracks;
  const simplex_box_track *tracks;
  simplex_box_cond when;
  int trail;
  float trail_gap, fit;
  simplex_box_trail_rule trail_rule;
  int anchor, range_from, range_to;
  simplex_box_align anchor_x;
  simplex_box_side anchor_y;
  bool clamp;
} simplex_box_style;

typedef struct {
  float x, y, width, height;
} simplex_box_frame;

typedef struct {
  float width, height, first_baseline, last_baseline, last_line_end, longest_line;
  int lines;
  bool rtl;
} simplex_box_metrics;

typedef struct {
  int node;
  simplex_box_prop prop;
  float factor;
} simplex_box_term;

typedef struct {
  int node;
  simplex_box_var var;
  int free;
  double coef;
} simplex_box_sterm;

typedef struct {
  uint64_t computed;
  double solver_us;
  int solves, refused;
} simplex_box_stats;

typedef simplex_box_metrics (*simplex_box_measure)(void *text, float width, simplex_box_mode mode, float scale);
typedef simplex_box_frame (*simplex_box_range)(void *text, float width, float scale, int from, int to);
typedef double (*simplex_box_clock)(void);

typedef enum { SIMPLEX_BOX_OK, SIMPLEX_BOX_FAILED, SIMPLEX_BOX_CYCLE, SIMPLEX_BOX_BAD_REF } simplex_box_result;

typedef struct simplex_box_tree simplex_box_tree;

simplex_box_style simplex_box_default_style(void);
simplex_box_tree *simplex_box_new(simplex_box_measure measure, simplex_box_range range, int capacity);
void simplex_box_free(simplex_box_tree *tree);
void simplex_box_set_clock(simplex_box_tree *tree, simplex_box_clock clock);
void simplex_box_set_env(simplex_box_tree *tree, int index, float value);
void simplex_box_set_point_scale(simplex_box_tree *tree, float scale);
int simplex_box_add(simplex_box_tree *tree, int parent, const simplex_box_style *style, void *text);
simplex_box_result simplex_box_ref(simplex_box_tree *tree, int target, simplex_box_prop prop, const simplex_box_term *terms, int count, float offset);
int simplex_box_relation(simplex_box_tree *tree, int container, const simplex_box_sterm *terms, int count, double constant, int op, double strength);
int simplex_box_free_vars(simplex_box_tree *tree, int container, int count);
void simplex_box_trail(simplex_box_tree *tree, int text, int trailer, simplex_box_trail_rule rule);
simplex_box_style simplex_box_style_of(const simplex_box_tree *tree, int node);
void simplex_box_set_style(simplex_box_tree *tree, int node, const simplex_box_style *style);
void simplex_box_set_children(simplex_box_tree *tree, int parent, const int *children, int count);
void simplex_box_remove(simplex_box_tree *tree, int node);
int simplex_box_parent(const simplex_box_tree *tree, int node);
int simplex_box_first(const simplex_box_tree *tree, int node);
int simplex_box_next(const simplex_box_tree *tree, int node);
void simplex_box_dirty(simplex_box_tree *tree, int node);
simplex_box_result simplex_box_layout(simplex_box_tree *tree, int root, float width, float height, bool rtl);
simplex_box_frame simplex_box_frame_of(const simplex_box_tree *tree, int node);
simplex_box_metrics simplex_box_metrics_of(const simplex_box_tree *tree, int node);
bool simplex_box_hidden(const simplex_box_tree *tree, int node);
float simplex_box_scale_of(const simplex_box_tree *tree, int node);
int simplex_box_changed(const simplex_box_tree *tree, const int **nodes);
simplex_box_stats simplex_box_stats_of(const simplex_box_tree *tree);
void simplex_box_reset_stats(simplex_box_tree *tree);

#endif
