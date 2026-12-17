#ifdef _WIN32
#define _CRT_SECURE_NO_WARNINGS
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#define strtok_r strtok_s
#else
#include <time.h>
#endif

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "layout.h"
#include "solver.h"

#ifndef ENGINE
#define ENGINE "f1"
#endif
#define CHAR_WIDTH 8.0f
#define LINE_HEIGHT 20.0f
#define BASELINE 15.0f
#define EXTRA_WORD 5
#define KEPT 8
#define FREE_NAMES 16

typedef struct {
  bc_mode mode;
  float width;
  bc_metrics result;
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
  bool extra, rtl;
  Memo memo[KEPT];
  int memos;
  Span spans[KEPT];
  int kept_spans;
} Text;

typedef struct {
  int parent, first, last, next;
  bool text, changes, has_self;
  bc_align items, self;
  bc_style style;
  bc_track *tracks;
  char *refs;
} Spec;

typedef struct {
  int container;
  char *line;
} RelLine;

typedef struct {
  char name[64];
  float width, height;
  int mode;
  Spec *nodes;
  Text *texts;
  int count, capacity;
  int *roots, nroots;
  RelLine *rels;
  int nrels, cap_rels;
  float env[4];
} Scenario;

enum { MODE_ROWS, MODE_WHOLE, MODE_RECORD };

typedef struct {
  bc_tree *tree;
  int *ids;
} Tree;

typedef struct {
  long x, y, w, h;
  bool hidden;
} Frame;

typedef struct {
  int count;
  float longest, visible, last;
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

static void emit(const Text *t, int chars, float width, int *count, float *longest, float *last) {
  (*count)++;
  if (t->max_lines == 0 || *count <= t->max_lines) {
    *longest = fmaxf(*longest, chars * width);
    *last = chars * width;
  }
}

static Lines lay(const Text *t, bool bounded, float max_width, float scale) {
  int count = 0;
  float longest = 0, last = 0, width = CHAR_WIDTH * scale;
  for (int p = 0; p < t->paragraphs; p++) {
    int cur = -1;
    for (int k = 0, n = word_count(t, p); k < n; k++) {
      int w = word_at(t, p, k);
      if (cur < 0) {
        cur = w;
      } else if (!bounded || (cur + 1 + w) * width <= max_width + 0.01f) {
        cur += 1 + w;
      } else {
        emit(t, cur, width, &count, &longest, &last);
        cur = w;
      }
    }
    emit(t, cur < 0 ? 0 : cur, width, &count, &longest, &last);
  }
  Lines l = {count, longest, longest, last, t->max_lines > 0 && count > t->max_lines, count > t->paragraphs};
  if (l.truncated) {
    l.count = t->max_lines;
    if (bounded) {
      l.longest = max_width;
      l.last = fminf(l.last, max_width);
    }
  }
  return l;
}

static bc_metrics metrics_of(const Text *t, float width, float height, int lines, float longest, float last, float scale) {
  bc_metrics m;
  m.width = width;
  m.height = height;
  m.first_baseline = BASELINE * scale;
  m.last_baseline = BASELINE * scale + LINE_HEIGHT * scale * (float)(lines > 0 ? lines - 1 : 0);
  m.last_line_end = last;
  m.longest_line = longest;
  m.lines = lines;
  m.rtl = t->rtl;
  return m;
}

static bc_metrics line_box(const Text *t, bc_mode mode, float width, float scale) {
  Lines l = lay(t, mode != BC_UNBOUNDED, width, scale);
  float w = mode == BC_UNBOUNDED ? l.longest : mode == BC_EXACTLY ? width : fminf(l.longest, width);
  return metrics_of(t, w, l.count * LINE_HEIGHT * scale, l.count, l.visible, l.last, scale);
}

static bc_metrics from_span(const Text *t, const Span *s, bc_mode mode, float width) {
  float height = s->count * LINE_HEIGHT;
  float w = mode == BC_UNBOUNDED ? s->visible : mode == BC_EXACTLY ? width : s->truncated ? width : fminf(s->visible, width);
  return metrics_of(t, w, height, s->count, s->visible, 0, 1);
}

static bc_metrics measure_by_lines(Text *t, bc_mode mode, float width) {
  for (int k = 0; k < t->kept_spans; k++) {
    const Span *s = &t->spans[k];
    bool serves = mode == BC_UNBOUNDED ? isinf(s->high) || s->unwrapped : s->low <= width + 0.01f && width <= s->high;
    if (serves) return from_span(t, s, mode, width);
  }
  g_measured++;
  spend(g_cost_us);
  bool bounded = mode != BC_UNBOUNDED;
  Lines l = lay(t, bounded, width, 1);
  Span s = {l.visible, bounded ? width : INFINITY, !l.wrapped, l.count, l.visible, l.truncated};
  if (t->kept_spans < KEPT) t->spans[t->kept_spans++] = s;
  return from_span(t, &s, mode, width);
}

static bc_metrics measure_text(Text *t, bc_mode mode, float width, float scale) {
  g_calls++;
  if (scale == 1 && g_line_memo) return measure_by_lines(t, mode, width);
  if (scale == 1 && g_memo) {
    for (int k = 0; k < t->memos; k++) {
      if (t->memo[k].mode == mode && (mode == BC_UNBOUNDED || t->memo[k].width == width)) return t->memo[k].result;
    }
  }
  g_measured++;
  spend(g_cost_us);
  bc_metrics result = line_box(t, mode, width, scale);
  if (scale == 1 && g_memo && t->memos < KEPT) t->memo[t->memos++] = (Memo){mode, width, result};
  return result;
}

static bc_metrics measure_node(void *context, float width, bc_mode mode, float scale) {
  static const char *const modes[] = {"exactly", "at-most", "unbounded"};
  Text *t = context;
  if (g_trace != NULL) fprintf(g_trace, "%d width %s %g\n", t->id, modes[mode], width);
  return measure_text(t, mode, width, scale);
}

static bc_frame range_of(void *context, float width, float scale, int from, int to) {
  const Text *t = context;
  float cw = CHAR_WIDTH * scale, lh = LINE_HEIGHT * scale;
  bool bounded = isfinite(width);
  int line = 0, index = 0, start = 0, end = 0, start_line = 0;
  for (int p = 0; p < t->paragraphs; p++) {
    int cur = -1;
    for (int k = 0, n = word_count(t, p); k < n; k++) {
      int w = word_at(t, p, k), at;
      if (cur < 0) {
        at = 0;
        cur = w;
      } else if (!bounded || (cur + 1 + w) * cw <= width + 0.01f) {
        at = cur + 1;
        cur += 1 + w;
      } else {
        line++;
        at = 0;
        cur = w;
      }
      if (index == from) {
        start = at;
        start_line = line;
      }
      if (index == to) end = at + w;
      index++;
    }
    line++;
  }
  return (bc_frame){start * cw, start_line * lh, (end - start) * cw, lh};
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

static char *copy(const char *s) {
  size_t n = strlen(s) + 1;
  char *c = malloc(n);
  if (c == NULL) fail("out of memory", "");
  memcpy(c, s, n);
  return c;
}

static bc_length length(const char *v) {
  if (strcmp(v, "auto") == 0) return (bc_length){BC_AUTO, 0, 0};
  if (strcmp(v, "fit") == 0) return (bc_length){BC_FIT, 0, 0};
  char *end;
  float value = strtof(v, &end);
  if (*end == '%') return (bc_length){BC_PERCENT, value, end[1] != '\0' ? strtof(end + 1, NULL) : 0};
  return (bc_length){BC_POINTS, value, 0};
}

static void edges(const char *v, bc_length out[4]) {
  static const int order[4] = {BC_TOP, BC_END, BC_BOTTOM, BC_START};
  char parts[4][16];
  if (sscanf(v, "%15[^,],%15[^,],%15[^,],%15s", parts[0], parts[1], parts[2], parts[3]) != 4) {
    snprintf(parts[0], sizeof parts[0], "%s", v);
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

static bc_track *tracks(const char *v, int *count) {
  int n = 1;
  for (const char *c = v; *c; c++) n += *c == ',';
  bc_track *out = calloc((size_t)n, sizeof *out);
  if (out == NULL) fail("out of memory", "");
  const char *c = v;
  for (int k = 0; k < n; k++) {
    if (strncmp(c, "max", 3) == 0) {
      out[k] = (bc_track){BC_TRACK_MAX, 0};
    } else {
      char *end;
      float value = strtof(c, &end);
      out[k] = (bc_track){strncmp(end, "fr", 2) == 0 ? BC_TRACK_FR : BC_TRACK_POINTS, value};
    }
    const char *comma = strchr(c, ',');
    c = comma != NULL ? comma + 1 : c + strlen(c);
  }
  *count = n;
  return out;
}

static bc_op op_at(const char *v, int *width) {
  *width = 2;
  if (strncmp(v, "<=", 2) == 0) return BC_LE;
  if (strncmp(v, ">=", 2) == 0) return BC_GE;
  *width = 1;
  if (*v == '<') return BC_LT;
  if (*v == '>') return BC_GT;
  return BC_EQ;
}

static bc_operand side_operand(const char *v, float *value, float *factor) {
  *factor = 1;
  *value = 0;
  if (strncmp(v, "aw", 2) == 0 || strncmp(v, "ah", 2) == 0) {
    if (v[2] == '*') *factor = strtof(v + 3, NULL);
    return v[1] == 'w' ? BC_AVAILABLE_WIDTH : BC_AVAILABLE_HEIGHT;
  }
  *value = strtof(v, NULL);
  return BC_CONSTANT;
}

static bc_cond condition(const char *v) {
  bc_cond c;
  memset(&c, 0, sizeof c);
  if (strncmp(v, "mark:", 5) == 0 || strncmp(v, "!mark:", 6) == 0) {
    c.kind = BC_COND_MARK;
    c.negate = v[0] == '!';
    c.subject = atoi(strchr(v, ':') + 1);
    return c;
  }
  const char *o = strpbrk(v, "<>=");
  if (o == NULL) fail("bad condition ", v);
  int width;
  c.op = op_at(o, &width);
  float unused;
  if (strncmp(v, "sb", 2) == 0) {
    c.kind = BC_COND_ENV;
    c.subject = 0;
  } else {
    c.kind = BC_COND_SIZE;
    c.left = side_operand(v, &unused, &unused);
  }
  c.right = side_operand(o + width, &c.value, &c.factor);
  return c;
}

static bc_prop prop_named(const char *v) {
  static const char *const names[] = {"w", "h", "minw", "maxw", "minh", "maxh", "x", "y", "r", "b", "cx", "cy", "bl"};
  for (int k = 0; k < 13; k++) {
    if (strcmp(v, names[k]) == 0) return (bc_prop)k;
  }
  fail("bad property name ", v);
  return BC_P_W;
}

static bc_var var_named(const char *v) {
  static const char *const names[] = {"l", "t", "r", "b", "w", "h", "cx", "cy"};
  for (int k = 0; k < 8; k++) {
    if (strcmp(v, names[k]) == 0) return (bc_var)k;
  }
  fail("bad variable name ", v);
  return BC_V_L;
}

static bool has_letter(const char *v) {
  for (; *v; v++) {
    if ((*v >= 'a' && *v <= 'z') || *v == '$') return true;
  }
  return false;
}

static void split_term(char *term, float *coef, char **operand) {
  float sign = 1;
  if (*term == '-') {
    sign = -1;
    term++;
  }
  char *star = strchr(term, '*');
  if (star != NULL) {
    *star = '\0';
    *coef = sign * strtof(term, NULL);
    *operand = star + 1;
  } else if (has_letter(term)) {
    *coef = sign;
    *operand = term;
  } else {
    *coef = sign * strtof(term, NULL);
    *operand = NULL;
  }
}

static int ref_terms(char *expr, bc_term *terms, float *offset) {
  int count = 0;
  *offset = 0;
  for (char *term = strtok(expr, "+"); term != NULL; term = strtok(NULL, "+")) {
    float coef;
    char *operand;
    split_term(term, &coef, &operand);
    if (operand == NULL) {
      *offset += coef;
      continue;
    }
    if (count == 4) fail("too many terms ", term);
    char *dot = strchr(operand, '.');
    if (dot == NULL) fail("bad operand ", operand);
    *dot = '\0';
    terms[count].node = operand[0] == 'p' ? BC_PARENT : atoi(operand);
    terms[count].prop = prop_named(dot + 1);
    terms[count].factor = coef;
    count++;
  }
  return count;
}

static void add_refs(Tree *tree, const Scenario *sc, int i) {
  char *all = copy(sc->nodes[i].refs), *save = NULL;
  for (char *one = strtok_r(all, ";", &save); one != NULL; one = strtok_r(NULL, ";", &save)) {
    char *colon = strchr(one, ':');
    if (colon == NULL) fail("bad reference ", one);
    *colon = '\0';
    bc_term terms[4];
    float offset;
    int count = ref_terms(colon + 1, terms, &offset);
    for (int k = 0; k < count; k++) {
      if (terms[k].node >= 0) terms[k].node = tree->ids[terms[k].node];
    }
    bc_ref(tree->tree, tree->ids[i], prop_named(one), terms, count, offset);
  }
  free(all);
}

typedef struct {
  int container;
  char names[FREE_NAMES][16];
  int count;
} FreeNames;

static int free_index(FreeNames *names, const char *name) {
  for (int k = 0; k < names->count; k++) {
    if (strcmp(names->names[k], name) == 0) return k;
  }
  if (names->count == FREE_NAMES) fail("too many free variables ", name);
  snprintf(names->names[names->count], sizeof names->names[0], "%s", name);
  return names->count++;
}

static int rel_side(char *expr, double sign, bc_sterm *terms, int count, double *constant, FreeNames *names, const Tree *tree) {
  for (char *term = strtok(expr, "+"); term != NULL; term = strtok(NULL, "+")) {
    float coef;
    char *operand;
    split_term(term, &coef, &operand);
    if (operand == NULL) {
      *constant += sign * coef;
      continue;
    }
    if (count == 8) fail("too many solver terms ", term);
    bc_sterm *s = &terms[count++];
    s->coef = sign * coef;
    if (operand[0] == '$') {
      s->var = BC_V_FREE;
      s->free = free_index(names, operand + 1);
      s->node = -1;
      continue;
    }
    char *dot = strchr(operand, '.');
    if (dot == NULL) fail("bad solver operand ", operand);
    *dot = '\0';
    s->node = tree->ids[atoi(operand)];
    s->var = var_named(dot + 1);
    s->free = 0;
  }
  return count;
}

static double strength_named(const char *v) {
  if (strcmp(v, "required") == 0) return SV_REQUIRED;
  if (strcmp(v, "strong") == 0) return SV_STRONG;
  if (strcmp(v, "medium") == 0) return SV_MEDIUM;
  return SV_WEAK;
}

static void add_relations(Tree *tree, const Scenario *sc) {
  if (sc->nrels == 0) return;
  FreeNames *names = malloc((size_t)sc->nrels * sizeof *names);
  if (names == NULL) fail("out of memory", "");
  int containers = 0;
  for (int r = 0; r < sc->nrels; r++) {
    char *line = copy(sc->rels[r].line);
    char *fields[4];
    int n = 0;
    for (char *f = strtok(line, " "); f != NULL && n < 4; f = strtok(NULL, " ")) fields[n++] = f;
    if (n != 4) fail("bad relation ", sc->rels[r].line);
    int container = sc->rels[r].container;
    FreeNames *names_of = NULL;
    for (int k = 0; k < containers; k++) {
      if (names[k].container == container) names_of = &names[k];
    }
    if (names_of == NULL) {
      names_of = &names[containers++];
      names_of->container = container;
      names_of->count = 0;
    }
    char *lhs = copy(fields[0]), *rhs = copy(fields[2]);
    bc_sterm terms[8];
    double constant = 0;
    int count = rel_side(lhs, 1, terms, 0, &constant, names_of, tree);
    count = rel_side(rhs, -1, terms, count, &constant, names_of, tree);
    int op = strcmp(fields[1], "<=") == 0 ? -1 : strcmp(fields[1], ">=") == 0 ? 1 : 0;
    bc_relation(tree->tree, tree->ids[container], terms, count, constant, op, strength_named(fields[3]));
    free(lhs);
    free(rhs);
    free(line);
  }
  for (int k = 0; k < containers; k++) bc_free_vars(tree->tree, tree->ids[names[k].container], names[k].count);
  free(names);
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
  spec->style = bc_default_style();
  char *field = strtok(line, " ");
  spec->parent = atoi(field);
  spec->text = strcmp(strtok(NULL, " "), "text") == 0;
  bc_style *s = &spec->style;
  while ((field = strtok(NULL, " ")) != NULL) {
    char *value = strchr(field, '=');
    if (value == NULL) fail("bad property ", field);
    *value++ = '\0';
    if (strcmp(field, "dir") == 0) s->direction = strcmp(value, "row") == 0 ? BC_ROW : BC_COLUMN;
    else if (strcmp(field, "grow") == 0) s->grow = strtof(value, NULL);
    else if (strcmp(field, "shrink") == 0) s->shrink = strtof(value, NULL);
    else if (strcmp(field, "basis") == 0) s->basis = length(value);
    else if (strcmp(field, "w") == 0) s->size[BC_X] = length(value);
    else if (strcmp(field, "h") == 0) s->size[BC_Y] = length(value);
    else if (strcmp(field, "minw") == 0) s->min[BC_X] = length(value);
    else if (strcmp(field, "minh") == 0) s->min[BC_Y] = length(value);
    else if (strcmp(field, "maxw") == 0) s->max[BC_X] = length(value);
    else if (strcmp(field, "maxh") == 0) s->max[BC_Y] = length(value);
    else if (strcmp(field, "ai") == 0) spec->items = align(value);
    else if (strcmp(field, "as") == 0) {
      spec->has_self = true;
      spec->self = align(value);
    } else if (strcmp(field, "jc") == 0) s->pack = pack(value);
    else if (strcmp(field, "m") == 0) lengths(value, s->margin);
    else if (strcmp(field, "p") == 0) lengths(value, s->padding);
    else if (strcmp(field, "ins") == 0) edges(value, s->inset);
    else if (strcmp(field, "gap") == 0) s->gap = strtof(value, NULL);
    else if (strcmp(field, "ar") == 0) s->ratio = strtof(value, NULL);
    else if (strcmp(field, "armax") == 0) s->ratio_max = strtof(value, NULL);
    else if (strcmp(field, "pos") == 0) s->overlay = strcmp(value, "abs") == 0;
    else if (strcmp(field, "t") == 0) parse_text(text, value);
    else if (strcmp(field, "lines") == 0) text->max_lines = atoi(value);
    else if (strcmp(field, "res") == 0) text->reserve = atoi(value);
    else if (strcmp(field, "chg") == 0) spec->changes = true;
    else if (strcmp(field, "wrap") == 0) s->wrap = true;
    else if (strcmp(field, "grid") == 0) {
      s->kind = BC_GRID;
      spec->tracks = tracks(value, &s->ntracks);
      s->tracks = spec->tracks;
    } else if (strcmp(field, "cell") == 0) {
      if (sscanf(value, "%d.%d", &s->row, &s->column) != 2) fail("bad cell ", value);
    } else if (strcmp(field, "alt") == 0) s->kind = BC_ALT;
    else if (strcmp(field, "solve") == 0) s->kind = BC_SOLVE;
    else if (strcmp(field, "tw") == 0) s->longest = strcmp(value, "longest") == 0;
    else if (strcmp(field, "fit") == 0) s->fit = strtof(value, NULL);
    else if (strcmp(field, "trail") == 0) s->trail = atoi(value);
    else if (strcmp(field, "tgap") == 0) s->trail_gap = strtof(value, NULL);
    else if (strcmp(field, "trule") == 0) s->trail_rule = strcmp(value, "rtl") == 0 ? BC_TRAIL_BELOW_IF_RTL : BC_TRAIL_BELOW_IF_DIRECTIONS_DIFFER;
    else if (strcmp(field, "tdir") == 0) text->rtl = strcmp(value, "rtl") == 0;
    else if (strcmp(field, "ref") == 0) spec->refs = copy(value);
    else if (strcmp(field, "when") == 0) s->when = condition(value);
    else if (strcmp(field, "anchor") == 0) s->anchor = atoi(value);
    else if (strcmp(field, "ax") == 0) s->anchor_x = align(value);
    else if (strcmp(field, "ay") == 0) s->anchor_y = strcmp(value, "below") == 0 ? BC_BELOW : strcmp(value, "auto") == 0 ? BC_EITHER : BC_ABOVE;
    else if (strcmp(field, "range") == 0) {
      if (sscanf(value, "%d-%d", &s->range_from, &s->range_to) != 2) fail("bad range ", value);
    } else if (strcmp(field, "clamp") == 0) s->clamp = true;
    else if (strcmp(field, "mark") == 0) s->mark = true;
    else fail("unknown property ", field);
  }
  if (spec->parent >= 0) {
    Spec *parent = &sc->nodes[spec->parent];
    if (parent->last >= 0) sc->nodes[parent->last].next = index;
    else parent->first = index;
    parent->last = index;
  }
}

static void resolve_alignment(Scenario *sc) {
  for (int i = 0; i < sc->count; i++) {
    Spec *spec = &sc->nodes[i];
    spec->style.align = spec->has_self ? spec->self : spec->parent >= 0 ? sc->nodes[spec->parent].items : BC_STRETCH;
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
      char scenario[64], width[16], mode[16], minimum[16], height[16] = "max";
      if (sscanf(line + 9, "%63s %15s %15s %15s %15s", scenario, width, mode, minimum, height) < 3) fail("bad scenario line ", line);
      if (strcmp(scenario, name) == 0) {
        found = true;
        strcpy(sc->name, scenario);
        sc->width = strcmp(width, "max") == 0 ? INFINITY : strtof(width, NULL);
        sc->height = strcmp(height, "max") == 0 ? INFINITY : strtof(height, NULL);
        sc->mode = strcmp(mode, "rows") == 0 ? MODE_ROWS : strcmp(mode, "record") == 0 ? MODE_RECORD : MODE_WHOLE;
      }
      continue;
    }
    if (!found) continue;
    if (strncmp(line, "expect", 6) == 0 || strncmp(line, "#", 1) == 0) continue;
    if (strncmp(line, "env ", 4) == 0) {
      char key[16];
      float value;
      if (sscanf(line + 4, "%15s %f", key, &value) == 2 && strcmp(key, "sb") == 0) sc->env[0] = value;
      continue;
    }
    if (strncmp(line, "rel ", 4) == 0) {
      if (sc->nrels == sc->cap_rels) {
        sc->cap_rels = sc->cap_rels > 0 ? 2 * sc->cap_rels : 16;
        sc->rels = realloc(sc->rels, (size_t)sc->cap_rels * sizeof *sc->rels);
        if (sc->rels == NULL) fail("out of memory", "");
      }
      char *rest;
      int container = (int)strtol(line + 4, &rest, 10);
      sc->rels[sc->nrels].container = container;
      sc->rels[sc->nrels].line = copy(rest + 1);
      sc->nrels++;
      continue;
    }
    add_node(sc, line);
  }
  if (!found) fail("no scenario ", name);
  resolve_alignment(sc);
  sc->roots = malloc((size_t)(sc->count > 0 ? sc->count : 1) * sizeof *sc->roots);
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
  Tree tree = {bc_new(measure_node, range_of, sc->count), malloc((size_t)sc->count * sizeof(int))};
  if (tree.tree == NULL || tree.ids == NULL) fail("out of memory", "");
  bc_set_clock(tree.tree, now_us);
  bc_set_env(tree.tree, 0, sc->env[0]);
  for (int i = 0; i < sc->count; i++) tree.ids[i] = -1;
  tree.ids[0] = bc_add(tree.tree, -1, &sc->nodes[0].style, NULL);
  for (int r = 0; r < count; r++) attach(sc, &tree, rows[r], tree.ids[0]);
  if (count == sc->nroots) {
    for (int i = 0; sc->mode == MODE_RECORD && i < sc->count; i++) {
      if (tree.ids[i] != i) fail("record nodes must be listed in depth-first order", "");
    }
    for (int i = 0; i < sc->count; i++) {
      if (sc->nodes[i].refs != NULL) add_refs(&tree, sc, i);
    }
    add_relations(&tree, sc);
  }
  return tree;
}

static void layout(const Scenario *sc, const Tree *tree, bool rtl) {
  bc_layout(tree->tree, sc->width, sc->height, rtl);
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
    if (tree->ids[i] < 0) {
      out[i] = (Frame){0, 0, 0, 0, true};
      ax[i] = ay[i] = 0;
      continue;
    }
    bc_frame f = bc_frame_of(tree->tree, tree->ids[i]);
    float x = f.x, y = f.y;
    int parent = sc->nodes[i].parent;
    if (parent >= 0) {
      x += ax[parent];
      y += ay[parent];
    }
    ax[i] = x;
    ay[i] = y;
    out[i] = (Frame){lroundf(x), lroundf(y), lroundf(f.width), lroundf(f.height), bc_hidden(tree->tree, tree->ids[i])};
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

static void write_frames(const Scenario *sc, const char *frames_dir, const char *dir, const Frame *fs) {
  char path[1024];
  snprintf(path, sizeof path, "%s/%s.%s.%s.frames", frames_dir, ENGINE, sc->name, dir);
  FILE *f = fopen(path, "w");
  if (f == NULL) fail("cannot write ", path);
  for (int i = 0; i < sc->count; i++) {
    if (fs[i].hidden) {
      fprintf(f, "hidden\n");
    } else {
      fprintf(f, "%ld %ld %ld %ld\n", fs[i].x, fs[i].y, fs[i].w, fs[i].h);
    }
  }
  fclose(f);
}

static void open_measure(Scenario *sc, bool rtl, const char *dir, const char *frames_dir, const char *trace_path) {
  double builds[31], layouts[31], solvers[31], spent = 0;
  int n = 0;
  uint64_t calls = 0, measured = 0;
  bc_stats stats = {0, 0, 0, 0};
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
      stats = bc_stats_of(tree.tree);
      frames(sc, &tree, first);
    }
    builds[n] = t1 - t0;
    layouts[n] = t2 - t1;
    solvers[n] = bc_stats_of(tree.tree).solver_us;
    n++;
    spent += t2 - t0;
    free_tree(&tree);
  }
  head(sc->mode == MODE_ROWS ? "open" : sc->mode == MODE_RECORD ? "record" : "whole", sc, dir);
  printf(
      ",\"n\":%d,\"nodes\":%d,\"layout_p50_us\":%.3f,\"layout_p90_us\":%.3f,\"layout_min_us\":%.3f,\"build_p50_us\":%.3f,\"calls\":%llu,\"measured\":%llu,\"computed\":%llu,\"solver_us\":%.3f,\"solves\":%d,\"refused\":%d,\"hash\":\"%016llx\"}\n",
      n,
      sc->count,
      rank(layouts, n, 0.5),
      rank(layouts, n, 0.9),
      rank(layouts, n, 0.0),
      rank(builds, n, 0.5),
      (unsigned long long)calls,
      (unsigned long long)measured,
      (unsigned long long)stats.computed,
      rank(solvers, n, 0.5),
      stats.solves,
      stats.refused,
      (unsigned long long)hash_frames(first, sc->count));
  fflush(stdout);
  if (frames_dir != NULL) write_frames(sc, frames_dir, dir, first);
  free(first);
}

static void warm_measure(Scenario *sc, bool rtl, const char *dir) {
  Tree tree = build(sc, sc->roots, sc->nroots);
  layout(sc, &tree, rtl);
  double times[64], solver[64];
  int n = 0;
  for (int k = 0; k < 64; k++) {
    for (int i = 0; i < sc->count; i++) {
      if (sc->nodes[i].text) bc_dirty(tree.tree, tree.ids[i]);
    }
    bc_reset_stats(tree.tree);
    double t0 = now_us();
    layout(sc, &tree, rtl);
    times[n] = now_us() - t0;
    solver[n] = bc_stats_of(tree.tree).solver_us;
    n++;
  }
  free_tree(&tree);
  head("warm", sc, dir);
  printf(",\"n\":%d,\"p50_us\":%.3f,\"solver_p50_us\":%.3f}\n", n, rank(times, n, 0.5), rank(solver, n, 0.5));
  fflush(stdout);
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
  double times[100], calls[100], measured[100], computed[100];
  for (int j = 0; j < k; j++) {
    int i = targets[(long long)j * count / k];
    toggle(sc, &tree, i);
    g_calls = 0;
    g_measured = 0;
    bc_reset_stats(tree.tree);
    double t0 = now_us();
    layout(sc, &tree, rtl);
    times[j] = now_us() - t0;
    calls[j] = (double)g_calls;
    measured[j] = (double)g_measured;
    computed[j] = (double)bc_stats_of(tree.tree).computed;
    toggle(sc, &tree, i);
    layout(sc, &tree, rtl);
  }
  free_tree(&tree);
  free(targets);
  head("change", sc, dir);
  printf(
      ",\"n\":%d,\"p50_us\":%.3f,\"p90_us\":%.3f,\"max_us\":%.3f,\"calls_p50\":%.0f,\"calls_max\":%.0f,\"measured_p50\":%.0f,\"measured_max\":%.0f,\"computed_p50\":%.0f}\n",
      k,
      rank(times, k, 0.5),
      rank(times, k, 0.9),
      rank(times, k, 1.0),
      rank(calls, k, 0.5),
      rank(calls, k, 1.0),
      rank(measured, k, 0.5),
      rank(measured, k, 1.0),
      rank(computed, k, 0.5));
  fflush(stdout);
}

static void wall_measure(void) {
  enum { LEVELS = 9, STATIONS = 40 };
  double times[31], spent = 0, gap = 0.03, check = 0;
  int n = 0, refused = 0;
  while (n == 0 || (spent < 2e6 && n < 31)) {
    double t0 = now_us();
    sv_solver *s = sv_new(LEVELS * STATIONS);
    int line[LEVELS][STATIONS];
    double drawn[LEVELS][STATIONS];
    bool held[LEVELS][STATIONS];
    refused = 0;
    for (int l = 0; l < LEVELS; l++) {
      for (int k = 0; k < STATIONS; k++) {
        line[l][k] = sv_var(s);
        drawn[l][k] = 0.004 * l + 0.002 * sin(1.7 * l + 0.9 * k);
        held[l][k] = false;
      }
    }
    for (int l = 0; l < LEVELS; l++) {
      for (int k = 0; k < STATIONS; k++) {
        if (!held[l][k]) {
          held[l][k] = true;
          int v = line[l][k];
          double one = 1;
          sv_add(s, 1, &v, &one, 0, 0, SV_WEAK);
        }
        int v = line[l][k];
        double one = 1;
        refused += sv_add(s, 1, &v, &one, 0, 1, SV_REQUIRED) != 0;
        if (l == 0) {
          refused += sv_add(s, 1, &v, &one, drawn[0][k] - gap, 1, SV_STRONG) != 0;
          continue;
        }
        bool odd = l % 2 == 1;
        for (int side = 0; side < 2; side++) {
          int j = odd == (side == 0) ? k : k - 1;
          if (j < 0 || j + 1 >= STATIONS) continue;
          int pair = side == 0 ? l - 1 : l, single = side == 0 ? l : l - 1;
          for (int q = 0; q < 2; q++) {
            if (!held[pair][j + q]) {
              held[pair][j + q] = true;
              int hv = line[pair][j + q];
              sv_add(s, 1, &hv, &one, 0, 0, SV_WEAK);
            }
          }
          int vars[3] = {line[single][k], line[pair][j], line[pair][j + 1]};
          double sign = side == 0 ? 1 : -1;
          double coefs[3] = {sign, -0.5 * sign, -0.5 * sign};
          double constant = sign * (drawn[single][k] - 0.5 * (drawn[pair][j] + drawn[pair][j + 1])) - gap;
          refused += sv_add(s, 3, vars, coefs, constant, 1, SV_STRONG) != 0;
        }
      }
    }
    sv_update(s);
    check = 0;
    for (int l = 0; l < LEVELS; l++) {
      for (int k = 0; k < STATIONS; k++) check += sv_value(s, line[l][k]);
    }
    sv_free(s);
    times[n] = now_us() - t0;
    spent += times[n];
    n++;
  }
  printf("{\"engine\":\"%s\",\"scenario\":\"wall\",\"dir\":\"ltr\",\"measure\":\"wall\",\"n\":%d,\"p50_us\":%.3f,\"min_us\":%.3f,\"sum\":%.6f,\"refused\":%d}\n", ENGINE, n, rank(times, n, 0.5), rank(times, n, 0.0), check, refused);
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
    else if (strcmp(argv[i], "--wall") == 0) {
      wall_measure();
      return 0;
    } else if (count < 4) positional[count++] = argv[i];
    else count++;
  }
  if (count < 3 || count > 4) {
    fprintf(stderr, "usage: %s-bench <scenarios> <scenario> ltr|rtl [frames dir] [--cost <us>] [--memo | --line-memo] [--trace <file>] | --wall\n", ENGINE);
    return 2;
  }
  bool rtl = strcmp(positional[2], "rtl") == 0;
  const char *dir = rtl ? "rtl" : "ltr";
  Scenario sc;
  load(&sc, positional[0], positional[1]);
  open_measure(&sc, rtl, dir, count == 4 ? positional[3] : NULL, trace_path);
  if (sc.mode == MODE_ROWS) {
    rows_measure(&sc, rtl, dir);
    change_measure(&sc, rtl, dir);
  }
  if (sc.mode == MODE_RECORD && sc.nrels > 0) warm_measure(&sc, rtl, dir);
  return 0;
}
