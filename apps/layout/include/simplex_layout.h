#ifndef SIMPLEX_LAYOUT_H
#define SIMPLEX_LAYOUT_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__GNUC__) && !defined(_WIN32)
#define SIMPLEX_LAYOUT_API __attribute__((visibility("default")))
#else
#define SIMPLEX_LAYOUT_API
#endif

typedef struct SimplexLayoutTree SimplexLayoutTree;
typedef uint32_t SimplexLayoutNode;

typedef enum { SIMPLEX_LAYOUT_POINTS, SIMPLEX_LAYOUT_PERCENT, SIMPLEX_LAYOUT_AUTO } SimplexLayoutUnit;

typedef struct {
  SimplexLayoutUnit unit;
  float value;
} SimplexLayoutValue;

typedef enum { SIMPLEX_LAYOUT_LTR, SIMPLEX_LAYOUT_RTL } SimplexLayoutDirection;

typedef enum {
  SIMPLEX_LAYOUT_EDGE_TOP, SIMPLEX_LAYOUT_EDGE_BOTTOM, SIMPLEX_LAYOUT_EDGE_START, SIMPLEX_LAYOUT_EDGE_END,
  SIMPLEX_LAYOUT_EDGE_HORIZONTAL, SIMPLEX_LAYOUT_EDGE_VERTICAL, SIMPLEX_LAYOUT_EDGE_ALL
} SimplexLayoutEdge;

typedef enum {
  SIMPLEX_LAYOUT_S_FLEX_DIRECTION, SIMPLEX_LAYOUT_S_WRAP, SIMPLEX_LAYOUT_S_JUSTIFY, SIMPLEX_LAYOUT_S_ALIGN_ITEMS,
  SIMPLEX_LAYOUT_S_ALIGN_SELF, SIMPLEX_LAYOUT_S_POSITION_TYPE, SIMPLEX_LAYOUT_S_TEXT_WIDTH
} SimplexLayoutEnumStyle;

typedef enum { SIMPLEX_LAYOUT_FLEX_COLUMN, SIMPLEX_LAYOUT_FLEX_ROW } SimplexLayoutFlexDirection;

typedef enum { SIMPLEX_LAYOUT_NO_WRAP, SIMPLEX_LAYOUT_WRAP } SimplexLayoutWrap;

typedef enum { SIMPLEX_LAYOUT_JUSTIFY_START, SIMPLEX_LAYOUT_JUSTIFY_CENTER, SIMPLEX_LAYOUT_JUSTIFY_END, SIMPLEX_LAYOUT_JUSTIFY_SPACE_BETWEEN } SimplexLayoutJustify;

typedef enum { SIMPLEX_LAYOUT_ALIGN_AUTO, SIMPLEX_LAYOUT_ALIGN_STRETCH, SIMPLEX_LAYOUT_ALIGN_START, SIMPLEX_LAYOUT_ALIGN_CENTER, SIMPLEX_LAYOUT_ALIGN_END } SimplexLayoutAlign;

typedef enum { SIMPLEX_LAYOUT_POSITION_RELATIVE, SIMPLEX_LAYOUT_POSITION_ABSOLUTE } SimplexLayoutPositionType;

typedef enum { SIMPLEX_LAYOUT_TEXT_CSS, SIMPLEX_LAYOUT_TEXT_FIT } SimplexLayoutTextWidth;

typedef enum { SIMPLEX_LAYOUT_S_GROW, SIMPLEX_LAYOUT_S_SHRINK, SIMPLEX_LAYOUT_S_ASPECT_RATIO } SimplexLayoutFloatStyle;

typedef enum {
  SIMPLEX_LAYOUT_S_BASIS, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_S_MIN_WIDTH, SIMPLEX_LAYOUT_S_MIN_HEIGHT,
  SIMPLEX_LAYOUT_S_MAX_WIDTH, SIMPLEX_LAYOUT_S_MAX_HEIGHT, SIMPLEX_LAYOUT_S_GAP, SIMPLEX_LAYOUT_S_MARGIN, SIMPLEX_LAYOUT_S_PADDING, SIMPLEX_LAYOUT_S_INSET
} SimplexLayoutValueStyle;

typedef enum { SIMPLEX_LAYOUT_EXACTLY, SIMPLEX_LAYOUT_AT_MOST, SIMPLEX_LAYOUT_UNBOUNDED } SimplexLayoutWidthMode;

typedef enum { SIMPLEX_LAYOUT_TRAIL_BELOW_IF_DIRECTIONS_DIFFER, SIMPLEX_LAYOUT_TRAIL_BELOW_IF_RTL } SimplexLayoutTrailRule;

typedef struct {
  float width;
  float height;
  float firstBaseline;
  float lastBaseline;
  float lastLineEnd;
  float longestLine;
  int32_t lineCount;
  SimplexLayoutDirection direction;
} SimplexLayoutTextMetrics;

typedef SimplexLayoutTextMetrics (*SimplexLayoutMeasure)(void *ctx, int64_t textId, float maxWidth, SimplexLayoutWidthMode widthMode, float scale, SimplexLayoutDirection direction);

typedef enum {
  SIMPLEX_LAYOUT_WIDTH, SIMPLEX_LAYOUT_HEIGHT, SIMPLEX_LAYOUT_MIN_WIDTH, SIMPLEX_LAYOUT_MAX_WIDTH, SIMPLEX_LAYOUT_MIN_HEIGHT, SIMPLEX_LAYOUT_MAX_HEIGHT,
  SIMPLEX_LAYOUT_START, SIMPLEX_LAYOUT_END, SIMPLEX_LAYOUT_TOP, SIMPLEX_LAYOUT_BOTTOM, SIMPLEX_LAYOUT_CENTER_X, SIMPLEX_LAYOUT_CENTER_Y, SIMPLEX_LAYOUT_LAST_BASELINE
} SimplexLayoutProp;

typedef struct {
  float x;
  float y;
  float width;
  float height;
  float firstBaseline;
  float lastBaseline;
} SimplexLayoutFrame;

typedef enum { SIMPLEX_LAYOUT_OK, SIMPLEX_LAYOUT_CYCLE, SIMPLEX_LAYOUT_NO_NODE, SIMPLEX_LAYOUT_BAD_REF, SIMPLEX_LAYOUT_BAD_TREE, SIMPLEX_LAYOUT_BAD_ARG } SimplexLayoutResult;

SIMPLEX_LAYOUT_API SimplexLayoutTree *simplex_layout_tree_new(SimplexLayoutMeasure measure, void *ctx, float pointScale);
SIMPLEX_LAYOUT_API void simplex_layout_tree_free(SimplexLayoutTree *tree);

SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_box(SimplexLayoutTree *tree, SimplexLayoutNode node);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_text(SimplexLayoutTree *tree, SimplexLayoutNode node, int64_t textId);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_style_enum(SimplexLayoutTree *tree, SimplexLayoutNode node, SimplexLayoutEnumStyle style, int32_t value);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_style_float(SimplexLayoutTree *tree, SimplexLayoutNode node, SimplexLayoutFloatStyle style, float value);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_style_value(SimplexLayoutTree *tree, SimplexLayoutNode node, SimplexLayoutValueStyle style, SimplexLayoutEdge edge, SimplexLayoutValue value);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_set_children(SimplexLayoutTree *tree, SimplexLayoutNode parent, const SimplexLayoutNode *children, int32_t count);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_text_changed(SimplexLayoutTree *tree, SimplexLayoutNode text);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_trail(SimplexLayoutTree *tree, SimplexLayoutNode text, SimplexLayoutNode trailer, SimplexLayoutTrailRule rule);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_ref(SimplexLayoutTree *tree, SimplexLayoutNode target, SimplexLayoutProp prop, SimplexLayoutNode source, SimplexLayoutProp sourceProp, float factor, float offset);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_remove(SimplexLayoutTree *tree, SimplexLayoutNode node);

SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_layout(SimplexLayoutTree *tree, SimplexLayoutNode root, float width, float height, SimplexLayoutDirection direction);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_frame(const SimplexLayoutTree *tree, SimplexLayoutNode node, SimplexLayoutFrame *frame);
SIMPLEX_LAYOUT_API SimplexLayoutResult simplex_layout_text_call(const SimplexLayoutTree *tree, SimplexLayoutNode text, float *maxWidth, SimplexLayoutWidthMode *widthMode, float *scale);
SIMPLEX_LAYOUT_API int32_t simplex_layout_changed(const SimplexLayoutTree *tree, SimplexLayoutNode *out, int32_t capacity);

#ifdef __cplusplus
}
#endif

#endif
