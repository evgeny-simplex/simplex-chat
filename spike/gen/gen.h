#ifndef SIMPLEX_GEN_H
#define SIMPLEX_GEN_H

#include <stdint.h>

#define GEN_ROOT 1
#define GEN_CHATS 785

enum { GEN_CMD_BURST = 1, GEN_CMD_CHURN = 2, GEN_CMD_STOP = 3, GEN_CMD_REPORT = 4 };

enum { GEN_ACTION_OPEN = 1, GEN_ACTION_MENU = 2 };

enum { GEN_A11Y_PIN = 1, GEN_A11Y_READ = 2, GEN_A11Y_DELETE = 4 };

enum { GEN_TEXT_TITLE, GEN_TEXT_BODY, GEN_TEXT_CAPTION, GEN_TEXT_BADGE };

enum { GEN_PAINT_NONE, GEN_PAINT_SURFACE, GEN_PAINT_ACCENT, GEN_PAINT_AVATAR = 10 };

typedef void (*simplex_gen_log)(const char *line);

int simplex_gen_start(uint32_t stream, simplex_gen_log log);
void simplex_gen_stop(void);

int simplex_gen_pin_little(void);

void simplex_gen_init(uint32_t stream, simplex_gen_log log);
void simplex_gen_open(void);
void simplex_gen_tick(void);

void *simplex_gen_hs_new(uint32_t stream, simplex_gen_log log);
void simplex_gen_hs_open(void *gen);
void simplex_gen_hs_tick(void *gen);
void *simplex_gen_hs_start(uint32_t stream, simplex_gen_log log);
void simplex_gen_hs_stop(void *gen);

#endif
