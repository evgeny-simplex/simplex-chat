#ifndef SXV_H
#define SXV_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SXV_MAGIC 0x31565853u
#define SXV_VERSION 1
#define SXV_STREAMS 16
#define SXV_F_EVENTS 1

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
} sxv_block;

typedef struct {
  uint16_t op;
  uint16_t size;
  uint32_t node;
} sxv_rec;

enum {
  SXV_NOP = 0,
  SXV_NODE_NEW = 1,
  SXV_NODE_MOVE = 2,
  SXV_NODE_DROP = 3,
  SXV_STYLE = 4,
  SXV_PAINT = 5,
  SXV_TEXT = 6,
  SXV_A11Y = 7,
  SXV_INPUT = 8,
  SXV_FIELD = 9,
  SXV_HINT = 10,
  SXV_LIST = 11,
  SXV_OPS = 12,
  SXV_EV_TAP = 64,
  SXV_EV_ACTION = 65,
  SXV_EV_RANGE = 66,
  SXV_EV_COMMAND = 67
};

enum { SXV_KIND_BOX, SXV_KIND_TEXT, SXV_KIND_IMAGE, SXV_KIND_ICON, SXV_KIND_FIELD };

enum { SXV_ANIM_NONE, SXV_ANIM_DEFAULT, SXV_ANIM_EMPHASISED };

enum {
  SXV_S_DIRECTION,
  SXV_S_JUSTIFY,
  SXV_S_ALIGN_ITEMS,
  SXV_S_ALIGN_SELF,
  SXV_S_GROW,
  SXV_S_SHRINK,
  SXV_S_WIDTH,
  SXV_S_HEIGHT,
  SXV_S_MIN_WIDTH,
  SXV_S_MIN_HEIGHT,
  SXV_S_MARGIN,
  SXV_S_PADDING,
  SXV_S_GAP,
  SXV_S_TEXT_ROLE,
  SXV_S_MAX_LINES
};

enum { SXV_U_POINTS, SXV_U_PERCENT, SXV_U_AUTO, SXV_U_ENUM };

enum { SXV_E_TOP, SXV_E_BOTTOM, SXV_E_START, SXV_E_END, SXV_E_HORIZONTAL, SXV_E_VERTICAL, SXV_E_ALL };

enum { SXV_RUN_BOLD = 1, SXV_RUN_ITALIC = 2, SXV_RUN_LINK = 4, SXV_RUN_MENTION = 8 };

typedef struct {
  sxv_rec h;
  uint16_t kind;
  uint16_t animation;
  uint32_t parent;
  uint64_t key;
} sxv_new_rec;

typedef struct {
  sxv_rec h;
  uint32_t parent;
  uint16_t animation;
  uint16_t pad;
  uint64_t key;
} sxv_move_rec;

typedef struct {
  sxv_rec h;
  uint16_t animation;
  uint16_t pad;
  uint32_t pad2;
} sxv_drop_rec;

typedef struct {
  sxv_rec h;
  uint16_t prop;
  uint8_t edge;
  uint8_t unit;
  float value;
} sxv_style_rec;

typedef struct {
  sxv_rec h;
  uint16_t background;
  uint16_t tint;
  float radius;
  float opacity;
  uint32_t pad;
} sxv_paint_rec;

typedef struct {
  sxv_rec h;
  uint32_t off;
  uint32_t len;
  uint32_t runCount;
  uint32_t runsOff;
} sxv_text_rec;

typedef struct {
  uint32_t start;
  uint32_t end;
  uint16_t style;
  uint16_t role;
} sxv_run;

typedef struct {
  sxv_rec h;
  uint16_t role;
  uint16_t actions;
  uint32_t labelOff;
  uint32_t labelLen;
  uint32_t pad;
} sxv_a11y_rec;

typedef struct {
  sxv_rec h;
  uint32_t tap;
  uint32_t longPress;
} sxv_input_rec;

typedef struct {
  sxv_rec h;
  uint32_t count;
  uint32_t from;
  uint32_t to;
  uint32_t pad;
} sxv_list_rec;

typedef struct {
  sxv_rec h;
  uint32_t a;
  uint32_t b;
} sxv_ev;

int sxv_open(uint32_t stream, uint32_t capacity);
void sxv_close(uint32_t stream);

int sxv_begin(uint32_t stream);
void sxv_end(uint32_t stream);

int sxv_node_new(uint32_t stream, uint32_t node, uint16_t kind, uint32_t parent, uint64_t key, uint16_t animation);
int sxv_node_move(uint32_t stream, uint32_t node, uint32_t parent, uint64_t key, uint16_t animation);
int sxv_node_drop(uint32_t stream, uint32_t node, uint16_t animation);
int sxv_style(uint32_t stream, uint32_t node, uint16_t prop, uint8_t edge, uint8_t unit, float value);
int sxv_paint(uint32_t stream, uint32_t node, uint16_t background, uint16_t tint, float radius, float opacity);
int sxv_text(uint32_t stream, uint32_t node, const char *utf8, uint32_t len, const sxv_run *runs, uint32_t runCount);
int sxv_a11y(uint32_t stream, uint32_t node, uint16_t role, uint16_t actions, const char *label, uint32_t len);
int sxv_input(uint32_t stream, uint32_t node, uint32_t tap, uint32_t longPress);
int sxv_list(uint32_t stream, uint32_t node, uint32_t count, uint32_t from, uint32_t to);

sxv_block *sxv_take(uint32_t stream);
int sxv_wait(const uint32_t *streams, uint32_t n, int64_t timeoutNs);
void sxv_return(sxv_block *b);
int sxv_event(uint32_t stream, const void *rec, uint32_t size);
sxv_block *sxv_take_events(uint32_t stream);

const sxv_rec *sxv_first(const sxv_block *b);
const sxv_rec *sxv_next(const sxv_block *b, const sxv_rec *r);
const char *sxv_pool(const sxv_block *b, uint32_t off);
uint64_t sxv_now(void);

#ifdef __cplusplus
}
#endif

#endif
