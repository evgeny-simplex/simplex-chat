#ifdef _WIN32
#define _CRT_SECURE_NO_WARNINGS
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <time.h>
#endif

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "layout.h"

#define ENGINE "box-constraints"
#define CHAR_WIDTH 8.0f
#define LINE_HEIGHT 20.0f
#define EXTRA_WORD 5
#define KEPT 8

typedef struct {
  bc_mode mode;
  float width;
  bc_size result;
} Memo;

typedef struct {
  float low, high;
  bool unwrapped;
  int count;
  float visible;
  bool truncated;
} Span;

typedef struct {
  int id;
  int *words, *starts, paragraphs;
  int max_lines, reserve;
  bool extra;
  Memo memo[KEPT];
  int memos;
  Span spans[KEPT];
  int kept_spans;
} Text;

typedef struct {
  int parent, first, last, next;
  bool text, changes;
  bc_align items;
  bc_style style;
} Spec;

typedef struct {
  char name[64];
  float width;
  bool rows;
  Spec *nodes;
  Text *texts;
  int count, capacity;
  int *roots, nroots;
} Scenario;

typedef struct {
  bc_tree *tree;
  int *ids;
} Tree;

typedef struct {
  long x, y, w, h;
} Frame;

typedef struct {
  int count;
  float longest, visible;
  bool truncated, wrapped;
} Lines;

static uint64_t g_calls = 0;
static uint64_t g_measured = 0;
static double g_cost_us = 0;
static bool g_memo = false;
static bool g_line_memo = false;
static FILE *g_trace = NULL;

static void fail(const char *message, const char *detail) {
  fprintf(stderr, "%s%s\n", message, detail);
  exit(2);
}

static double now_us(void) {
#ifdef _WIN32
  LARGE_INTEGER frequency, counter;
  QueryPerformanceFrequency(&frequency);
  QueryPerformanceCounter(&counter);
  return (double)counter.QuadPart / (double)frequency.QuadPart * 1e6;
#else
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec / 1e3;
#endif
}

static void spend(double us) {
  if (us <= 0) return;
  double end = now_us() + us;
  while (now_us() < end) {
  }
}

static int word_count(const Text *t, int p) {
  int n = t->starts[p + 1] - t->starts[p];
  return p + 1 == t->paragraphs ? n + t->extra + (t->reserve > 0) : n;
}

static int word_at(const Text *t, int p, int k) {
  int n = t->starts[p + 1] - t->starts[p];
  if (k < n) return t->words[t->starts[p] + k];
  return k == n && t->extra ? EXTRA_WORD : t->reserve;
}

static void emit(const Text *t, int chars, int *count, float *longest) {
  (*count)++;
  if (t->max_lines == 0 || *count <= t->max_lines) *longest = fmaxf(*longest, chars * CHAR_WIDTH);
}

static Lines lay(const Text *t, bool bounded, float max_width) {
  int count = 0;
  float longest = 0;
  for (int p = 0; p < t->paragraphs; p++) {
    int cur = -1;
    for (int k = 0, n = word_count(t, p); k < n; k++) {
      int w = word_at(t, p, k);
      if (cur < 0) {
        cur = w;
      } else if (!bounded || (cur + 1 + w) * CHAR_WIDTH <= max_width + 0.01f) {
        cur += 1 + w;
      } else {
        emit(t, cur, &count, &longest);
        cur = w;
      }
    }
    emit(t, cur < 0 ? 0 : cur, &count, &longest);
  }
  Lines l = {count, longest, longest, t->max_lines > 0 && count > t->max_lines, count > t->paragraphs};
  if (l.truncated) {
    l.count = t->max_lines;
    if (bounded) l.longest = max_width;
  }
  return l;
}

static bc_size line_box(const Text *t, bc_mode mode, float width) {
  Lines l = lay(t, mode != BC_UNBOUNDED, width);
  float w = mode == BC_UNBOUNDED ? l.longest : mode == BC_EXACTLY ? width : fminf(l.longest, width);
  return (bc_size){w, l.count * LINE_HEIGHT};
}

static bc_size from_span(const Span *s, bc_mode mode, float width) {
  float height = s->count * LINE_HEIGHT;
  if (mode == BC_UNBOUNDED) return (bc_size){s->visible, height};
  if (mode == BC_EXACTLY) return (bc_size){width, height};
  return (bc_size){s->truncated ? width : fminf(s->visible, width), height};
}

static bc_size measure_by_lines(Text *t, bc_mode mode, float width) {
  for (int k = 0; k < t->kept_spans; k++) {
    const Span *s = &t->spans[k];
    bool serves = mode == BC_UNBOUNDED ? isinf(s->high) || s->unwrapped : s->low <= width + 0.01f && width <= s->high;
    if (serves) return from_span(s, mode, width);
  }
  g_measured++;
  spend(g_cost_us);
  bool bounded = mode != BC_UNBOUNDED;
  Lines l = lay(t, bounded, width);
  Span s = {l.visible, bounded ? width : INFINITY, !l.wrapped, l.count, l.visible, l.truncated};
  if (t->kept_spans < KEPT) t->spans[t->kept_spans++] = s;
  return from_span(&s, mode, width);
}

static bc_size measure_text(Text *t, bc_mode mode, float width) {
  g_calls++;
  if (g_line_memo) return measure_by_lines(t, mode, width);
  if (g_memo) {
    for (int k = 0; k < t->memos; k++) {
      if (t->memo[k].mode == mode && (mode == BC_UNBOUNDED || t->memo[k].width == width)) return t->memo[k].result;
    }
  }
  g_measured++;
  spend(g_cost_us);
  bc_size result = line_box(t, mode, width);
  if (g_memo && t->memos < KEPT) t->memo[t->memos++] = (Memo){mode, width, result};
  return result;
}

static bc_size measure_node(void *context, float width, bc_mode mode) {
  static const char *const modes[] = {"exactly", "at-most", "unbounded"};
  Text *t = context;
  if (g_trace != NULL) fprintf(g_trace, "%d width %s %g\n", t->id, modes[mode], width);
  return measure_text(t, mode, width);
}

static void forget(Text *t) {
  t->memos = 0;
  t->kept_spans = 0;
}

static void forget_all(Scenario *sc) {
  for (int i = 0; i < sc->count; i++) forget(&sc->texts[i]);
}

static char *read_file(const char *path) {
  FILE *f = fopen(path, "rb");
  if (f == NULL) fail("cannot read ", path);
  fseek(f, 0, SEEK_END);
  long size = ftell(f);
  fseek(f, 0, SEEK_SET);
  char *data = malloc((size_t)size + 1);
  if (data == NULL || fread(data, 1, (size_t)size, f) != (size_t)size) fail("cannot read ", path);
  data[size] = '\0';
  fclose(f);
  return data;
}

static bc_length length(const char *v) {
  if (strcmp(v, "auto") == 0) return (bc_length){BC_AUTO, 0};
  return (bc_length){v[strlen(v) - 1] == '%' ? BC_PERCENT : BC_POINTS, strtof(v, NULL)};
}

static void edges(const char *v, bc_length out[4]) {
  static const int order[4] = {BC_TOP, BC_END, BC_BOTTOM, BC_START};
  char parts[4][16];
  if (sscanf(v, "%15[^,],%15[^,],%15[^,],%15s", parts[0], parts[1], parts[2], parts[3]) != 4) {
    for (int k = 1; k < 4; k++) strcpy(parts[k], parts[0]);
  }
  for (int k = 0; k < 4; k++) out[order[k]] = length(parts[k]);
}

static void lengths(const char *v, float out[4]) {
  bc_length parsed[4];
  edges(v, parsed);
  for (int k = 0; k < 4; k++) out[k] = parsed[k].value;
}

static bc_align align(const char *v) {
  if (strcmp(v, "start") == 0) return BC_ALIGN_START;
  if (strcmp(v, "center") == 0) return BC_ALIGN_CENTER;
  if (strcmp(v, "end") == 0) return BC_ALIGN_END;
  return BC_STRETCH;
}

static bc_pack pack(const char *v) {
  if (strcmp(v, "center") == 0) return BC_PACK_CENTER;
  if (strcmp(v, "end") == 0) return BC_PACK_END;
  if (strcmp(v, "between") == 0) return BC_PACK_BETWEEN;
  return BC_PACK_START;
}

static void parse_text(Text *t, const char *value) {
  int paragraphs = 1, words = 1;
  for (const char *c = value; *c; c++) {
    paragraphs += *c == '/';
    words += *c == '.' || *c == '/';
  }
  t->words = malloc((size_t)words * sizeof *t->words);
  t->starts = malloc((size_t)(paragraphs + 1) * sizeof *t->starts);
  if (t->words == NULL || t->starts == NULL) fail("out of memory", "");
  t->paragraphs = paragraphs;
  t->starts[0] = 0;
  int n = 0, p = 0, number = 0;
  bool digits = false;
  for (const char *c = value;; c++) {
    if (*c >= '0' && *c <= '9') {
      number = number * 10 + (*c - '0');
      digits = true;
      continue;
    }
    if (digits) t->words[n++] = number;
    number = 0;
    digits = false;
    if (*c == '/' || *c == '\0') t->starts[++p] = n;
    if (*c == '\0') break;
  }
}

static void add_node(Scenario *sc, char *line) {
  if (sc->count == sc->capacity) {
    sc->capacity = sc->capacity > 0 ? 2 * sc->capacity : 1024;
    sc->nodes = realloc(sc->nodes, (size_t)sc->capacity * sizeof *sc->nodes);
    sc->texts = realloc(sc->texts, (size_t)sc->capacity * sizeof *sc->texts);
    if (sc->nodes == NULL || sc->texts == NULL) fail("out of memory", "");
  }
  int index = sc->count++;
  Spec *spec = &sc->nodes[index];
  Text *text = &sc->texts[index];
  memset(spec, 0, sizeof *spec);
  memset(text, 0, sizeof *text);
  text->id = index;
  spec->first = spec->last = spec->next = -1;
  char *field = strtok(line, " ");
  spec->parent = atoi(field);
  spec->text = strcmp(strtok(NULL, " "), "text") == 0;
  bool has_self = false;
  bc_align self = BC_STRETCH;
  float grow = 0, shrink = 0;
  bc_style *s = &spec->style;
  while ((field = strtok(NULL, " ")) != NULL) {
    char *value = strchr(field, '=');
    if (value == NULL) fail("bad property ", field);
    *value++ = '\0';
    if (strcmp(field, "dir") == 0) s->direction = strcmp(value, "row") == 0 ? BC_ROW : BC_COLUMN;
    else if (strcmp(field, "grow") == 0) grow = strtof(value, NULL);
    else if (strcmp(field, "shrink") == 0) shrink = strtof(value, NULL);
    else if (strcmp(field, "basis") == 0) continue;
    else if (strcmp(field, "w") == 0) s->size[BC_X] = length(value);
    else if (strcmp(field, "h") == 0) s->size[BC_Y] = length(value);
    else if (strcmp(field, "minw") == 0) s->min[BC_X] = length(value);
    else if (strcmp(field, "minh") == 0) s->min[BC_Y] = length(value);
    else if (strcmp(field, "maxw") == 0) s->max[BC_X] = length(value);
    else if (strcmp(field, "maxh") == 0) s->max[BC_Y] = length(value);
    else if (strcmp(field, "ai") == 0) spec->items = align(value);
    else if (strcmp(field, "as") == 0) {
      has_self = true;
      self = align(value);
    } else if (strcmp(field, "jc") == 0) s->pack = pack(value);
    else if (strcmp(field, "m") == 0) lengths(value, s->margin);
    else if (strcmp(field, "p") == 0) lengths(value, s->padding);
    else if (strcmp(field, "ins") == 0) edges(value, s->inset);
    else if (strcmp(field, "gap") == 0) s->gap = strtof(value, NULL);
    else if (strcmp(field, "ar") == 0) s->ratio = strtof(value, NULL);
    else if (strcmp(field, "pos") == 0) s->overlay = strcmp(value, "abs") == 0;
    else if (strcmp(field, "t") == 0) parse_text(text, value);
    else if (strcmp(field, "lines") == 0) text->max_lines = atoi(value);
    else if (strcmp(field, "res") == 0) text->reserve = atoi(value);
    else if (strcmp(field, "chg") == 0) spec->changes = true;
    else fail("unknown property ", field);
  }
  s->flex = grow > 0 ? BC_GROW : shrink > 0 ? BC_SHRINK : BC_RIGID;
  s->weight = grow > 0 ? grow : shrink;
  s->align = has_self ? self : spec->parent >= 0 ? sc->nodes[spec->parent].items : BC_STRETCH;
  if (spec->parent >= 0) {
    Spec *parent = &sc->nodes[spec->parent];
    if (parent->last >= 0) sc->nodes[parent->last].next = index;
    else parent->first = index;
    parent->last = index;
  }
}

static void load(Scenario *sc, const char *path, const char *name) {
  char *data = read_file(path);
  bool found = false;
  memset(sc, 0, sizeof *sc);
  for (char *line = data, *next; line != NULL; line = next) {
    next = strchr(line, '\n');
    if (next != NULL) *next++ = '\0';
    size_t len = strlen(line);
    if (len > 0 && line[len - 1] == '\r') line[--len] = '\0';
    if (len == 0) continue;
    if (strncmp(line, "scenario ", 9) == 0) {
      if (found) break;
      char scenario[64], width[16], mode[16];
      if (sscanf(line + 9, "%63s %15s %15s", scenario, width, mode) != 3) fail("bad scenario line ", line);
      if (strcmp(scenario, name) == 0) {
        found = true;
        strcpy(sc->name, scenario);
        sc->width = strcmp(width, "max") == 0 ? INFINITY : strtof(width, NULL);
        sc->rows = strcmp(mode, "rows") == 0;
      }
      continue;
    }
    if (found) add_node(sc, line);
  }
  if (!found) fail("no scenario ", name);
  sc->roots = malloc((size_t)sc->count * sizeof *sc->roots);
  if (sc->roots == NULL) fail("out of memory", "");
  for (int r = sc->nodes[0].first; r >= 0; r = sc->nodes[r].next) sc->roots[sc->nroots++] = r;
  free(data);
}

static void attach(Scenario *sc, Tree *tree, int i, int parent) {
  const Spec *spec = &sc->nodes[i];
  int id = bc_add(tree->tree, parent, &spec->style, spec->text ? &sc->texts[i] : NULL);
  if (id < 0) fail("out of memory", "");
  tree->ids[i] = id;
  for (int c = spec->first; c >= 0; c = sc->nodes[c].next) attach(sc, tree, c, id);
}

static Tree build(Scenario *sc, const int *rows, int count) {
  Tree tree = {bc_new(measure_node, sc->count), malloc((size_t)sc->count * sizeof(int))};
  if (tree.tree == NULL || tree.ids == NULL) fail("out of memory", "");
  for (int i = 0; i < sc->count; i++) tree.ids[i] = -1;
  tree.ids[0] = bc_add(tree.tree, -1, &sc->nodes[0].style, NULL);
  for (int r = 0; r < count; r++) attach(sc, &tree, rows[r], tree.ids[0]);
  return tree;
}

static void layout(const Scenario *sc, const Tree *tree, bool rtl) {
  bc_layout(tree->tree, sc->width, INFINITY, rtl);
}

static void free_tree(Tree *tree) {
  bc_free(tree->tree);
  free(tree->ids);
}

static int compare(const void *a, const void *b) {
  double x = *(const double *)a, y = *(const double *)b;
  return (x > y) - (x < y);
}

static double rank(const double *values, int n, double p) {
  double *sorted = malloc((size_t)n * sizeof *sorted);
  if (sorted == NULL) fail("out of memory", "");
  memcpy(sorted, values, (size_t)n * sizeof *sorted);
  qsort(sorted, (size_t)n, sizeof *sorted, compare);
  int i = (int)ceil(p * n);
  double result = sorted[i == 0 ? 0 : i - 1];
  free(sorted);
  return result;
}

static void frames(const Scenario *sc, const Tree *tree, Frame *out) {
  float *ax = malloc((size_t)sc->count * sizeof *ax), *ay = malloc((size_t)sc->count * sizeof *ay);
  if (ax == NULL || ay == NULL) fail("out of memory", "");
  for (int i = 0; i < sc->count; i++) {
    bc_frame f = bc_frame_of(tree->tree, tree->ids[i]);
    float x = f.x, y = f.y;
    int parent = sc->nodes[i].parent;
    if (parent >= 0) {
      x += ax[parent];
      y += ay[parent];
    }
    ax[i] = x;
    ay[i] = y;
    out[i] = (Frame){lroundf(x), lroundf(y), lroundf(f.width), lroundf(f.height)};
  }
  free(ax);
  free(ay);
}

static uint64_t hash_frames(const Frame *fs, int n) {
  uint64_t h = 14695981039346656037ull;
  for (int i = 0; i < n; i++) {
    long values[4] = {fs[i].x, fs[i].y, fs[i].w, fs[i].h};
    for (int v = 0; v < 4; v++) {
      uint32_t bits = (uint32_t)(int32_t)values[v];
      for (int b = 0; b < 4; b++) {
        h ^= (bits >> (8 * b)) & 0xff;
        h *= 1099511628211ull;
      }
    }
  }
  return h;
}

static void head(const char *measure, const Scenario *sc, const char *dir) {
  printf(
      "{\"engine\":\"%s\",\"scenario\":\"%s\",\"dir\":\"%s\",\"measure\":\"%s\",\"cost_us\":%g,\"memo\":%s,\"line_memo\":%s",
      ENGINE,
      sc->name,
      dir,
      measure,
      g_cost_us,
      g_memo ? "true" : "false",
      g_line_memo ? "true" : "false");
}

static void open_measure(Scenario *sc, bool rtl, const char *dir, const char *frames_dir, const char *trace_path) {
  double builds[31], layouts[31], spent = 0;
  int n = 0;
  uint64_t calls = 0, measured = 0;
  Frame *first = malloc((size_t)sc->count * sizeof *first);
  if (first == NULL) fail("out of memory", "");
  while (n == 0 || (spent < 2e6 && n < 31)) {
    if (g_memo || g_line_memo) forget_all(sc);
    if (n == 0 && trace_path != NULL && (g_trace = fopen(trace_path, "w")) == NULL) fail("cannot write ", trace_path);
    double t0 = now_us();
    Tree tree = build(sc, sc->roots, sc->nroots);
    double t1 = now_us();
    g_calls = 0;
    g_measured = 0;
    layout(sc, &tree, rtl);
    double t2 = now_us();
    if (g_trace != NULL) {
      fclose(g_trace);
      g_trace = NULL;
    }
    if (n == 0) {
      calls = g_calls;
      measured = g_measured;
      frames(sc, &tree, first);
    }
    builds[n] = t1 - t0;
    layouts[n] = t2 - t1;
    n++;
    spent += t2 - t0;
    free_tree(&tree);
  }
  head(sc->rows ? "open" : "whole", sc, dir);
  printf(
      ",\"n\":%d,\"nodes\":%d,\"layout_p50_us\":%.3f,\"layout_p90_us\":%.3f,\"layout_min_us\":%.3f,\"build_p50_us\":%.3f,\"calls\":%llu,\"measured\":%llu,\"hash\":\"%016llx\"}\n",
      n,
      sc->count,
      rank(layouts, n, 0.5),
      rank(layouts, n, 0.9),
      rank(layouts, n, 0.0),
      rank(builds, n, 0.5),
      (unsigned long long)calls,
      (unsigned long long)measured,
      (unsigned long long)hash_frames(first, sc->count));
  fflush(stdout);
  if (frames_dir != NULL) {
    char path[1024];
    snprintf(path, sizeof path, "%s/%s.%s.%s.frames", frames_dir, ENGINE, sc->name, dir);
    FILE *f = fopen(path, "w");
    if (f == NULL) fail("cannot write ", path);
    for (int i = 0; i < sc->count; i++) fprintf(f, "%ld %ld %ld %ld\n", first[i].x, first[i].y, first[i].w, first[i].h);
    fclose(f);
  }
  free(first);
}

static void rows_measure(Scenario *sc, bool rtl, const char *dir) {
  double *times = malloc((size_t)sc->nroots * sizeof *times);
  if (times == NULL) fail("out of memory", "");
  for (int r = 0; r < sc->nroots; r++) {
    double best = 0;
    for (int k = 0; k < 3; k++) {
      if (g_memo || g_line_memo) forget_all(sc);
      Tree tree = build(sc, &sc->roots[r], 1);
      double t0 = now_us();
      layout(sc, &tree, rtl);
      double t = now_us() - t0;
      best = k == 0 || t < best ? t : best;
      free_tree(&tree);
    }
    times[r] = best;
  }
  head("rows", sc, dir);
  printf(
      ",\"n\":%d,\"p50_us\":%.3f,\"p90_us\":%.3f,\"max_us\":%.3f}\n",
      sc->nroots,
      rank(times, sc->nroots, 0.5),
      rank(times, sc->nroots, 0.9),
      rank(times, sc->nroots, 1.0));
  fflush(stdout);
  free(times);
}

static void toggle(Scenario *sc, const Tree *tree, int i) {
  sc->texts[i].extra = !sc->texts[i].extra;
  forget(&sc->texts[i]);
  bc_dirty(tree->tree, tree->ids[i]);
}

static void change_measure(Scenario *sc, bool rtl, const char *dir) {
  int count = 0;
  int *targets = malloc((size_t)sc->count * sizeof *targets);
  if (targets == NULL) fail("out of memory", "");
  for (int i = 0; i < sc->count; i++) {
    if (sc->nodes[i].text && sc->nodes[i].changes) targets[count++] = i;
  }
  int k = count < 100 ? count : 100;
  if (k == 0) {
    free(targets);
    return;
  }
  if (g_memo || g_line_memo) forget_all(sc);
  Tree tree = build(sc, sc->roots, sc->nroots);
  layout(sc, &tree, rtl);
  double times[100], calls[100], measured[100];
  for (int j = 0; j < k; j++) {
    int i = targets[(long long)j * count / k];
    toggle(sc, &tree, i);
    g_calls = 0;
    g_measured = 0;
    double t0 = now_us();
    layout(sc, &tree, rtl);
    times[j] = now_us() - t0;
    calls[j] = (double)g_calls;
    measured[j] = (double)g_measured;
    toggle(sc, &tree, i);
    layout(sc, &tree, rtl);
  }
  free_tree(&tree);
  free(targets);
  head("change", sc, dir);
  printf(
      ",\"n\":%d,\"p50_us\":%.3f,\"p90_us\":%.3f,\"max_us\":%.3f,\"calls_p50\":%.0f,\"calls_max\":%.0f,\"measured_p50\":%.0f,\"measured_max\":%.0f}\n",
      k,
      rank(times, k, 0.5),
      rank(times, k, 0.9),
      rank(times, k, 1.0),
      rank(calls, k, 0.5),
      rank(calls, k, 1.0),
      rank(measured, k, 0.5),
      rank(measured, k, 1.0));
  fflush(stdout);
}

int main(int argc, char **argv) {
  const char *positional[4];
  const char *trace_path = NULL;
  int count = 0;
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--cost") == 0 && i + 1 < argc) g_cost_us = strtod(argv[++i], NULL);
    else if (strcmp(argv[i], "--memo") == 0) g_memo = true;
    else if (strcmp(argv[i], "--line-memo") == 0) g_line_memo = true;
    else if (strcmp(argv[i], "--trace") == 0 && i + 1 < argc) trace_path = argv[++i];
    else if (count < 4) positional[count++] = argv[i];
    else count++;
  }
  if (count < 3 || count > 4) {
    fprintf(stderr, "usage: box-constraints-bench <scenarios> <scenario> ltr|rtl [frames dir] [--cost <us>] [--memo | --line-memo] [--trace <file>]\n");
    return 2;
  }
  bool rtl = strcmp(positional[2], "rtl") == 0;
  const char *dir = rtl ? "rtl" : "ltr";
  Scenario sc;
  load(&sc, positional[0], positional[1]);
  open_measure(&sc, rtl, dir, count == 4 ? positional[3] : NULL, trace_path);
  if (sc.rows) {
    rows_measure(&sc, rtl, dir);
    change_measure(&sc, rtl, dir);
  }
  return 0;
}
