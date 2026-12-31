#ifndef CHAT_MODEL_H
#define CHAT_MODEL_H

#include <stddef.h>
#include <stdint.h>

#define CHAT_MODEL_CHUNK_SIZE 65536u
#define CHAT_MODEL_PUT 1u
#define CHAT_MODEL_DELETE 2u

#define CHAT_MODEL_TYPE_SUBS_TOTAL 0u
#define CHAT_MODEL_TYPE_WIDGET 1u
#define CHAT_MODEL_TYPE_COUNT 2u

#define CHAT_MODEL_W 1u
#define CHAT_MODEL_R 2u
#define CHAT_MODEL_C 4u
#define CHAT_MODEL_O 8u

#define CHAT_MODEL_VIEW_NODE 1u
#define CHAT_MODEL_VIEW_STYLE 4u
#define CHAT_MODEL_VIEW_PAINT 5u
#define CHAT_MODEL_VIEW_TEXT 6u
#define CHAT_MODEL_VIEW_A11Y 7u
#define CHAT_MODEL_VIEW_INPUT 8u
#define CHAT_MODEL_VIEW_EV_TAP 64u

#define CHAT_MODEL_VIEW_KIND_BOX 0u
#define CHAT_MODEL_VIEW_KIND_TEXT 1u

#define CHAT_MODEL_VIEW_S_DIRECTION 0u
#define CHAT_MODEL_VIEW_S_JUSTIFY 1u
#define CHAT_MODEL_VIEW_S_ALIGN_ITEMS 2u
#define CHAT_MODEL_VIEW_S_ALIGN_SELF 3u
#define CHAT_MODEL_VIEW_S_GROW 4u
#define CHAT_MODEL_VIEW_S_SHRINK 5u
#define CHAT_MODEL_VIEW_S_WIDTH 6u
#define CHAT_MODEL_VIEW_S_HEIGHT 7u
#define CHAT_MODEL_VIEW_S_MIN_WIDTH 8u
#define CHAT_MODEL_VIEW_S_MIN_HEIGHT 9u
#define CHAT_MODEL_VIEW_S_MARGIN 10u
#define CHAT_MODEL_VIEW_S_PADDING 11u
#define CHAT_MODEL_VIEW_S_GAP 12u
#define CHAT_MODEL_VIEW_S_TEXT_ROLE 13u
#define CHAT_MODEL_VIEW_S_MAX_LINES 14u

#define CHAT_MODEL_VIEW_U_POINTS 0u
#define CHAT_MODEL_VIEW_U_PERCENT 1u
#define CHAT_MODEL_VIEW_U_AUTO 2u
#define CHAT_MODEL_VIEW_U_ENUM 3u

#define CHAT_MODEL_VIEW_E_TOP 0u
#define CHAT_MODEL_VIEW_E_BOTTOM 1u
#define CHAT_MODEL_VIEW_E_START 2u
#define CHAT_MODEL_VIEW_E_END 3u
#define CHAT_MODEL_VIEW_E_HORIZONTAL 4u
#define CHAT_MODEL_VIEW_E_VERTICAL 5u
#define CHAT_MODEL_VIEW_E_ALL 6u

#define CHAT_MODEL_VIEW_ROLE_BUTTON 1u

typedef struct {
  int64_t active;
  int64_t pending;
} chat_model_server_subs;

typedef struct {
  chat_model_server_subs subs;
  uint8_t has_session;
} chat_model_subs_total;

typedef struct {
  uint32_t type;
  uint32_t op;
  int64_t id;
  uint32_t off;
  uint32_t size;
} chat_model_write;

typedef struct {
  uint32_t type;
  uint32_t chunk;
  uint32_t off;
  uint32_t size;
} chat_model_read;

typedef struct {
  uint32_t records;
  uint32_t pool;
} chat_model_view;

typedef struct {
  uint16_t op;
  uint16_t size;
  uint32_t node;
} chat_model_view_rec;

typedef struct {
  chat_model_view_rec h;
  uint16_t kind;
  uint16_t animation;
  uint32_t parent;
  uint64_t key;
} chat_model_view_node_rec;

typedef struct {
  chat_model_view_rec h;
  uint16_t prop;
  uint8_t edge;
  uint8_t unit;
  float value;
} chat_model_view_style_rec;

typedef struct {
  chat_model_view_rec h;
  uint16_t background;
  uint16_t tint;
  float radius;
  float opacity;
  uint32_t pad;
} chat_model_view_paint_rec;

typedef struct {
  chat_model_view_rec h;
  uint32_t off;
  uint32_t len;
  uint32_t runCount;
  uint32_t runsOff;
} chat_model_view_text_rec;

typedef struct {
  chat_model_view_rec h;
  uint16_t role;
  uint16_t actions;
  uint32_t labelOff;
  uint32_t labelLen;
  uint32_t pad;
} chat_model_view_a11y_rec;

typedef struct {
  chat_model_view_rec h;
  uint32_t tap;
  uint32_t longPress;
} chat_model_view_input_rec;

typedef struct {
  uint32_t type;
  uint32_t op;
  int64_t id;
  uint32_t node;
  uint32_t action;
} chat_model_event;

_Static_assert(sizeof(chat_model_write) == 24 && offsetof(chat_model_write, off) == 16, "chat_model_write");
_Static_assert(sizeof(chat_model_read) == 16 && offsetof(chat_model_read, size) == 12, "chat_model_read");
_Static_assert(sizeof(chat_model_subs_total) == 24 && offsetof(chat_model_subs_total, subs.pending) == 8
  && offsetof(chat_model_subs_total, has_session) == 16, "chat_model_subs_total");
_Static_assert(sizeof(chat_model_view) == 8 && sizeof(chat_model_view_rec) == 8 && offsetof(chat_model_view_rec, node) == 4, "chat_model_view");
_Static_assert(sizeof(chat_model_view_node_rec) == 24 && offsetof(chat_model_view_node_rec, parent) == 12
  && offsetof(chat_model_view_node_rec, key) == 16, "chat_model_view_node_rec");
_Static_assert(sizeof(chat_model_view_style_rec) == 16 && offsetof(chat_model_view_style_rec, unit) == 11
  && offsetof(chat_model_view_style_rec, value) == 12, "chat_model_view_style_rec");
_Static_assert(sizeof(chat_model_view_paint_rec) == 24 && offsetof(chat_model_view_paint_rec, radius) == 12, "chat_model_view_paint_rec");
_Static_assert(sizeof(chat_model_view_text_rec) == 24 && offsetof(chat_model_view_text_rec, len) == 12, "chat_model_view_text_rec");
_Static_assert(sizeof(chat_model_view_a11y_rec) == 24 && offsetof(chat_model_view_a11y_rec, labelLen) == 16, "chat_model_view_a11y_rec");
_Static_assert(sizeof(chat_model_view_input_rec) == 16 && offsetof(chat_model_view_input_rec, tap) == 8, "chat_model_view_input_rec");
_Static_assert(sizeof(chat_model_event) == 24 && offsetof(chat_model_event, node) == 16
  && offsetof(chat_model_event, action) == 20, "chat_model_event");

int chat_model_open(uint32_t typeCount);
void chat_model_close(void);
int chat_model_apply(const chat_model_write *writes, uint32_t count, const uint8_t *blocks);
int chat_model_put_subs_total(int64_t id, int64_t active, int64_t pending, int has_session);

int chat_model_view_begin(uint32_t type);
int chat_model_view_node(uint32_t type, uint32_t node, uint16_t kind, uint32_t parent, uint64_t key);
int chat_model_view_style(uint32_t type, uint32_t node, uint16_t prop, uint8_t edge, uint8_t unit, float value);
int chat_model_view_paint(uint32_t type, uint32_t node, uint16_t background, uint16_t tint, float radius, float opacity);
int chat_model_view_text(uint32_t type, uint32_t node, const char *utf8, uint32_t len);
int chat_model_view_a11y(uint32_t type, uint32_t node, uint16_t role, uint16_t actions, const char *label, uint32_t len);
int chat_model_view_input(uint32_t type, uint32_t node, uint32_t tap, uint32_t longPress);
int chat_model_view_put(uint32_t type, int64_t id);

int chat_model_event_post(const chat_model_event *event);
int chat_model_events_take(uint32_t type, chat_model_event *events, int capacity, void *wake);

int chat_model_observe(uint32_t type, int64_t id, const chat_model_read **reads, int *count);
int chat_model_unobserve(uint32_t type, int64_t id);
int chat_model_pass_begin(const chat_model_read **reads, int *count);
void chat_model_pass_end(int decoded);
void chat_model_set_rendering(int rendering);
char *chat_model_chunk(uint32_t type, uint32_t chunk, int *size);

int chat_model_wait(int64_t *seenWake, int64_t *seenCancel);
void chat_model_wait_cancel(void);

#ifdef __linux__
int chat_model_event_fd(void);
#endif

#ifdef __APPLE__
void chat_model_wake_main_queue(void (*wake)(void *));
#endif

int simplex_model_test_state(uint32_t type, int64_t id);
int simplex_model_test_write_begin(uint32_t type, int64_t id);
int simplex_model_test_write_end(uint32_t type, int64_t id);
void simplex_model_test_write_delay(uint32_t us);
uint64_t simplex_model_test_apply_count(void);
void simplex_model_test_reset(void);

#endif
