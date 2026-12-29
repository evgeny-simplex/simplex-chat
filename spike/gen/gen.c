#define _GNU_SOURCE

#include "gen.h"

#include <math.h>
#include <pthread.h>
#include <sched.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "stream.h"

#ifdef _WIN32
unsigned long __stdcall GetCurrentProcessorNumber(void);
#define sched_getcpu() ((int)GetCurrentProcessorNumber())
#endif

#define CAPACITY 1200
#define FIRST_RANGE 40
#define TICK_NS 10000000ll
#define KEY_BASE ((uint64_t)1 << 40)
#define SAMPLES 4096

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
  uint32_t txns, migrated, cpus;
  uint64_t writes[SAMPLES], changes[SAMPLES], ends[SAMPLES];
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
static int nchats, order[CAPACITY], norder, sentCount, clockMinutes, burst, churn;
static uint64_t stamp, writeStart;
static int startCpu;
static uint32_t S, rng = 12345, tick;
static simplex_gen_log logLine;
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
  startCpu = sched_getcpu();
  writeStart = simplex_stream_now();
  simplex_stream_begin(S);
}

static uint32_t cpu_bit(int cpu) {
  return cpu >= 0 && cpu < 32 ? 1u << cpu : 0;
}

static void end(timing *t, uint64_t started) {
  uint64_t ending = simplex_stream_now();
  simplex_stream_end(S);
  uint64_t done = simplex_stream_now();
  int endCpu = sched_getcpu();
  if (t->txns < SAMPLES) {
    t->writes[t->txns] = done - writeStart;
    t->changes[t->txns] = done - started;
    t->ends[t->txns] = done - ending;
  }
  t->txns++;
  t->migrated += endCpu != startCpu;
  t->cpus |= cpu_bit(startCpu) | cpu_bit(endCpu);
}

static int ascending(const void *a, const void *b) {
  uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
  return (x > y) - (x < y);
}

static void percentiles(char *out, size_t cap, uint64_t *v, uint32_t n) {
  qsort(v, n, sizeof *v, ascending);
  uint64_t sum = 0;
  for (uint32_t i = 0; i < n; i++) sum += v[i];
  double q[] = {0.5, 0.9, 0.99}, at[3];
  for (int i = 0; i < 3; i++) {
    uint32_t k = (uint32_t)ceil(q[i] * n);
    at[i] = v[k > 0 ? k - 1 : 0] / 1e3;
  }
  snprintf(out, cap, "mean %.1f p50 %.1f p90 %.1f p99 %.1f max %.1f", sum / 1e3 / n, at[0], at[1], at[2], v[n - 1] / 1e3);
}

static void report(timing *t) {
  if (t->txns == 0) return;
  uint32_t n = t->txns < SAMPLES ? t->txns : SAMPLES;
  char writes[128], changes[128], ends[128];
  percentiles(writes, sizeof writes, t->writes, n);
  percentiles(changes, sizeof changes, t->changes, n);
  percentiles(ends, sizeof ends, t->ends, n);
  say("gen writes %s: %u transactions; writes %s us; change %s us; end %s us; cpus 0x%x, moved between cpus %u", t->name, t->txns, writes, changes, ends, t->cpus, t->migrated);
  t->txns = t->migrated = t->cpus = 0;
}

static void style(uint32_t node, uint16_t prop, uint8_t edge, uint8_t unit, float value) {
  simplex_stream_style(S, node, prop, edge, unit, value);
}

static void enum_style(uint32_t node, uint16_t prop, int value) {
  style(node, prop, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_ENUM, (float)value);
}

static void points(uint32_t node, uint16_t prop, uint8_t edge, float value) {
  style(node, prop, edge, SIMPLEX_STREAM_U_POINTS, value);
}

static void put_text(uint32_t node, const char *text, const simplex_stream_run *runs, uint32_t nruns) {
  simplex_stream_text(S, node, text, (uint32_t)strlen(text), runs, nruns);
}

static void time_text(const chat *ch, char *out, size_t cap) {
  if (ch->minutes >= 0) {
    snprintf(out, cap, "%02d:%02d", ch->minutes / 60 % 24, ch->minutes % 60);
  } else {
    snprintf(out, cap, "%s", days[(-ch->minutes / 1440) % 7]);
  }
}

static uint32_t preview_text(const chat *ch, char *out, size_t cap, simplex_stream_run *runs) {
  int c = (int)(ch - chats);
  const char *m = messages[(ch->message + c) % COUNT(messages)];
  uint32_t nruns = 0, start = 0;
  if (ch->group) {
    const char *sender = firsts[(ch->message * 7 + c) % COUNT(firsts)];
    snprintf(out, cap, "%s: %s", sender, m);
    start = (uint32_t)strlen(sender) + 2;
    runs[nruns++] = (simplex_stream_run){0, start - 1, SIMPLEX_STREAM_RUN_BOLD, 1};
  } else {
    snprintf(out, cap, "%s", m);
  }
  if (ch->message % 4 == 0) runs[nruns++] = (simplex_stream_run){start, start + (uint32_t)strlen(m), SIMPLEX_STREAM_RUN_ITALIC, 0};
  return nruns;
}

static void write_time(const chat *ch) {
  char t[16];
  time_text(ch, t, sizeof t);
  put_text(ch->base + TIME, t, NULL, 0);
}

static void write_preview(const chat *ch) {
  char p[256];
  simplex_stream_run runs[2];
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
  simplex_stream_node_new(S, b + BADGE, SIMPLEX_STREAM_KIND_BOX, b + BOTTOM, 2, animation);
  points(b + BADGE, SIMPLEX_STREAM_S_MIN_WIDTH, SIMPLEX_STREAM_E_ALL, 22);
  points(b + BADGE, SIMPLEX_STREAM_S_HEIGHT, SIMPLEX_STREAM_E_ALL, 22);
  points(b + BADGE, SIMPLEX_STREAM_S_PADDING, SIMPLEX_STREAM_E_HORIZONTAL, 6);
  points(b + BADGE, SIMPLEX_STREAM_S_MARGIN, SIMPLEX_STREAM_E_START, 8);
  points(b + BADGE, SIMPLEX_STREAM_S_MARGIN, SIMPLEX_STREAM_E_TOP, 2);
  enum_style(b + BADGE, SIMPLEX_STREAM_S_DIRECTION, DIR_ROW);
  enum_style(b + BADGE, SIMPLEX_STREAM_S_JUSTIFY, JUSTIFY_CENTER);
  enum_style(b + BADGE, SIMPLEX_STREAM_S_ALIGN_ITEMS, ALIGN_CENTER);
  simplex_stream_paint(S, b + BADGE, GEN_PAINT_ACCENT, 0, 11, 1);
  simplex_stream_node_new(S, b + BADGE_TEXT, SIMPLEX_STREAM_KIND_TEXT, b + BADGE, 1, SIMPLEX_STREAM_ANIM_NONE);
  enum_style(b + BADGE_TEXT, SIMPLEX_STREAM_S_TEXT_ROLE, GEN_TEXT_BADGE);
  enum_style(b + BADGE_TEXT, SIMPLEX_STREAM_S_MAX_LINES, 1);
  write_badge_text(ch);
}

static void write_a11y(const chat *ch) {
  char t[16], p[256], label[512];
  simplex_stream_run runs[2];
  time_text(ch, t, sizeof t);
  preview_text(ch, p, sizeof p, runs);
  int n = ch->unread > 0 ? snprintf(label, sizeof label, "%s, %d unread, %s, %s", ch->name, ch->unread, t, p) : snprintf(label, sizeof label, "%s, %s, %s", ch->name, t, p);
  if (n >= (int)sizeof label) n = (int)sizeof label - 1;
  simplex_stream_a11y(S, ch->base + ROW, 1, GEN_A11Y_PIN | GEN_A11Y_READ | GEN_A11Y_DELETE, label, (uint32_t)n);
}

static void write_row(const chat *ch, uint16_t animation) {
  uint32_t b = ch->base;
  int c = (int)(ch - chats);
  simplex_stream_node_new(S, b + ROW, SIMPLEX_STREAM_KIND_BOX, GEN_ROOT, ch->key, animation);
  enum_style(b + ROW, SIMPLEX_STREAM_S_DIRECTION, DIR_ROW);
  enum_style(b + ROW, SIMPLEX_STREAM_S_ALIGN_ITEMS, ALIGN_CENTER);
  points(b + ROW, SIMPLEX_STREAM_S_PADDING, SIMPLEX_STREAM_E_HORIZONTAL, 16);
  points(b + ROW, SIMPLEX_STREAM_S_PADDING, SIMPLEX_STREAM_E_VERTICAL, 10);
  simplex_stream_input(S, b + ROW, GEN_ACTION_OPEN, GEN_ACTION_MENU);
  simplex_stream_node_new(S, b + AVATAR, SIMPLEX_STREAM_KIND_BOX, b + ROW, 1, SIMPLEX_STREAM_ANIM_NONE);
  points(b + AVATAR, SIMPLEX_STREAM_S_WIDTH, SIMPLEX_STREAM_E_ALL, 56);
  points(b + AVATAR, SIMPLEX_STREAM_S_HEIGHT, SIMPLEX_STREAM_E_ALL, 56);
  simplex_stream_paint(S, b + AVATAR, (uint16_t)(GEN_PAINT_AVATAR + c % 8), 0, 28, 1);
  simplex_stream_node_new(S, b + CONTENT, SIMPLEX_STREAM_KIND_BOX, b + ROW, 2, SIMPLEX_STREAM_ANIM_NONE);
  enum_style(b + CONTENT, SIMPLEX_STREAM_S_DIRECTION, DIR_COLUMN);
  style(b + CONTENT, SIMPLEX_STREAM_S_GROW, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 1);
  style(b + CONTENT, SIMPLEX_STREAM_S_SHRINK, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 1);
  points(b + CONTENT, SIMPLEX_STREAM_S_MIN_WIDTH, SIMPLEX_STREAM_E_ALL, 0);
  points(b + CONTENT, SIMPLEX_STREAM_S_MARGIN, SIMPLEX_STREAM_E_START, 12);
  simplex_stream_node_new(S, b + TOP, SIMPLEX_STREAM_KIND_BOX, b + CONTENT, 1, SIMPLEX_STREAM_ANIM_NONE);
  enum_style(b + TOP, SIMPLEX_STREAM_S_DIRECTION, DIR_ROW);
  enum_style(b + TOP, SIMPLEX_STREAM_S_ALIGN_ITEMS, ALIGN_CENTER);
  simplex_stream_node_new(S, b + NAME, SIMPLEX_STREAM_KIND_TEXT, b + TOP, 1, SIMPLEX_STREAM_ANIM_NONE);
  enum_style(b + NAME, SIMPLEX_STREAM_S_TEXT_ROLE, GEN_TEXT_TITLE);
  enum_style(b + NAME, SIMPLEX_STREAM_S_MAX_LINES, 1);
  style(b + NAME, SIMPLEX_STREAM_S_GROW, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 1);
  style(b + NAME, SIMPLEX_STREAM_S_SHRINK, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 1);
  points(b + NAME, SIMPLEX_STREAM_S_MIN_WIDTH, SIMPLEX_STREAM_E_ALL, 0);
  put_text(b + NAME, ch->name, NULL, 0);
  simplex_stream_node_new(S, b + TIME, SIMPLEX_STREAM_KIND_TEXT, b + TOP, 2, SIMPLEX_STREAM_ANIM_NONE);
  enum_style(b + TIME, SIMPLEX_STREAM_S_TEXT_ROLE, GEN_TEXT_CAPTION);
  enum_style(b + TIME, SIMPLEX_STREAM_S_MAX_LINES, 1);
  points(b + TIME, SIMPLEX_STREAM_S_MARGIN, SIMPLEX_STREAM_E_START, 8);
  write_time(ch);
  simplex_stream_node_new(S, b + BOTTOM, SIMPLEX_STREAM_KIND_BOX, b + CONTENT, 2, SIMPLEX_STREAM_ANIM_NONE);
  enum_style(b + BOTTOM, SIMPLEX_STREAM_S_DIRECTION, DIR_ROW);
  enum_style(b + BOTTOM, SIMPLEX_STREAM_S_ALIGN_ITEMS, ALIGN_START);
  points(b + BOTTOM, SIMPLEX_STREAM_S_MARGIN, SIMPLEX_STREAM_E_TOP, 2);
  simplex_stream_node_new(S, b + PREVIEW, SIMPLEX_STREAM_KIND_TEXT, b + BOTTOM, 1, SIMPLEX_STREAM_ANIM_NONE);
  enum_style(b + PREVIEW, SIMPLEX_STREAM_S_TEXT_ROLE, GEN_TEXT_BODY);
  enum_style(b + PREVIEW, SIMPLEX_STREAM_S_MAX_LINES, 2);
  style(b + PREVIEW, SIMPLEX_STREAM_S_GROW, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 1);
  style(b + PREVIEW, SIMPLEX_STREAM_S_SHRINK, SIMPLEX_STREAM_E_ALL, SIMPLEX_STREAM_U_POINTS, 1);
  points(b + PREVIEW, SIMPLEX_STREAM_S_MIN_WIDTH, SIMPLEX_STREAM_E_ALL, 0);
  write_preview(ch);
  if (ch->unread > 0) write_badge(ch, SIMPLEX_STREAM_ANIM_NONE);
  write_a11y(ch);
}

static void write_list(void) {
  simplex_stream_list(S, GEN_ROOT, (uint32_t)norder, 0, (uint32_t)sentCount);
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
  uint64_t t = simplex_stream_now();
  for (int c = 0; c < GEN_CHATS; c++) {
    init_chat(c, KEY_BASE + (uint64_t)c, 23 * 60 + 59 - c * 3, c % 7 == 0 ? c % 13 + 1 : 0);
    order[c] = c;
  }
  nchats = norder = GEN_CHATS;
  clockMinutes = 24 * 60;
  begin();
  simplex_stream_node_new(S, GEN_ROOT, SIMPLEX_STREAM_KIND_BOX, 0, 0, SIMPLEX_STREAM_ANIM_NONE);
  enum_style(GEN_ROOT, SIMPLEX_STREAM_S_DIRECTION, DIR_COLUMN);
  for (sentCount = 0; sentCount < FIRST_RANGE; sentCount++) {
    chats[order[sentCount]].sent = 1;
    write_row(&chats[order[sentCount]], SIMPLEX_STREAM_ANIM_NONE);
  }
  write_list();
  end(&tOpen, t);
  report(&tOpen);
}

static void grow_range(uint32_t to) {
  if ((int)to <= sentCount) return;
  uint64_t t = simplex_stream_now();
  int from = sentCount;
  begin();
  for (; sentCount < (int)to && sentCount < norder; sentCount++) {
    chats[order[sentCount]].sent = 1;
    write_row(&chats[order[sentCount]], SIMPLEX_STREAM_ANIM_NONE);
  }
  write_list();
  end(&tRange, t);
  say("gen range %d..%d", from, sentCount);
}

static void new_message(int c, timing *tm) {
  chat *ch = &chats[c];
  uint64_t t = simplex_stream_now();
  ch->message++;
  ch->unread++;
  ch->minutes = ++clockMinutes;
  ch->key = KEY_BASE - ++stamp;
  to_front(c);
  begin();
  if (ch->sent) {
    simplex_stream_node_move(S, ch->base + ROW, GEN_ROOT, ch->key, SIMPLEX_STREAM_ANIM_DEFAULT);
    write_time(ch);
    write_preview(ch);
    if (ch->unread == 1) {
      write_badge(ch, SIMPLEX_STREAM_ANIM_DEFAULT);
    } else {
      write_badge_text(ch);
    }
    write_a11y(ch);
  } else {
    ch->sent = 1;
    sentCount++;
    write_row(ch, SIMPLEX_STREAM_ANIM_DEFAULT);
    write_list();
  }
  end(tm, t);
}

static void mark_read(int c) {
  chat *ch = &chats[c];
  if (!ch->alive || !ch->sent || ch->unread == 0) return;
  uint64_t t = simplex_stream_now();
  ch->unread = 0;
  begin();
  simplex_stream_node_drop(S, ch->base + BADGE, SIMPLEX_STREAM_ANIM_DEFAULT);
  write_a11y(ch);
  end(&tEvent, t);
}

static void remove_chat(int c, timing *tm) {
  chat *ch = &chats[c];
  uint64_t t = simplex_stream_now();
  int i = position(c);
  if (i < 0) return;
  memmove(order + i, order + i + 1, (size_t)(norder - i - 1) * sizeof order[0]);
  norder--;
  ch->alive = 0;
  begin();
  if (ch->sent) {
    sentCount--;
    simplex_stream_node_drop(S, ch->base + ROW, SIMPLEX_STREAM_ANIM_DEFAULT);
  }
  write_list();
  end(tm, t);
}

static void insert_chat(timing *tm) {
  if (nchats >= CAPACITY) return;
  uint64_t t = simplex_stream_now();
  int c = nchats++;
  init_chat(c, KEY_BASE - ++stamp, ++clockMinutes, 1);
  memmove(order + 1, order, (size_t)norder * sizeof order[0]);
  order[0] = c;
  norder++;
  chats[c].sent = 1;
  sentCount++;
  begin();
  write_row(&chats[c], SIMPLEX_STREAM_ANIM_DEFAULT);
  write_list();
  end(tm, t);
}

static int chat_of(uint32_t node) {
  if (node < 16) return -1;
  int c = (int)((node - 16) / 16);
  return c < nchats && chats[c].alive ? c : -1;
}

static void handle_events(void) {
  simplex_stream_block *b = simplex_stream_take_events(S);
  if (b == NULL) return;
  for (const simplex_stream_rec *r = simplex_stream_first(b); r != NULL; r = simplex_stream_next(b, r)) {
    const simplex_stream_ev *e = (const simplex_stream_ev *)r;
    int c = chat_of(r->node);
    switch (r->op) {
      case SIMPLEX_STREAM_EV_TAP:
        say("gen tap seen: node %u action %u chat %d", r->node, e->a, c);
        if (c >= 0) mark_read(c);
        break;
      case SIMPLEX_STREAM_EV_ACTION:
        say("gen accessibility action seen: node %u action %u chat %d", r->node, e->a, c);
        if (c >= 0 && e->a == GEN_A11Y_READ) mark_read(c);
        if (c >= 0 && e->a == GEN_A11Y_DELETE) remove_chat(c, &tEvent);
        if (c >= 0 && e->a == GEN_A11Y_PIN) new_message(c, &tEvent);
        break;
      case SIMPLEX_STREAM_EV_RANGE:
        grow_range(e->b);
        break;
      case SIMPLEX_STREAM_EV_COMMAND:
        if (e->a == GEN_CMD_BURST) burst = 100;
        if (e->a == GEN_CMD_CHURN) churn = 40;
        if (e->a == GEN_CMD_STOP) atomic_store(&running, 0);
        if (e->a == GEN_CMD_REPORT) {
          report(&tOpen);
          report(&tRange);
          report(&tBurst);
          report(&tChurn);
          report(&tEvent);
        }
        say("gen command %u", e->a);
        break;
    }
  }
  simplex_stream_return(b);
}

void simplex_gen_init(uint32_t stream, simplex_gen_log log) {
  S = stream;
  logLine = log;
}

void simplex_gen_open(void) {
  open_list();
}

void simplex_gen_tick(void) {
  tick++;
  handle_events();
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

static void *run(void *arg) {
  (void)arg;
  say("gen pinned to %d cpus", simplex_gen_pin_little());
  open_list();
  struct timespec next;
  clock_gettime(CLOCK_MONOTONIC, &next);
  while (atomic_load(&running)) {
    next.tv_nsec += TICK_NS;
    if (next.tv_nsec >= 1000000000) {
      next.tv_sec++;
      next.tv_nsec -= 1000000000;
    }
    clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &next, NULL);
    simplex_gen_tick();
  }
  return NULL;
}

int simplex_gen_start(uint32_t stream, simplex_gen_log log) {
  simplex_gen_init(stream, log);
  atomic_store(&running, 1);
  return pthread_create(&thread, NULL, run, NULL);
}

void simplex_gen_stop(void) {
  atomic_store(&running, 0);
  pthread_join(thread, NULL);
}
