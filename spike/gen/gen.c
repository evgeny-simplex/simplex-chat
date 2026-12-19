#define _POSIX_C_SOURCE 200809L

#include "gen.h"

#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "sxv.h"

#define CAPACITY 1200
#define FIRST_RANGE 40
#define TICK_NS 10000000ll
#define KEY_BASE ((uint64_t)1 << 40)

enum { ROW, AVATAR, CONTENT, TOP, NAME, TIME, BOTTOM, PREVIEW, BADGE, BADGE_TEXT };

enum { DIR_COLUMN = 0, DIR_ROW = 1, ALIGN_START = 2, ALIGN_CENTER = 3, JUSTIFY_CENTER = 1 };

typedef struct {
  uint32_t base;
  uint64_t key;
  int unread, minutes, group, message, alive, sent;
  char name[64];
} chat;

typedef struct {
  const char *name;
  uint32_t txns;
  uint64_t total, max;
} timing;

static const char *firsts[] = {"Alice", "Bob", "Carol", "Dmitri", "Eve", "Farida", "Gustavo", "Hana", "Ivan", "Jun", "Kofi", "Lena", "Mateo", "Nadia", "Oskar", "Priya", "Quentin", "Rosa", "Sven", "Tomoko", "Uma", "Viktor", "Wen", "Ximena", "Yusuf", "Zoe", "Ольга", "José", "Søren", "Zoë"};
static const char *lasts[] = {"Adams", "Brown", "Chen", "Dubois", "Evans", "Fischer", "García", "Hughes", "Ivanova", "Jensen", "Kim", "Lopez", "Müller", "Nakamura", "Okafor", "Petrov"};
static const char *groups[] = {"Hiking 🏔", "Family", "Book club", "Work: platform team", "Neighbours", "SimpleX users", "Футбол по средам", "Climbing"};
static const char *messages[] = {
    "See you tomorrow!",
    "Can you send me the photos from Saturday? I'd love to print a few of them.",
    "ok",
    "The meeting moved to 3pm, the room is the same as last week.",
    "Have you tried the new version? Delivery receipts are much faster now and the battery use is lower.",
    "😂😂😂",
    "I'll be there in 10 minutes",
    "Thanks a lot, that was really helpful. Let me know if I can return the favour some time soon.",
    "Привет! Как дела?",
    "Did anyone find my keys? I think I left them at the café near the station.",
    "Voice message (0:42)",
    "Let's meet at the usual place at 7",
    "Here is the link to the document we discussed, please review the second section before Friday.",
    "Happy birthday! 🎉",
    "No worries",
    "The train is delayed again, I'll be about 20 minutes late, sorry everyone.",
};
static const char *days[] = {"Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"};

#define COUNT(a) ((int)(sizeof(a) / sizeof((a)[0])))

static chat chats[CAPACITY];
static int nchats, order[CAPACITY], norder, sentCount, clockMinutes;
static uint64_t stamp;
static uint32_t S, rng = 12345;
static gen_log logLine;
static atomic_int running;
static pthread_t thread;
static timing tOpen = {"open"}, tRange = {"range"}, tBurst = {"burst"}, tChurn = {"churn"}, tEvent = {"event"};

__attribute__((format(printf, 1, 2))) static void say(const char *fmt, ...) {
  char line[512];
  va_list a;
  va_start(a, fmt);
  vsnprintf(line, sizeof line, fmt, a);
  va_end(a);
  logLine(line);
}

static uint32_t next_random(void) {
  rng ^= rng << 13;
  rng ^= rng >> 17;
  rng ^= rng << 5;
  return rng;
}

static void begin(void) {
  sxv_begin(S);
}

static void end(timing *t, uint64_t started) {
  sxv_end(S);
  uint64_t ns = sxv_now() - started;
  t->txns++;
  t->total += ns;
  if (ns > t->max) t->max = ns;
}

static void report(timing *t) {
  if (t->txns == 0) return;
  say("gen writes %s: %u transactions, mean %.1f us, max %.1f us", t->name, t->txns, t->total / 1e3 / t->txns, t->max / 1e3);
  t->txns = 0;
  t->total = t->max = 0;
}

static void style(uint32_t node, uint16_t prop, uint8_t edge, uint8_t unit, float value) {
  sxv_style(S, node, prop, edge, unit, value);
}

static void enum_style(uint32_t node, uint16_t prop, int value) {
  style(node, prop, SXV_E_ALL, SXV_U_ENUM, (float)value);
}

static void points(uint32_t node, uint16_t prop, uint8_t edge, float value) {
  style(node, prop, edge, SXV_U_POINTS, value);
}

static void put_text(uint32_t node, const char *text, const sxv_run *runs, uint32_t nruns) {
  sxv_text(S, node, text, (uint32_t)strlen(text), runs, nruns);
}

static void time_text(const chat *ch, char *out, size_t cap) {
  if (ch->minutes >= 0) {
    snprintf(out, cap, "%02d:%02d", ch->minutes / 60 % 24, ch->minutes % 60);
  } else {
    snprintf(out, cap, "%s", days[(-ch->minutes / 1440) % 7]);
  }
}

static uint32_t preview_text(const chat *ch, char *out, size_t cap, sxv_run *runs) {
  int c = (int)(ch - chats);
  const char *m = messages[(ch->message + c) % COUNT(messages)];
  uint32_t nruns = 0, start = 0;
  if (ch->group) {
    const char *sender = firsts[(ch->message * 7 + c) % COUNT(firsts)];
    snprintf(out, cap, "%s: %s", sender, m);
    start = (uint32_t)strlen(sender) + 2;
    runs[nruns++] = (sxv_run){0, start - 1, SXV_RUN_BOLD, 1};
  } else {
    snprintf(out, cap, "%s", m);
  }
  if (ch->message % 4 == 0) runs[nruns++] = (sxv_run){start, start + (uint32_t)strlen(m), SXV_RUN_ITALIC, 0};
  return nruns;
}

static void write_time(const chat *ch) {
  char t[16];
  time_text(ch, t, sizeof t);
  put_text(ch->base + TIME, t, NULL, 0);
}

static void write_preview(const chat *ch) {
  char p[256];
  sxv_run runs[2];
  uint32_t n = preview_text(ch, p, sizeof p, runs);
  put_text(ch->base + PREVIEW, p, runs, n);
}

static void write_badge_text(const chat *ch) {
  char t[16];
  snprintf(t, sizeof t, "%d", ch->unread);
  put_text(ch->base + BADGE_TEXT, t, NULL, 0);
}

static void write_badge(const chat *ch, uint16_t animation) {
  uint32_t b = ch->base;
  sxv_node_new(S, b + BADGE, SXV_KIND_BOX, b + BOTTOM, 2, animation);
  points(b + BADGE, SXV_S_MIN_WIDTH, SXV_E_ALL, 22);
  points(b + BADGE, SXV_S_HEIGHT, SXV_E_ALL, 22);
  points(b + BADGE, SXV_S_PADDING, SXV_E_HORIZONTAL, 6);
  points(b + BADGE, SXV_S_MARGIN, SXV_E_START, 8);
  points(b + BADGE, SXV_S_MARGIN, SXV_E_TOP, 2);
  enum_style(b + BADGE, SXV_S_DIRECTION, DIR_ROW);
  enum_style(b + BADGE, SXV_S_JUSTIFY, JUSTIFY_CENTER);
  enum_style(b + BADGE, SXV_S_ALIGN_ITEMS, ALIGN_CENTER);
  sxv_paint(S, b + BADGE, GEN_PAINT_ACCENT, 0, 11, 1);
  sxv_node_new(S, b + BADGE_TEXT, SXV_KIND_TEXT, b + BADGE, 1, SXV_ANIM_NONE);
  enum_style(b + BADGE_TEXT, SXV_S_TEXT_ROLE, GEN_TEXT_BADGE);
  enum_style(b + BADGE_TEXT, SXV_S_MAX_LINES, 1);
  write_badge_text(ch);
}

static void write_a11y(const chat *ch) {
  char t[16], p[256], label[512];
  sxv_run runs[2];
  time_text(ch, t, sizeof t);
  preview_text(ch, p, sizeof p, runs);
  int n = ch->unread > 0 ? snprintf(label, sizeof label, "%s, %d unread, %s, %s", ch->name, ch->unread, t, p) : snprintf(label, sizeof label, "%s, %s, %s", ch->name, t, p);
  if (n >= (int)sizeof label) n = (int)sizeof label - 1;
  sxv_a11y(S, ch->base + ROW, 1, GEN_A11Y_PIN | GEN_A11Y_READ | GEN_A11Y_DELETE, label, (uint32_t)n);
}

static void write_row(const chat *ch, uint16_t animation) {
  uint32_t b = ch->base;
  int c = (int)(ch - chats);
  sxv_node_new(S, b + ROW, SXV_KIND_BOX, GEN_ROOT, ch->key, animation);
  enum_style(b + ROW, SXV_S_DIRECTION, DIR_ROW);
  enum_style(b + ROW, SXV_S_ALIGN_ITEMS, ALIGN_CENTER);
  points(b + ROW, SXV_S_PADDING, SXV_E_HORIZONTAL, 16);
  points(b + ROW, SXV_S_PADDING, SXV_E_VERTICAL, 10);
  sxv_input(S, b + ROW, GEN_ACTION_OPEN, GEN_ACTION_MENU);
  sxv_node_new(S, b + AVATAR, SXV_KIND_BOX, b + ROW, 1, SXV_ANIM_NONE);
  points(b + AVATAR, SXV_S_WIDTH, SXV_E_ALL, 56);
  points(b + AVATAR, SXV_S_HEIGHT, SXV_E_ALL, 56);
  sxv_paint(S, b + AVATAR, (uint16_t)(GEN_PAINT_AVATAR + c % 8), 0, 28, 1);
  sxv_node_new(S, b + CONTENT, SXV_KIND_BOX, b + ROW, 2, SXV_ANIM_NONE);
  enum_style(b + CONTENT, SXV_S_DIRECTION, DIR_COLUMN);
  style(b + CONTENT, SXV_S_GROW, SXV_E_ALL, SXV_U_POINTS, 1);
  style(b + CONTENT, SXV_S_SHRINK, SXV_E_ALL, SXV_U_POINTS, 1);
  points(b + CONTENT, SXV_S_MIN_WIDTH, SXV_E_ALL, 0);
  points(b + CONTENT, SXV_S_MARGIN, SXV_E_START, 12);
  sxv_node_new(S, b + TOP, SXV_KIND_BOX, b + CONTENT, 1, SXV_ANIM_NONE);
  enum_style(b + TOP, SXV_S_DIRECTION, DIR_ROW);
  enum_style(b + TOP, SXV_S_ALIGN_ITEMS, ALIGN_CENTER);
  sxv_node_new(S, b + NAME, SXV_KIND_TEXT, b + TOP, 1, SXV_ANIM_NONE);
  enum_style(b + NAME, SXV_S_TEXT_ROLE, GEN_TEXT_TITLE);
  enum_style(b + NAME, SXV_S_MAX_LINES, 1);
  style(b + NAME, SXV_S_GROW, SXV_E_ALL, SXV_U_POINTS, 1);
  style(b + NAME, SXV_S_SHRINK, SXV_E_ALL, SXV_U_POINTS, 1);
  points(b + NAME, SXV_S_MIN_WIDTH, SXV_E_ALL, 0);
  put_text(b + NAME, ch->name, NULL, 0);
  sxv_node_new(S, b + TIME, SXV_KIND_TEXT, b + TOP, 2, SXV_ANIM_NONE);
  enum_style(b + TIME, SXV_S_TEXT_ROLE, GEN_TEXT_CAPTION);
  enum_style(b + TIME, SXV_S_MAX_LINES, 1);
  points(b + TIME, SXV_S_MARGIN, SXV_E_START, 8);
  write_time(ch);
  sxv_node_new(S, b + BOTTOM, SXV_KIND_BOX, b + CONTENT, 2, SXV_ANIM_NONE);
  enum_style(b + BOTTOM, SXV_S_DIRECTION, DIR_ROW);
  enum_style(b + BOTTOM, SXV_S_ALIGN_ITEMS, ALIGN_START);
  points(b + BOTTOM, SXV_S_MARGIN, SXV_E_TOP, 2);
  sxv_node_new(S, b + PREVIEW, SXV_KIND_TEXT, b + BOTTOM, 1, SXV_ANIM_NONE);
  enum_style(b + PREVIEW, SXV_S_TEXT_ROLE, GEN_TEXT_BODY);
  enum_style(b + PREVIEW, SXV_S_MAX_LINES, 2);
  style(b + PREVIEW, SXV_S_GROW, SXV_E_ALL, SXV_U_POINTS, 1);
  style(b + PREVIEW, SXV_S_SHRINK, SXV_E_ALL, SXV_U_POINTS, 1);
  points(b + PREVIEW, SXV_S_MIN_WIDTH, SXV_E_ALL, 0);
  write_preview(ch);
  if (ch->unread > 0) write_badge(ch, SXV_ANIM_NONE);
  write_a11y(ch);
}

static void write_list(void) {
  sxv_list(S, GEN_ROOT, (uint32_t)norder, 0, (uint32_t)sentCount);
}

static int position(int c) {
  for (int i = 0; i < norder; i++) {
    if (order[i] == c) return i;
  }
  return -1;
}

static void to_front(int c) {
  int i = position(c);
  if (i < 0) return;
  memmove(order + 1, order, (size_t)i * sizeof order[0]);
  order[0] = c;
}

static void init_chat(int c, uint64_t key, int minutes, int unread) {
  chat *ch = &chats[c];
  memset(ch, 0, sizeof *ch);
  ch->base = 16 + (uint32_t)c * 16;
  ch->key = key;
  ch->minutes = minutes;
  ch->unread = unread;
  ch->group = c % 3 == 0;
  ch->message = c;
  ch->alive = 1;
  if (ch->group) {
    snprintf(ch->name, sizeof ch->name, "%s", groups[c % COUNT(groups)]);
  } else {
    snprintf(ch->name, sizeof ch->name, "%s %s", firsts[c % COUNT(firsts)], lasts[(c / COUNT(firsts)) % COUNT(lasts)]);
  }
}

static void open_list(void) {
  for (int c = 0; c < GEN_CHATS; c++) {
    init_chat(c, KEY_BASE + (uint64_t)c, 23 * 60 + 59 - c * 3, c % 7 == 0 ? c % 13 + 1 : 0);
    order[c] = c;
  }
  nchats = norder = GEN_CHATS;
  clockMinutes = 24 * 60;
  uint64_t t = sxv_now();
  begin();
  sxv_node_new(S, GEN_ROOT, SXV_KIND_BOX, 0, 0, SXV_ANIM_NONE);
  enum_style(GEN_ROOT, SXV_S_DIRECTION, DIR_COLUMN);
  for (sentCount = 0; sentCount < FIRST_RANGE; sentCount++) {
    chats[order[sentCount]].sent = 1;
    write_row(&chats[order[sentCount]], SXV_ANIM_NONE);
  }
  write_list();
  end(&tOpen, t);
  report(&tOpen);
}

static void grow_range(uint32_t to) {
  if ((int)to <= sentCount) return;
  uint64_t t = sxv_now();
  int from = sentCount;
  begin();
  for (; sentCount < (int)to && sentCount < norder; sentCount++) {
    chats[order[sentCount]].sent = 1;
    write_row(&chats[order[sentCount]], SXV_ANIM_NONE);
  }
  write_list();
  end(&tRange, t);
  say("gen range %d..%d", from, sentCount);
}

static void new_message(int c, timing *tm) {
  chat *ch = &chats[c];
  uint64_t t = sxv_now();
  ch->message++;
  ch->unread++;
  ch->minutes = ++clockMinutes;
  ch->key = KEY_BASE - ++stamp;
  to_front(c);
  begin();
  if (ch->sent) {
    sxv_node_move(S, ch->base + ROW, GEN_ROOT, ch->key, SXV_ANIM_DEFAULT);
    write_time(ch);
    write_preview(ch);
    if (ch->unread == 1) {
      write_badge(ch, SXV_ANIM_DEFAULT);
    } else {
      write_badge_text(ch);
    }
    write_a11y(ch);
  } else {
    ch->sent = 1;
    sentCount++;
    write_row(ch, SXV_ANIM_DEFAULT);
    write_list();
  }
  end(tm, t);
}

static void mark_read(int c) {
  chat *ch = &chats[c];
  if (!ch->alive || !ch->sent || ch->unread == 0) return;
  uint64_t t = sxv_now();
  ch->unread = 0;
  begin();
  sxv_node_drop(S, ch->base + BADGE, SXV_ANIM_DEFAULT);
  write_a11y(ch);
  end(&tEvent, t);
}

static void remove_chat(int c, timing *tm) {
  chat *ch = &chats[c];
  int i = position(c);
  if (i < 0) return;
  uint64_t t = sxv_now();
  memmove(order + i, order + i + 1, (size_t)(norder - i - 1) * sizeof order[0]);
  norder--;
  ch->alive = 0;
  begin();
  if (ch->sent) {
    sentCount--;
    sxv_node_drop(S, ch->base + ROW, SXV_ANIM_DEFAULT);
  }
  write_list();
  end(tm, t);
}

static void insert_chat(timing *tm) {
  if (nchats >= CAPACITY) return;
  int c = nchats++;
  init_chat(c, KEY_BASE - ++stamp, ++clockMinutes, 1);
  memmove(order + 1, order, (size_t)norder * sizeof order[0]);
  order[0] = c;
  norder++;
  chats[c].sent = 1;
  sentCount++;
  uint64_t t = sxv_now();
  begin();
  write_row(&chats[c], SXV_ANIM_DEFAULT);
  write_list();
  end(tm, t);
}

static int chat_of(uint32_t node) {
  if (node < 16) return -1;
  int c = (int)((node - 16) / 16);
  return c < nchats && chats[c].alive ? c : -1;
}

static void handle_events(int *burst, int *churn) {
  sxv_block *b = sxv_take_events(S);
  if (b == NULL) return;
  for (const sxv_rec *r = sxv_first(b); r != NULL; r = sxv_next(b, r)) {
    const sxv_ev *e = (const sxv_ev *)r;
    int c = chat_of(r->node);
    switch (r->op) {
      case SXV_EV_TAP:
        say("gen tap seen: node %u action %u chat %d", r->node, e->a, c);
        if (c >= 0) mark_read(c);
        break;
      case SXV_EV_ACTION:
        say("gen accessibility action seen: node %u action %u chat %d", r->node, e->a, c);
        if (c >= 0 && e->a == GEN_A11Y_READ) mark_read(c);
        if (c >= 0 && e->a == GEN_A11Y_DELETE) remove_chat(c, &tEvent);
        if (c >= 0 && e->a == GEN_A11Y_PIN) new_message(c, &tEvent);
        break;
      case SXV_EV_RANGE:
        grow_range(e->b);
        break;
      case SXV_EV_COMMAND:
        if (e->a == GEN_CMD_BURST) *burst = 100;
        if (e->a == GEN_CMD_CHURN) *churn = 40;
        if (e->a == GEN_CMD_STOP) atomic_store(&running, 0);
        say("gen command %u", e->a);
        break;
    }
  }
  sxv_return(b);
}

static void *run(void *arg) {
  (void)arg;
  open_list();
  struct timespec next;
  clock_gettime(CLOCK_MONOTONIC, &next);
  int burst = 0, churn = 0;
  uint32_t tick = 0;
  while (atomic_load(&running)) {
    next.tv_nsec += TICK_NS;
    if (next.tv_nsec >= 1000000000) {
      next.tv_sec++;
      next.tv_nsec -= 1000000000;
    }
    clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &next, NULL);
    tick++;
    handle_events(&burst, &churn);
    if (burst > 0) {
      int c = next_random() % 10 < 7 ? order[next_random() % 20] : order[next_random() % (uint32_t)norder];
      new_message(c, &tBurst);
      if (--burst == 0) report(&tBurst);
    }
    if (churn > 0 && tick % 10 == 0) {
      if (churn % 2 == 0) {
        insert_chat(&tChurn);
      } else {
        remove_chat(order[1 + next_random() % 8], &tChurn);
      }
      if (--churn == 0) report(&tChurn);
    }
    if (tick % 1000 == 0) {
      report(&tRange);
      report(&tEvent);
    }
  }
  return NULL;
}

int gen_start(uint32_t stream, gen_log log) {
  S = stream;
  logLine = log;
  atomic_store(&running, 1);
  return pthread_create(&thread, NULL, run, NULL);
}

void gen_stop(void) {
  atomic_store(&running, 0);
  pthread_join(thread, NULL);
}
