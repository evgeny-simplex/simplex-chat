#ifndef SIMPLEX_STREAM_H
#define SIMPLEX_STREAM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SIMPLEX_STREAM_MAGIC 0x31535853u
#define SIMPLEX_STREAM_VERSION 1
#define SIMPLEX_STREAM_STREAMS 16
#define SIMPLEX_STREAM_F_EVENTS 1

typedef struct {
  uint32_t magic;
  uint16_t version;
  uint16_t flags;
  uint32_t stream;
  uint32_t seq;
  uint32_t used;
  uint32_t poolOff;
  uint32_t poolUsed;
  uint32_t capacity;
  uint64_t opened;
} simplex_stream_block;

typedef struct {
  uint16_t op;
  uint16_t size;
  uint32_t node;
} simplex_stream_rec;

enum {
  SIMPLEX_STREAM_NOP = 0,
  SIMPLEX_STREAM_NODE_NEW = 1,
  SIMPLEX_STREAM_NODE_MOVE = 2,
  SIMPLEX_STREAM_NODE_DROP = 3,
  SIMPLEX_STREAM_STYLE = 4,
  SIMPLEX_STREAM_PAINT = 5,
  SIMPLEX_STREAM_TEXT = 6,
  SIMPLEX_STREAM_A11Y = 7,
  SIMPLEX_STREAM_INPUT = 8,
  SIMPLEX_STREAM_FIELD = 9,
  SIMPLEX_STREAM_HINT = 10,
  SIMPLEX_STREAM_LIST = 11,
  SIMPLEX_STREAM_OPS = 12,
  SIMPLEX_STREAM_EV_TAP = 64,
  SIMPLEX_STREAM_EV_ACTION = 65,
  SIMPLEX_STREAM_EV_RANGE = 66,
  SIMPLEX_STREAM_EV_COMMAND = 67
};

enum { SIMPLEX_STREAM_KIND_BOX, SIMPLEX_STREAM_KIND_TEXT, SIMPLEX_STREAM_KIND_IMAGE, SIMPLEX_STREAM_KIND_ICON, SIMPLEX_STREAM_KIND_FIELD };

enum { SIMPLEX_STREAM_ANIM_NONE, SIMPLEX_STREAM_ANIM_DEFAULT, SIMPLEX_STREAM_ANIM_EMPHASISED };

enum {
  SIMPLEX_STREAM_S_DIRECTION,
  SIMPLEX_STREAM_S_JUSTIFY,
  SIMPLEX_STREAM_S_ALIGN_ITEMS,
  SIMPLEX_STREAM_S_ALIGN_SELF,
  SIMPLEX_STREAM_S_GROW,
  SIMPLEX_STREAM_S_SHRINK,
  SIMPLEX_STREAM_S_WIDTH,
  SIMPLEX_STREAM_S_HEIGHT,
  SIMPLEX_STREAM_S_MIN_WIDTH,
  SIMPLEX_STREAM_S_MIN_HEIGHT,
  SIMPLEX_STREAM_S_MARGIN,
  SIMPLEX_STREAM_S_PADDING,
  SIMPLEX_STREAM_S_GAP,
  SIMPLEX_STREAM_S_TEXT_ROLE,
  SIMPLEX_STREAM_S_MAX_LINES
};

enum { SIMPLEX_STREAM_U_POINTS, SIMPLEX_STREAM_U_PERCENT, SIMPLEX_STREAM_U_AUTO, SIMPLEX_STREAM_U_ENUM };

enum { SIMPLEX_STREAM_E_TOP, SIMPLEX_STREAM_E_BOTTOM, SIMPLEX_STREAM_E_START, SIMPLEX_STREAM_E_END, SIMPLEX_STREAM_E_HORIZONTAL, SIMPLEX_STREAM_E_VERTICAL, SIMPLEX_STREAM_E_ALL };

enum { SIMPLEX_STREAM_RUN_BOLD = 1, SIMPLEX_STREAM_RUN_ITALIC = 2, SIMPLEX_STREAM_RUN_LINK = 4, SIMPLEX_STREAM_RUN_MENTION = 8 };

typedef struct {
  simplex_stream_rec h;
  uint16_t kind;
  uint16_t animation;
  uint32_t parent;
  uint64_t key;
} simplex_stream_new_rec;

typedef struct {
  simplex_stream_rec h;
  uint32_t parent;
  uint16_t animation;
  uint16_t pad;
  uint64_t key;
} simplex_stream_move_rec;

typedef struct {
  simplex_stream_rec h;
  uint16_t animation;
  uint16_t pad;
  uint32_t pad2;
} simplex_stream_drop_rec;

typedef struct {
  simplex_stream_rec h;
  uint16_t prop;
  uint8_t edge;
  uint8_t unit;
  float value;
} simplex_stream_style_rec;

typedef struct {
  simplex_stream_rec h;
  uint16_t background;
  uint16_t tint;
  float radius;
  float opacity;
  uint32_t pad;
} simplex_stream_paint_rec;

typedef struct {
  simplex_stream_rec h;
  uint32_t off;
  uint32_t len;
  uint32_t runCount;
  uint32_t runsOff;
} simplex_stream_text_rec;

typedef struct {
  uint32_t start;
  uint32_t end;
  uint16_t style;
  uint16_t role;
} simplex_stream_run;

typedef struct {
  simplex_stream_rec h;
  uint16_t role;
  uint16_t actions;
  uint32_t labelOff;
  uint32_t labelLen;
  uint32_t pad;
} simplex_stream_a11y_rec;

typedef struct {
  simplex_stream_rec h;
  uint32_t tap;
  uint32_t longPress;
} simplex_stream_input_rec;

typedef struct {
  simplex_stream_rec h;
  uint32_t count;
  uint32_t from;
  uint32_t to;
  uint32_t pad;
} simplex_stream_list_rec;

typedef struct {
  simplex_stream_rec h;
  uint32_t a;
  uint32_t b;
} simplex_stream_ev;

int simplex_stream_open(uint32_t stream, uint32_t capacity);
void simplex_stream_close(uint32_t stream);

int simplex_stream_begin(uint32_t stream);
void simplex_stream_end(uint32_t stream);

int simplex_stream_node_new(uint32_t stream, uint32_t node, uint16_t kind, uint32_t parent, uint64_t key, uint16_t animation);
int simplex_stream_node_move(uint32_t stream, uint32_t node, uint32_t parent, uint64_t key, uint16_t animation);
int simplex_stream_node_drop(uint32_t stream, uint32_t node, uint16_t animation);
int simplex_stream_style(uint32_t stream, uint32_t node, uint16_t prop, uint8_t edge, uint8_t unit, float value);
int simplex_stream_paint(uint32_t stream, uint32_t node, uint16_t background, uint16_t tint, float radius, float opacity);
int simplex_stream_text(uint32_t stream, uint32_t node, const char *utf8, uint32_t len, const simplex_stream_run *runs, uint32_t runCount);
int simplex_stream_a11y(uint32_t stream, uint32_t node, uint16_t role, uint16_t actions, const char *label, uint32_t len);
int simplex_stream_input(uint32_t stream, uint32_t node, uint32_t tap, uint32_t longPress);
int simplex_stream_list(uint32_t stream, uint32_t node, uint32_t count, uint32_t from, uint32_t to);

simplex_stream_rec *simplex_stream_reserve(uint32_t stream, uint32_t node, uint16_t op, uint16_t prop, uint16_t size);
void *simplex_stream_pool_reserve(uint32_t stream, uint32_t len, uint32_t align, uint32_t *off);

simplex_stream_block *simplex_stream_take(uint32_t stream);
int simplex_stream_wait(const uint32_t *streams, uint32_t n, int64_t timeoutNs);
void simplex_stream_return(simplex_stream_block *b);
int simplex_stream_event(uint32_t stream, const void *rec, uint32_t size);
simplex_stream_block *simplex_stream_take_events(uint32_t stream);

const simplex_stream_rec *simplex_stream_first(const simplex_stream_block *b);
const simplex_stream_rec *simplex_stream_next(const simplex_stream_block *b, const simplex_stream_rec *r);
const char *simplex_stream_pool(const simplex_stream_block *b, uint32_t off);
uint64_t simplex_stream_now(void);

#ifdef __cplusplus
}
#endif

#endif
