#include <math.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "simplex_layout.h"

#define CHAR_WIDTH 8.0f
#define LINE_HEIGHT 20.0f
#define BASELINE 15.0f
#define TEXTS 8
#define WORDS 8

typedef struct {
  int words[WORDS];
  int count, max_lines;
  bool rtl;
} Text;

static Text g_texts[TEXTS];
static int g_calls = 0;
static int g_failures = 0;

static void check(bool ok, const char *format, ...) {
  va_list args;
  va_start(args, format);
  printf("%s ", ok ? "PASS" : "FAIL");
  vprintf(format, args);
  printf("\n");
  va_end(args);
  if (!ok) g_failures++;
}

static void set_text(int64_t id, const char *words, int max_lines, bool rtl) {
  Text *t = &g_texts[id];
  t->count = 0;
  t->max_lines = max_lines;
  t->rtl = rtl;
  for (const char *c = words; *c && t->count < WORDS;) {
    t->words[t->count++] = (int)strtol(c, (char **)&c, 10);
    if (*c == '.') c++;
  }
}

static float lay(const Text *t, bool bounded, float width, int *lines, float *last) {
  int cur = -1;
  float longest = 0;
  *lines = 0;
  for (int k = 0; k < t->count; k++) {
    int w = t->words[k];
    if (cur < 0) {
      cur = w;
    } else if (!bounded || (cur + 1 + w) * CHAR_WIDTH <= width + 0.01f) {
      cur += 1 + w;
    } else {
      (*lines)++;
      longest = fmaxf(longest, cur * CHAR_WIDTH);
      cur = w;
    }
  }
  (*lines)++;
  *last = (cur < 0 ? 0 : cur) * CHAR_WIDTH;
  longest = fmaxf(longest, *last);
  if (t->max_lines > 0 && *lines > t->max_lines) {
    *lines = t->max_lines;
    if (bounded) longest = width;
  }
  return longest;
}

static SimplexLayoutTextMetrics measure(void *ctx, int64_t id, float width, SimplexLayoutWidthMode mode, float scale, SimplexLayoutDirection direction) {
  (void)ctx;
  (void)scale;
  (void)direction;
  g_calls++;
  const Text *t = &g_texts[id];
  int lines, unused_lines;
  float last, unused_last;
  bool bounded = mode != SIMPLEX_LAYOUT_UNBOUNDED;
  float longest = lay(t, bounded, width, &lines, &last);
  float max_content = lay(t, false, width, &unused_lines, &unused_last);
  SimplexLayoutTextMetrics m;
  m.width = mode == SIMPLEX_LAYOUT_UNBOUNDED ? max_content : mode == SIMPLEX_LAYOUT_EXACTLY ? width : fminf(max_content, width);
  m.height = lines * LINE_HEIGHT;
  m.firstBaseline = BASELINE;
  m.lastBaseline = BASELINE + LINE_HEIGHT * (float)(lines - 1);
  m.lastLineEnd = last;
  m.longestLine = bounded ? fminf(longest, width) : longest;
  m.lineCount = lines;
  m.direction = t->rtl ? SIMPLEX_LAYOUT_RTL : SIMPLEX_LAYOUT_LTR;
  return m;
}

static SimplexLayoutValue points(float value) {
  SimplexLayoutValue v = {SIMPLEX_LAYOUT_POINTS, value};
  return v;
}

static bool frame_is(SimplexLayoutTree *tree, SimplexLayoutNode node, float x, float y, float w, float h) {
  SimplexLayoutFrame f;
  if (simplex_layout_frame(tree, node, &f) != SIMPLEX_LAYOUT_OK) return false;
  bool same = f.x == x && f.y == y && f.width == w && f.height == h;
  if (!same) printf("  node %u: %g %g %g %g, expected %g %g %g %g\n", node, f.x, f.y, f.width, f.height, x, y, w, h);
  return same;
}

static SimplexLayoutTree *bubble(SimplexLayoutTextWidth mode) {
  SimplexLayoutTree *tree = simplex_layout_tree_new(measure, NULL, 1);
  set_text(3, "5", 1, false);
  set_text(5, "10.8.12", 0, false);
  simplex_layout_box(tree, 100);
  simplex_layout_box(tree, 101);
  simplex_layout_box(tree, 102);
  simplex_layout_text(tree, 103, 3);
  simplex_layout_box(tree, 104);
  simplex_layout_text(tree, 105, 5);
  simplex_layout_box(tree, 106);
  simplex_layout_style_value(tree, 100, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, points(300));
  simplex_layout_style_enum(tree, 100, SIMPLEX_LAYOUT_S_ALIGN_ITEMS, SIMPLEX_LAYOUT_ALIGN_START);
  simplex_layout_style_value(tree, 101, SIMPLEX_LAYOUT_S_MAX_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, points(240));
  simplex_layout_style_value(tree, 102, SIMPLEX_LAYOUT_S_PADDING, SIMPLEX_LAYOUT_EDGE_VERTICAL, points(6));
  simplex_layout_style_value(tree, 102, SIMPLEX_LAYOUT_S_PADDING, SIMPLEX_LAYOUT_EDGE_HORIZONTAL, points(12));
  simplex_layout_style_value(tree, 104, SIMPLEX_LAYOUT_S_PADDING, SIMPLEX_LAYOUT_EDGE_VERTICAL, points(7));
  simplex_layout_style_value(tree, 104, SIMPLEX_LAYOUT_S_PADDING, SIMPLEX_LAYOUT_EDGE_HORIZONTAL, points(12));
  simplex_layout_style_value(tree, 106, SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, points(1));
  simplex_layout_style_enum(tree, 103, SIMPLEX_LAYOUT_S_TEXT_WIDTH, mode);
  simplex_layout_style_enum(tree, 105, SIMPLEX_LAYOUT_S_TEXT_WIDTH, mode);
  SimplexLayoutNode root[] = {101}, column[] = {102, 104, 106}, header[] = {103}, body[] = {105};
  simplex_layout_set_children(tree, 100, root, 1);
  simplex_layout_set_children(tree, 101, column, 3);
  simplex_layout_set_children(tree, 102, header, 1);
  simplex_layout_set_children(tree, 104, body, 1);
  return tree;
}

static void text_widths(void) {
  SimplexLayoutTree *fit = bubble(SIMPLEX_LAYOUT_TEXT_FIT);
  SimplexLayoutResult result = simplex_layout_layout(fit, 100, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  bool frames = frame_is(fit, 101, 0, 0, 176, 87) && frame_is(fit, 103, 12, 6, 152, 20) && frame_is(fit, 104, 0, 32, 176, 54) && frame_is(fit, 105, 12, 7, 152, 40);
  check(result == SIMPLEX_LAYOUT_OK && frames, "fit mode: the bubble of record I1 as wide as its longest line");
  SimplexLayoutTree *css = bubble(SIMPLEX_LAYOUT_TEXT_CSS);
  result = simplex_layout_layout(css, 100, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  frames = frame_is(css, 101, 0, 0, 240, 87) && frame_is(css, 103, 12, 6, 216, 20) && frame_is(css, 104, 0, 32, 240, 54) && frame_is(css, 105, 12, 7, 216, 40);
  check(result == SIMPLEX_LAYOUT_OK && frames, "CSS mode: the bubble of record I1 at its maximum width, the wrapped text as wide as its box");
  result = simplex_layout_layout(fit, 100, 300, INFINITY, SIMPLEX_LAYOUT_RTL);
  frames = frame_is(fit, 101, 124, 0, 176, 87) && frame_is(fit, 105, 12, 7, 152, 40);
  check(result == SIMPLEX_LAYOUT_OK && frames, "right to left: frames mirrored in their parents");
  simplex_layout_tree_free(fit);
  simplex_layout_tree_free(css);
}

static void incremental(void) {
  SimplexLayoutTree *tree = bubble(SIMPLEX_LAYOUT_TEXT_FIT);
  simplex_layout_layout(tree, 100, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  g_calls = 0;
  SimplexLayoutResult result = simplex_layout_layout(tree, 100, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  SimplexLayoutNode changed[16];
  int count = simplex_layout_changed(tree, changed, 16);
  check(result == SIMPLEX_LAYOUT_OK && g_calls == 0 && count == 0, "an unchanged tree: %d measure calls, %d changed frames", g_calls, count);
  SimplexLayoutFrame before[7];
  for (int k = 0; k < 7; k++) simplex_layout_frame(tree, 100 + (SimplexLayoutNode)k, &before[k]);
  set_text(5, "10.8.12.30", 0, false);
  simplex_layout_text_changed(tree, 105);
  g_calls = 0;
  result = simplex_layout_layout(tree, 100, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  count = simplex_layout_changed(tree, changed, 16);
  bool listed = true;
  for (int k = 0; k < 7; k++) {
    SimplexLayoutFrame after;
    simplex_layout_frame(tree, 100 + (SimplexLayoutNode)k, &after);
    bool differs = memcmp(&before[k], &after, sizeof after) != 0, found = false;
    for (int j = 0; j < count && j < 16; j++) found = found || changed[j] == 100 + (SimplexLayoutNode)k;
    listed = listed && differs == found;
  }
  check(result == SIMPLEX_LAYOUT_OK && g_calls == 1 && listed && frame_is(tree, 105, 12, 7, 216, 60), "one changed text: %d measure call; the %d nodes whose frames changed listed", g_calls, count);
  float width, scale;
  SimplexLayoutWidthMode mode;
  result = simplex_layout_text_call(tree, 105, &width, &mode, &scale);
  check(result == SIMPLEX_LAYOUT_OK && width == 216 && mode == SIMPLEX_LAYOUT_AT_MOST && scale == 1, "the measure call of a text's frame: %g, mode %d, scale %g", width, mode, scale);
  simplex_layout_tree_free(tree);
}

static void flexed_sibling(void) {
  SimplexLayoutTree *tree = simplex_layout_tree_new(measure, NULL, 1);
  set_text(1, "12.12.12.11", 0, false);
  set_text(2, "12.12", 0, false);
  simplex_layout_box(tree, 1);
  simplex_layout_box(tree, 2);
  simplex_layout_text(tree, 3, 1);
  simplex_layout_text(tree, 4, 2);
  simplex_layout_style_value(tree, 1, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, points(300));
  simplex_layout_style_enum(tree, 2, SIMPLEX_LAYOUT_S_FLEX_DIRECTION, SIMPLEX_LAYOUT_FLEX_ROW);
  simplex_layout_style_enum(tree, 2, SIMPLEX_LAYOUT_S_JUSTIFY, SIMPLEX_LAYOUT_JUSTIFY_SPACE_BETWEEN);
  simplex_layout_style_enum(tree, 2, SIMPLEX_LAYOUT_S_ALIGN_ITEMS, SIMPLEX_LAYOUT_ALIGN_CENTER);
  simplex_layout_style_float(tree, 3, SIMPLEX_LAYOUT_S_SHRINK, 1);
  simplex_layout_style_float(tree, 4, SIMPLEX_LAYOUT_S_SHRINK, 1);
  simplex_layout_set_children(tree, 1, (SimplexLayoutNode[]){2}, 1);
  simplex_layout_set_children(tree, 2, (SimplexLayoutNode[]){3, 4}, 2);
  SimplexLayoutResult first = simplex_layout_layout(tree, 1, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  bool shrunk = frame_is(tree, 3, 0, 0, 200, 40) && frame_is(tree, 4, 200, 0, 100, 40);
  simplex_layout_text_changed(tree, 4);
  SimplexLayoutResult again = simplex_layout_layout(tree, 1, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  bool kept = frame_is(tree, 3, 0, 0, 200, 40) && frame_is(tree, 4, 200, 0, 100, 40);
  check(first == SIMPLEX_LAYOUT_OK && again == SIMPLEX_LAYOUT_OK && shrunk && kept, "two shrinking texts by CSS's flex base sizes, record IRa; the unchanged one keeps its size when the other one changes");
  simplex_layout_tree_free(tree);
}

static void trail(void) {
  SimplexLayoutTree *tree = simplex_layout_tree_new(measure, NULL, 1);
  set_text(1, "6.6.6.6.6", 0, false);
  set_text(2, "5", 1, false);
  simplex_layout_box(tree, 1);
  simplex_layout_box(tree, 2);
  simplex_layout_text(tree, 3, 1);
  simplex_layout_text(tree, 4, 2);
  simplex_layout_style_value(tree, 1, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, points(300));
  simplex_layout_style_enum(tree, 1, SIMPLEX_LAYOUT_S_ALIGN_ITEMS, SIMPLEX_LAYOUT_ALIGN_START);
  simplex_layout_style_value(tree, 2, SIMPLEX_LAYOUT_S_MAX_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, points(240));
  simplex_layout_style_value(tree, 2, SIMPLEX_LAYOUT_S_PADDING, SIMPLEX_LAYOUT_EDGE_VERTICAL, points(7));
  simplex_layout_style_value(tree, 2, SIMPLEX_LAYOUT_S_PADDING, SIMPLEX_LAYOUT_EDGE_HORIZONTAL, points(12));
  simplex_layout_style_enum(tree, 3, SIMPLEX_LAYOUT_S_TEXT_WIDTH, SIMPLEX_LAYOUT_TEXT_FIT);
  simplex_layout_style_enum(tree, 4, SIMPLEX_LAYOUT_S_POSITION_TYPE, SIMPLEX_LAYOUT_POSITION_ABSOLUTE);
  simplex_layout_style_value(tree, 4, SIMPLEX_LAYOUT_S_MARGIN, SIMPLEX_LAYOUT_EDGE_START, points(8));
  SimplexLayoutNode root[] = {2}, bubble[] = {3, 4};
  simplex_layout_set_children(tree, 1, root, 1);
  simplex_layout_set_children(tree, 2, bubble, 2);
  simplex_layout_trail(tree, 3, 4, SIMPLEX_LAYOUT_TRAIL_BELOW_IF_DIRECTIONS_DIFFER);
  SimplexLayoutResult result = simplex_layout_layout(tree, 1, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  bool frames = frame_is(tree, 2, 0, 0, 240, 54) && frame_is(tree, 3, 12, 7, 216, 40) && frame_is(tree, 4, 68, 27, 40, 20);
  check(result == SIMPLEX_LAYOUT_OK && frames, "the trailer after the last line, record I7a");
  simplex_layout_tree_free(tree);
}

static void references(void) {
  SimplexLayoutTree *tree = simplex_layout_tree_new(measure, NULL, 1);
  set_text(1, "8.8.8.8", 3, false);
  simplex_layout_box(tree, 1);
  simplex_layout_box(tree, 2);
  simplex_layout_box(tree, 3);
  simplex_layout_text(tree, 4, 1);
  simplex_layout_box(tree, 5);
  simplex_layout_style_value(tree, 1, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, points(300));
  simplex_layout_style_enum(tree, 1, SIMPLEX_LAYOUT_S_ALIGN_ITEMS, SIMPLEX_LAYOUT_ALIGN_START);
  simplex_layout_style_value(tree, 3, SIMPLEX_LAYOUT_S_PADDING, SIMPLEX_LAYOUT_EDGE_ALL, points(10));
  simplex_layout_style_enum(tree, 4, SIMPLEX_LAYOUT_S_TEXT_WIDTH, SIMPLEX_LAYOUT_TEXT_FIT);
  simplex_layout_style_value(tree, 5, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, points(200));
  simplex_layout_style_value(tree, 5, SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, points(100));
  SimplexLayoutNode root[] = {2}, column[] = {3, 5}, quote[] = {4};
  simplex_layout_set_children(tree, 1, root, 1);
  simplex_layout_set_children(tree, 2, column, 2);
  simplex_layout_set_children(tree, 3, quote, 1);
  SimplexLayoutResult ref = simplex_layout_ref(tree, 3, SIMPLEX_LAYOUT_MAX_WIDTH, 5, SIMPLEX_LAYOUT_WIDTH, 1, 0);
  SimplexLayoutResult result = simplex_layout_layout(tree, 1, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  bool frames = frame_is(tree, 2, 0, 0, 200, 160) && frame_is(tree, 3, 0, 0, 200, 60) && frame_is(tree, 4, 10, 10, 180, 40) && frame_is(tree, 5, 0, 60, 200, 100);
  check(ref == SIMPLEX_LAYOUT_OK && result == SIMPLEX_LAYOUT_OK && frames, "a maximum width referenced to the image's width, record K2");
  ref = simplex_layout_ref(tree, 3, SIMPLEX_LAYOUT_MAX_WIDTH, 5, SIMPLEX_LAYOUT_WIDTH, 0.5f, 0);
  result = simplex_layout_layout(tree, 1, 300, INFINITY, SIMPLEX_LAYOUT_LTR);
  frames = frame_is(tree, 3, 0, 0, 100, 80) && frame_is(tree, 4, 10, 10, 80, 60);
  check(ref == SIMPLEX_LAYOUT_OK && result == SIMPLEX_LAYOUT_OK && frames, "a second reference to the same property replaces the first");
  check(simplex_layout_ref(tree, 5, SIMPLEX_LAYOUT_WIDTH, 3, SIMPLEX_LAYOUT_WIDTH, 1, 0) == SIMPLEX_LAYOUT_CYCLE, "a reference that closes a cycle refused");
  simplex_layout_remove(tree, 5);
  check(simplex_layout_layout(tree, 1, 300, INFINITY, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_BAD_REF, "a reference to a removed node refused at layout");
  simplex_layout_remove(tree, 3);
  check(simplex_layout_layout(tree, 1, 300, INFINITY, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_OK, "the tree laid out after the target is removed");
  simplex_layout_tree_free(tree);
}

static void errors(void) {
  SimplexLayoutTree *tree = simplex_layout_tree_new(measure, NULL, 1);
  set_text(1, "5", 0, false);
  check(simplex_layout_tree_new(NULL, NULL, 1) == NULL && simplex_layout_tree_new(measure, NULL, 0) == NULL, "a tree without a measurer or with a zero point scale refused");
  check(simplex_layout_box(NULL, 1) == SIMPLEX_LAYOUT_BAD_ARG, "no tree: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_box(tree, 1) == SIMPLEX_LAYOUT_OK && simplex_layout_box(tree, 1) == SIMPLEX_LAYOUT_BAD_ARG, "an id in use: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_text(tree, 2, 1) == SIMPLEX_LAYOUT_OK && simplex_layout_set_children(tree, 2, (SimplexLayoutNode[]){1}, 1) == SIMPLEX_LAYOUT_BAD_ARG, "children of a text: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_style_enum(tree, 9, SIMPLEX_LAYOUT_S_WRAP, SIMPLEX_LAYOUT_WRAP) == SIMPLEX_LAYOUT_NO_NODE, "an unknown node: SIMPLEX_LAYOUT_NO_NODE");
  check(simplex_layout_style_enum(tree, 1, SIMPLEX_LAYOUT_S_JUSTIFY, 99) == SIMPLEX_LAYOUT_BAD_ARG && simplex_layout_style_enum(tree, 1, (SimplexLayoutEnumStyle)99, 0) == SIMPLEX_LAYOUT_BAD_ARG, "an enumeration value out of range: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_style_enum(tree, 1, SIMPLEX_LAYOUT_S_TEXT_WIDTH, SIMPLEX_LAYOUT_TEXT_FIT) == SIMPLEX_LAYOUT_BAD_ARG && simplex_layout_style_enum(tree, 2, SIMPLEX_LAYOUT_S_TEXT_WIDTH, SIMPLEX_LAYOUT_TEXT_FIT) == SIMPLEX_LAYOUT_OK, "a text width mode of a box: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_style_float(tree, 1, SIMPLEX_LAYOUT_S_GROW, NAN) == SIMPLEX_LAYOUT_BAD_ARG && simplex_layout_style_float(tree, 1, SIMPLEX_LAYOUT_S_GROW, -1) == SIMPLEX_LAYOUT_BAD_ARG, "a grow factor that is not a number or negative: SIMPLEX_LAYOUT_BAD_ARG");
  SimplexLayoutValue percent = {SIMPLEX_LAYOUT_PERCENT, 10};
  check(simplex_layout_style_value(tree, 1, SIMPLEX_LAYOUT_S_MARGIN, SIMPLEX_LAYOUT_EDGE_ALL, percent) == SIMPLEX_LAYOUT_BAD_ARG && simplex_layout_style_value(tree, 1, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_TOP, points(1)) == SIMPLEX_LAYOUT_BAD_ARG, "a percentage margin or a width with an edge: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_box(tree, 3) == SIMPLEX_LAYOUT_OK && simplex_layout_set_children(tree, 1, (SimplexLayoutNode[]){3}, 1) == SIMPLEX_LAYOUT_OK && simplex_layout_set_children(tree, 3, (SimplexLayoutNode[]){1}, 1) == SIMPLEX_LAYOUT_CYCLE, "a child that contains its parent: SIMPLEX_LAYOUT_CYCLE");
  check(simplex_layout_set_children(tree, 1, (SimplexLayoutNode[]){3, 3}, 2) == SIMPLEX_LAYOUT_BAD_ARG, "a child listed twice: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_layout(tree, 3, 100, 100, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_BAD_ARG && simplex_layout_layout(tree, 1, -1, 100, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_BAD_ARG, "a root with a parent or a negative width: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_trail(tree, 1, 3, SIMPLEX_LAYOUT_TRAIL_BELOW_IF_RTL) == SIMPLEX_LAYOUT_BAD_ARG && simplex_layout_trail(tree, 2, 3, SIMPLEX_LAYOUT_TRAIL_BELOW_IF_RTL) == SIMPLEX_LAYOUT_OK && simplex_layout_layout(tree, 1, 100, 100, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_BAD_REF, "a trail of a box refused; a trailer that is not an absolutely positioned sibling refused at layout");
  check(simplex_layout_remove(tree, 2) == SIMPLEX_LAYOUT_OK && simplex_layout_layout(tree, 1, 100, 100, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_OK, "the tree laid out after that text is removed");
  check(simplex_layout_ref(tree, 3, SIMPLEX_LAYOUT_WIDTH, 1, SIMPLEX_LAYOUT_MIN_WIDTH, 1, 0) == SIMPLEX_LAYOUT_BAD_ARG && simplex_layout_ref(tree, 3, SIMPLEX_LAYOUT_WIDTH, 1, SIMPLEX_LAYOUT_WIDTH, INFINITY, 0) == SIMPLEX_LAYOUT_BAD_ARG, "a size reference to a minimum, or an infinite factor: SIMPLEX_LAYOUT_BAD_ARG");
  check(simplex_layout_ref(tree, 3, SIMPLEX_LAYOUT_WIDTH, 1, SIMPLEX_LAYOUT_WIDTH, 1, 0) == SIMPLEX_LAYOUT_OK && simplex_layout_layout(tree, 1, 100, 100, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_BAD_REF, "a reference to the target's parent refused at layout");
  check(simplex_layout_remove(tree, 3) == SIMPLEX_LAYOUT_OK && simplex_layout_layout(tree, 1, 100, 100, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_OK, "the tree laid out after the reference's target is removed");
  simplex_layout_tree_free(tree);
}

static void ids(void) {
  SimplexLayoutTree *tree = simplex_layout_tree_new(measure, NULL, 1);
  SimplexLayoutNode many[200];
  bool made = simplex_layout_box(tree, 0xfffffff0u) == SIMPLEX_LAYOUT_OK;
  for (int k = 0; k < 200; k++) {
    many[k] = 0x10000u * (SimplexLayoutNode)k + 7;
    made = made && simplex_layout_box(tree, many[k]) == SIMPLEX_LAYOUT_OK && simplex_layout_style_value(tree, many[k], SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, points(10)) == SIMPLEX_LAYOUT_OK;
  }
  made = made && simplex_layout_set_children(tree, 0xfffffff0u, many, 200) == SIMPLEX_LAYOUT_OK && simplex_layout_layout(tree, 0xfffffff0u, 100, INFINITY, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_OK;
  bool removed = true;
  for (int k = 0; k < 200; k += 2) removed = removed && simplex_layout_remove(tree, many[k]) == SIMPLEX_LAYOUT_OK;
  for (int k = 0; k < 200; k += 2) removed = removed && simplex_layout_style_value(tree, many[k], SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, points(10)) == SIMPLEX_LAYOUT_NO_NODE;
  for (int k = 0; k < 200; k += 2) removed = removed && simplex_layout_box(tree, many[k]) == SIMPLEX_LAYOUT_OK;
  bool laid = simplex_layout_layout(tree, 0xfffffff0u, 100, INFINITY, SIMPLEX_LAYOUT_LTR) == SIMPLEX_LAYOUT_OK && frame_is(tree, 0xfffffff0u, 0, 0, 100, 1000) && frame_is(tree, many[199], 0, 990, 100, 10);
  check(made && removed && laid, "caller ids anywhere in 32 bits, removed and given again");
  simplex_layout_tree_free(tree);
}

static void point_scale(void) {
  SimplexLayoutTree *tree = simplex_layout_tree_new(measure, NULL, 2);
  simplex_layout_box(tree, 1);
  simplex_layout_box(tree, 2);
  simplex_layout_style_value(tree, 2, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, points(10.3f));
  simplex_layout_style_value(tree, 2, SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, points(10.2f));
  simplex_layout_style_value(tree, 2, SIMPLEX_LAYOUT_S_MARGIN, SIMPLEX_LAYOUT_EDGE_START, points(0.3f));
  simplex_layout_style_enum(tree, 1, SIMPLEX_LAYOUT_S_ALIGN_ITEMS, SIMPLEX_LAYOUT_ALIGN_START);
  simplex_layout_set_children(tree, 1, (SimplexLayoutNode[]){2}, 1);
  SimplexLayoutResult result = simplex_layout_layout(tree, 1, 100, 100, SIMPLEX_LAYOUT_LTR);
  check(result == SIMPLEX_LAYOUT_OK && frame_is(tree, 2, 0.5f, 0, 10, 10), "frames rounded to the pixels of point scale 2");
  simplex_layout_tree_free(tree);
}

int main(void) {
  text_widths();
  incremental();
  flexed_sibling();
  trail();
  references();
  errors();
  ids();
  point_scale();
  printf("%s: %d failed\n", g_failures == 0 ? "PASS" : "FAIL", g_failures);
  return g_failures == 0 ? 0 : 1;
}
