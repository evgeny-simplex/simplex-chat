#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include <yoga/Yoga.h>
#include <yoga/event/event.h>

#include "solver.h"

#ifndef ENGINE
#define ENGINE "f3"
#endif

namespace {

constexpr float kCharWidth = 8.0f;
constexpr float kLineHeight = 20.0f;
constexpr float kBaseline = 15.0f;
constexpr int kExtraWord = 5;
constexpr double kFar = 10000000.0;
constexpr int kParent = -2;

enum Prop { P_W, P_H, P_MINW, P_MAXW, P_MINH, P_MAXH, P_X, P_Y, P_R, P_B, P_CX, P_CY, P_BL };
enum Var { V_L, V_T, V_R, V_B, V_W, V_H, V_CX, V_CY, V_FREE };
enum class Mode { Undefined, Exactly, AtMost };

struct Metrics {
  float width = 0, height = 0, firstBaseline = 0, lastBaseline = 0, lastLineEnd = 0, longestLine = 0;
  int lines = 0;
  bool rtl = false;
};

struct Span {
  float low, high;
  bool unwrapped;
  int count;
  float visible;
  bool truncated;
};

struct Memo {
  Mode mode;
  float width;
  Metrics result;
};

struct Text {
  int id = 0;
  std::vector<std::vector<int>> paragraphs;
  int maxLines = 0, reserve = 0;
  bool extra = false, rtl = false;
  std::vector<Memo> memo;
  std::vector<Span> spans;

  void forget() {
    memo.clear();
    spans.clear();
  }
};

struct Len {
  enum { Auto, Points, Percent } unit = Auto;
  float value = 0, offset = 0;
};

struct Term {
  int node = 0;
  int prop = P_W;
  float factor = 1;
};

struct Ref {
  int target = 0;
  int prop = P_W;
  std::vector<Term> terms;
  float offset = 0;
};

struct STerm {
  int node = -1;
  int var = V_L;
  int free = 0;
  double coef = 1;
};

struct Rel {
  int container = 0;
  std::vector<STerm> terms;
  double constant = 0;
  int op = 0;
  double strength = SV_REQUIRED;
};

enum class CondKind { None, Size, Env, Mark };
enum class Op { Lt, Le, Eq, Ge, Gt };

struct Cond {
  CondKind kind = CondKind::None;
  int left = 0, right = 2;
  Op op = Op::Eq;
  int subject = 0;
  float factor = 1, value = 0;
  bool negate = false;
};

struct Spec {
  int parent = -1;
  bool text = false;
  std::map<std::string, std::string> props;
  std::vector<int> children;
};

enum ModeKind { MODE_ROWS, MODE_WHOLE, MODE_RECORD };

struct Scenario {
  std::string name;
  float width = NAN, height = NAN;
  int mode = MODE_WHOLE;
  std::vector<Spec> nodes;
  std::vector<std::pair<int, std::string>> rels;
  float safeBottom = 0;
  bool minZero = false;
};

uint64_t gCalls = 0;
uint64_t gMeasured = 0;
uint64_t gComputed = 0;
double gCostUs = 0;
double gSolverUs = 0;
bool gMemo = false;
bool gLineMemo = false;

double nowUs() {
  return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

void spend(double us) {
  if (us <= 0) return;
  double end = nowUs() + us;
  while (nowUs() < end) {
  }
}

[[noreturn]] void fail(const std::string& message) {
  std::fprintf(stderr, "%s\n", message.c_str());
  std::exit(2);
}

std::vector<std::string> split(const std::string& s, char sep) {
  std::vector<std::string> out;
  std::string cur;
  for (char c : s) {
    if (c == sep) {
      out.push_back(cur);
      cur.clear();
    } else {
      cur.push_back(c);
    }
  }
  out.push_back(cur);
  return out;
}

Scenario load(const std::string& path, const std::string& name) {
  std::ifstream in(path);
  if (!in) fail("cannot read " + path);
  Scenario sc;
  bool found = false;
  std::string line;
  while (std::getline(in, line)) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (line.empty()) continue;
    auto fields = split(line, ' ');
    if (fields[0] == "scenario") {
      if (found) break;
      if (fields[1] == name) {
        found = true;
        sc.name = name;
        sc.width = fields[2] == "max" ? NAN : std::stof(fields[2]);
        sc.height = fields.size() > 5 && fields[5] != "max" ? std::stof(fields[5]) : NAN;
        sc.mode = fields[3] == "rows" ? MODE_ROWS : fields[3] == "record" ? MODE_RECORD : MODE_WHOLE;
        sc.minZero = fields.size() > 4 && fields[4] == "zero";
      }
      continue;
    }
    if (!found || fields[0] == "expect" || fields[0] == "expect-rtl" || fields[0][0] == '#') continue;
    if (fields[0] == "env") {
      if (fields.size() == 3 && fields[1] == "sb") sc.safeBottom = std::stof(fields[2]);
      continue;
    }
    if (fields[0] == "rel") {
      size_t space = line.find(' ', 4);
      sc.rels.emplace_back(std::stoi(fields[1]), line.substr(space + 1));
      continue;
    }
    Spec spec;
    spec.parent = std::stoi(fields[0]);
    spec.text = fields[1] == "text";
    for (size_t i = 2; i < fields.size(); i++) {
      auto eq = fields[i].find('=');
      spec.props[fields[i].substr(0, eq)] = fields[i].substr(eq + 1);
    }
    int index = static_cast<int>(sc.nodes.size());
    if (spec.parent >= 0) sc.nodes[spec.parent].children.push_back(index);
    sc.nodes.push_back(spec);
  }
  if (!found) fail("no scenario " + name);
  return sc;
}

Text parseText(const Spec& spec) {
  Text t;
  for (const auto& p : split(spec.props.at("t"), '/')) {
    std::vector<int> words;
    if (!p.empty()) {
      for (const auto& w : split(p, '.')) words.push_back(std::stoi(w));
    }
    t.paragraphs.push_back(words);
  }
  auto get = [&](const char* key) { return spec.props.find(key); };
  if (get("lines") != spec.props.end()) t.maxLines = std::stoi(get("lines")->second);
  if (get("res") != spec.props.end()) t.reserve = std::stoi(get("res")->second);
  if (get("tdir") != spec.props.end()) t.rtl = get("tdir")->second == "rtl";
  return t;
}

struct Lines {
  int count;
  float longest, visible, last;
  bool truncated, wrapped;
};

template <typename F>
void eachWord(const Text& t, size_t paragraph, F f) {
  for (int w : t.paragraphs[paragraph]) f(w);
  if (paragraph + 1 == t.paragraphs.size()) {
    if (t.extra) f(kExtraWord);
    if (t.reserve > 0) f(t.reserve);
  }
}

Lines lay(const Text& t, bool bounded, float maxWidth, float scale) {
  int count = 0;
  float longest = 0, last = 0, cw = kCharWidth * scale;
  auto emit = [&](int chars) {
    count++;
    if (t.maxLines == 0 || count <= t.maxLines) {
      longest = std::max(longest, chars * cw);
      last = chars * cw;
    }
  };
  for (size_t p = 0; p < t.paragraphs.size(); p++) {
    int cur = -1;
    eachWord(t, p, [&](int w) {
      if (cur < 0) {
        cur = w;
      } else if (!bounded || (cur + 1 + w) * cw <= maxWidth + 0.01f) {
        cur += 1 + w;
      } else {
        emit(cur);
        cur = w;
      }
    });
    emit(cur < 0 ? 0 : cur);
  }
  Lines l{count, longest, longest, last, t.maxLines > 0 && count > t.maxLines, count > static_cast<int>(t.paragraphs.size())};
  if (l.truncated) {
    l.count = t.maxLines;
    if (bounded) {
      l.longest = maxWidth;
      l.last = std::min(l.last, maxWidth);
    }
  }
  return l;
}

Metrics metricsOf(const Text& t, float width, int lines, float longest, float last, float scale) {
  Metrics m;
  m.width = width;
  m.height = lines * kLineHeight * scale;
  m.firstBaseline = kBaseline * scale;
  m.lastBaseline = kBaseline * scale + kLineHeight * scale * static_cast<float>(lines > 0 ? lines - 1 : 0);
  m.lastLineEnd = last;
  m.longestLine = longest;
  m.lines = lines;
  m.rtl = t.rtl;
  return m;
}

Metrics lineBox(const Text& t, Mode mode, float width, float scale) {
  Lines l = lay(t, mode != Mode::Undefined, width, scale);
  float w = mode == Mode::Undefined ? l.longest : mode == Mode::Exactly ? width : std::min(l.longest, width);
  return metricsOf(t, w, l.count, l.visible, l.last, scale);
}

Metrics fromSpan(const Text& t, const Span& s, Mode mode, float width) {
  float w = mode == Mode::Undefined ? s.visible : mode == Mode::Exactly ? width : s.truncated ? width : std::min(s.visible, width);
  return metricsOf(t, w, s.count, s.visible, 0, 1);
}

Metrics measureByLines(Text& t, Mode mode, float width) {
  for (const Span& s : t.spans) {
    bool serves = mode == Mode::Undefined ? (std::isinf(s.high) || s.unwrapped) : (s.low <= width + 0.01f && width <= s.high);
    if (serves) return fromSpan(t, s, mode, width);
  }
  gMeasured++;
  spend(gCostUs);
  bool bounded = mode != Mode::Undefined;
  Lines l = lay(t, bounded, width, 1);
  Span s{l.visible, bounded ? width : INFINITY, !l.wrapped, l.count, l.visible, l.truncated};
  t.spans.push_back(s);
  return fromSpan(t, s, mode, width);
}

Metrics measure(Text& t, Mode mode, float width, float scale) {
  gCalls++;
  if (scale == 1 && gLineMemo) return measureByLines(t, mode, width);
  if (scale == 1 && gMemo) {
    for (const Memo& m : t.memo) {
      if (m.mode == mode && (mode == Mode::Undefined || m.width == width)) return m.result;
    }
  }
  gMeasured++;
  spend(gCostUs);
  Metrics result = lineBox(t, mode, width, scale);
  if (scale == 1 && gMemo) t.memo.push_back({mode, width, result});
  return result;
}

std::array<float, 4> rangeOf(const Text& t, float width, float scale, int from, int to) {
  float cw = kCharWidth * scale, lh = kLineHeight * scale;
  bool bounded = std::isfinite(width);
  int line = 0, index = 0, start = 0, end = 0, startLine = 0;
  for (size_t p = 0; p < t.paragraphs.size(); p++) {
    int cur = -1;
    eachWord(t, p, [&](int w) {
      int at;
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
        startLine = line;
      }
      if (index == to) end = at + w;
      index++;
    });
    line++;
  }
  return {start * cw, startLine * lh, (end - start) * cw, lh};
}

const std::string* prop(const Spec& spec, const char* key) {
  auto it = spec.props.find(key);
  return it == spec.props.end() ? nullptr : &it->second;
}

float number(const Spec& spec, const char* key, float fallback) {
  const std::string* v = prop(spec, key);
  return v == nullptr ? fallback : std::stof(*v);
}

Len length(const std::string& v) {
  Len l;
  if (v == "auto") return l;
  size_t used = 0;
  l.value = std::stof(v, &used);
  if (used < v.size() && v[used] == '%') {
    l.unit = Len::Percent;
    if (used + 1 < v.size()) l.offset = std::stof(v.substr(used + 1));
  } else {
    l.unit = Len::Points;
  }
  return l;
}

YGAlign align(const std::string& v) {
  if (v == "start") return YGAlignFlexStart;
  if (v == "center") return YGAlignCenter;
  if (v == "end") return YGAlignFlexEnd;
  if (v == "stretch") return YGAlignStretch;
  return YGAlignAuto;
}

YGJustify justify(const std::string& v) {
  if (v == "center") return YGJustifyCenter;
  if (v == "end") return YGJustifyFlexEnd;
  if (v == "between") return YGJustifySpaceBetween;
  return YGJustifyFlexStart;
}

template <typename F>
void edges(const Spec& spec, const char* key, F set) {
  const std::string* v = prop(spec, key);
  if (v == nullptr) return;
  auto parts = split(*v, ',');
  if (parts.size() == 1) parts = {parts[0], parts[0], parts[0], parts[0]};
  const YGEdge order[] = {YGEdgeTop, YGEdgeEnd, YGEdgeBottom, YGEdgeStart};
  for (size_t i = 0; i < 4; i++) {
    if (parts[i] != "auto") set(order[i], std::stof(parts[i]));
  }
}

std::array<float, 4> edgeValues(const Spec& spec, const char* key) {
  std::array<float, 4> out{0, 0, 0, 0};
  edges(spec, key, [&](YGEdge e, float v) {
    int index = e == YGEdgeStart ? 0 : e == YGEdgeTop ? 1 : e == YGEdgeEnd ? 2 : 3;
    out[static_cast<size_t>(index)] = v;
  });
  return out;
}

int propNamed(const std::string& v) {
  static const char* const names[] = {"w", "h", "minw", "maxw", "minh", "maxh", "x", "y", "r", "b", "cx", "cy", "bl"};
  for (int k = 0; k < 13; k++) {
    if (v == names[k]) return k;
  }
  fail("bad property name " + v);
}

int varNamed(const std::string& v) {
  static const char* const names[] = {"l", "t", "r", "b", "w", "h", "cx", "cy"};
  for (int k = 0; k < 8; k++) {
    if (v == names[k]) return k;
  }
  fail("bad variable name " + v);
}

bool hasLetter(const std::string& v) {
  return std::any_of(v.begin(), v.end(), [](char c) { return (c >= 'a' && c <= 'z') || c == '$'; });
}

void splitTerm(std::string term, float& coef, std::string& operand) {
  float sign = 1;
  if (!term.empty() && term[0] == '-') {
    sign = -1;
    term = term.substr(1);
  }
  size_t star = term.find('*');
  if (star != std::string::npos) {
    coef = sign * std::stof(term.substr(0, star));
    operand = term.substr(star + 1);
  } else if (hasLetter(term)) {
    coef = sign;
    operand = term;
  } else {
    coef = sign * std::stof(term);
    operand.clear();
  }
}

std::vector<Ref> parseRefs(int target, const std::string& all) {
  std::vector<Ref> out;
  for (const auto& one : split(all, ';')) {
    size_t colon = one.find(':');
    if (colon == std::string::npos) fail("bad reference " + one);
    Ref r;
    r.target = target;
    r.prop = propNamed(one.substr(0, colon));
    for (const auto& term : split(one.substr(colon + 1), '+')) {
      float coef;
      std::string operand;
      splitTerm(term, coef, operand);
      if (operand.empty()) {
        r.offset += coef;
        continue;
      }
      size_t dot = operand.find('.');
      if (dot == std::string::npos) fail("bad operand " + operand);
      Term t;
      t.node = operand[0] == 'p' ? kParent : std::stoi(operand.substr(0, dot));
      t.prop = propNamed(operand.substr(dot + 1));
      t.factor = coef;
      r.terms.push_back(t);
    }
    out.push_back(r);
  }
  return out;
}

Op opAt(const std::string& v, size_t& width) {
  width = 2;
  if (v.compare(0, 2, "<=") == 0) return Op::Le;
  if (v.compare(0, 2, ">=") == 0) return Op::Ge;
  width = 1;
  if (v[0] == '<') return Op::Lt;
  if (v[0] == '>') return Op::Gt;
  return Op::Eq;
}

int sideOperand(const std::string& v, float& value, float& factor) {
  factor = 1;
  value = 0;
  if (v.compare(0, 2, "aw") == 0 || v.compare(0, 2, "ah") == 0) {
    if (v.size() > 3 && v[2] == '*') factor = std::stof(v.substr(3));
    return v[1] == 'w' ? 0 : 1;
  }
  value = std::stof(v);
  return 2;
}

Cond condition(const std::string& v) {
  Cond c;
  if (v.compare(0, 5, "mark:") == 0 || v.compare(0, 6, "!mark:") == 0) {
    c.kind = CondKind::Mark;
    c.negate = v[0] == '!';
    c.subject = std::stoi(v.substr(v.find(':') + 1));
    return c;
  }
  size_t o = v.find_first_of("<>=");
  if (o == std::string::npos) fail("bad condition " + v);
  size_t width;
  c.op = opAt(v.substr(o), width);
  float unused, unusedFactor;
  if (v.compare(0, 2, "sb") == 0) {
    c.kind = CondKind::Env;
  } else {
    c.kind = CondKind::Size;
    c.left = sideOperand(v.substr(0, o), unused, unusedFactor);
  }
  c.right = sideOperand(v.substr(o + width), c.value, c.factor);
  return c;
}

bool compare(float left, Op op, float right) {
  switch (op) {
    case Op::Lt:
      return left < right;
    case Op::Le:
      return left <= right;
    case Op::Eq:
      return left == right;
    case Op::Ge:
      return left >= right;
    default:
      return left > right;
  }
}

double strengthNamed(const std::string& v) {
  if (v == "required") return SV_REQUIRED;
  if (v == "strong") return SV_STRONG;
  if (v == "medium") return SV_MEDIUM;
  return SV_WEAK;
}

struct Frame {
  float x = 0, y = 0, w = 0, h = 0;
  bool hidden = false;
};

class Engine;

struct NodeCtx {
  Engine* engine;
  int node;
};

struct Island {
  int node = 0;
  bool solve = false;
  std::vector<int> children;
  sv_solver* sv = nullptr;
  int cw = 0, ch = 0, minw = 0, maxw = 0, minh = 0, maxh = 0, free0 = 0;
  std::vector<std::string> freeNames;
  std::vector<std::array<float, 4>> solved;
  int chosen = -1;

  ~Island() {
    sv_free(sv);
  }
};

YGSize measureText(YGNodeConstRef node, float width, YGMeasureMode wm, float height, YGMeasureMode hm);
YGSize measureIsland(YGNodeConstRef node, float width, YGMeasureMode wm, float height, YGMeasureMode hm);

YGSize measureRatio(YGNodeConstRef node, float width, YGMeasureMode wm, float height, YGMeasureMode hm) {
  float r = YGNodeStyleGetAspectRatio(node);
  if (wm == YGMeasureModeExactly && hm == YGMeasureModeExactly) return {width, height};
  if (wm == YGMeasureModeExactly) return {width, width / r};
  if (hm == YGMeasureModeExactly) return {height * r, height};
  float most = std::min(wm == YGMeasureModeUndefined ? INFINITY : width, hm == YGMeasureModeUndefined ? INFINITY : height * r);
  if (!std::isfinite(most)) return {0, 0};
  return {most, most / r};
}

class Engine {
 public:
  Engine(Scenario& sc, std::vector<Text>& texts, YGConfigRef config, const std::vector<int>& rows, bool full)
      : sc_(sc), texts_(texts), config_(config), full_(full) {
    size_t n = sc.nodes.size();
    yg_.assign(n, nullptr);
    wrap_.assign(n, nullptr);
    ctx_.resize(n);
    included_.assign(n, false);
    detached_.assign(n, false);
    hidden_.assign(n, false);
    island_.assign(n, nullptr);
    metrics_.resize(n);
    after_.assign(n, false);
    trailY_.assign(n, 0);
    trailer_.assign(n, -1);
    trailerSize_.assign(n, {0, 0});
    frames_.resize(n);
    origin_.assign(n, {0, 0});
    for (size_t i = 0; i < n; i++) ctx_[i] = {this, static_cast<int>(i)};
    root_ = node(0);
    if (island_[0] == nullptr) {
      for (int r : rows) attach(r, root_);
    }
    if (full) {
      for (size_t i = 0; i < n; i++) {
        const std::string* v = prop(sc.nodes[i], "ref");
        if (v != nullptr) {
          for (auto& r : parseRefs(static_cast<int>(i), *v)) refs_.push_back(r);
        }
        for (const char* key : {"w", "h", "minw", "maxw", "minh", "maxh"}) {
          const std::string* lv = prop(sc.nodes[i], key);
          if (lv == nullptr) continue;
          Len l = length(*lv);
          if (l.unit != Len::Percent || l.offset == 0) continue;
          Ref r;
          r.target = static_cast<int>(i);
          r.prop = propNamed(key);
          r.terms.push_back({kParent, key[0] == 'h' || std::strcmp(key, "minh") == 0 || std::strcmp(key, "maxh") == 0 ? P_H : P_W, l.value / 100.0f});
          r.offset = l.offset;
          refs_.insert(refs_.begin(), r);
        }
      }
      parseRelations();
    }
  }

  ~Engine() {
    for (size_t i = 0; i < yg_.size(); i++) {
      if (wrap_[i] != nullptr) {
        YGNodeFreeRecursive(wrap_[i]);
      } else if (yg_[i] != nullptr && (i == 0 || detached_[i])) {
        YGNodeFreeRecursive(yg_[i]);
      }
    }
  }

  void layout(bool rtl) {
    rtl_ = rtl;
    dir_ = rtl ? YGDirectionRTL : YGDirectionLTR;
    decide();
    applyRefs();
    sizeTrailers();
    YGNodeCalculateLayout(root_, sc_.width, sc_.height, dir_);
    settleIslands(0);
    std::fill(frames_.begin(), frames_.end(), Frame{});
    compose(0, 0, 0, false);
    placeTrailers();
    placeByRefs();
    placeAnchored();
  }

  YGSize textSize(int i, float width, YGMeasureMode wm, float height, YGMeasureMode hm) {
    Text& t = texts_[static_cast<size_t>(i)];
    const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
    Mode mode = wm == YGMeasureModeExactly ? Mode::Exactly : wm == YGMeasureModeAtMost ? Mode::AtMost : Mode::Undefined;
    float scale = 1, fit = number(spec, "fit", 0);
    if (fit > 0 && mode != Mode::Undefined) {
      Metrics whole = measure(t, Mode::Undefined, 0, 1);
      if (whole.width > width + 0.01f) {
        int steps = static_cast<int>(std::ceil((1 - width / whole.width) / 0.05f - 0.0001f));
        scale = std::max(fit, static_cast<float>(20 - steps) / 20.0f);
      }
    }
    Metrics m = measure(t, mode, width, scale);
    metrics_[static_cast<size_t>(i)] = m;
    scale_[i] = scale;
    const std::string* tw = prop(spec, "tw");
    float w = tw != nullptr && *tw == "longest" ? std::min(m.longestLine, m.width) : m.width, h = m.height;
    int r = trailer_[static_cast<size_t>(i)];
    if (r >= 0) {
      float rw = trailerSize_[static_cast<size_t>(r)][0], rh = trailerSize_[static_cast<size_t>(r)][1];
      float gap = number(spec, "tgap", 0);
      const std::string* rule = prop(spec, "trule");
      bool allowed = rule != nullptr && *rule == "rtl" ? !m.rtl : m.rtl == rtl_;
      float avail = mode == Mode::Undefined ? INFINITY : width;
      bool after = allowed && m.lastLineEnd + gap + rw <= avail + 0.01f;
      after_[static_cast<size_t>(i)] = after;
      if (after) {
        w = std::max(w, m.lastLineEnd + gap + rw);
        trailY_[static_cast<size_t>(i)] = m.lastBaseline - kBaseline;
      } else {
        w = std::max(w, rw);
        h = m.height + rh;
        trailY_[static_cast<size_t>(i)] = m.height;
      }
    }
    return {w, hm == YGMeasureModeExactly ? height : h};
  }

  YGSize islandSize(Island& is, float width, YGMeasureMode wm, float height, YGMeasureMode hm) {
    return is.solve ? solveSize(is, width, wm, height, hm) : altSize(is, width, wm, height, hm);
  }

  void eachFrame(std::vector<Frame>& out) const {
    out = frames_;
  }

  YGNodeRef nodeRef(int i) const {
    return yg_[static_cast<size_t>(i)];
  }

 private:
  YGNodeRef node(int i) {
    const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
    YGNodeRef n = YGNodeNewWithConfig(config_);
    applyStyle(n, spec, i == 0 && sc_.mode == MODE_RECORD);
    yg_[static_cast<size_t>(i)] = n;
    included_[static_cast<size_t>(i)] = true;
    bool alt = prop(spec, "alt") != nullptr, solve = prop(spec, "solve") != nullptr;
    if (spec.text) {
      YGNodeSetContext(n, &ctx_[static_cast<size_t>(i)]);
      YGNodeSetMeasureFunc(n, measureText);
      const std::string* tr = prop(spec, "trail");
      if (tr != nullptr) trailer_[static_cast<size_t>(i)] = std::stoi(*tr);
    } else if (alt || solve) {
      auto is = std::make_unique<Island>();
      is->node = i;
      is->solve = solve;
      for (int c : spec.children) {
        is->children.push_back(c);
        detached_[static_cast<size_t>(c)] = true;
        attachDetached(c);
        YGNodeRef wrapper = YGNodeNewWithConfig(config_);
        YGNodeStyleSetFlexDirection(wrapper, YGFlexDirectionColumn);
        YGNodeStyleSetAlignItems(wrapper, YGAlignStretch);
        YGNodeInsertChild(wrapper, yg_[static_cast<size_t>(c)], 0);
        wrap_[static_cast<size_t>(c)] = wrapper;
      }
      island_[static_cast<size_t>(i)] = is.get();
      YGNodeSetContext(n, is.get());
      YGNodeSetMeasureFunc(n, measureIsland);
      YGNodeSetNodeType(n, YGNodeTypeDefault);
      islands_.push_back(std::move(is));
    } else if (ratioLeaf(spec)) {
      YGNodeSetMeasureFunc(n, measureRatio);
      YGNodeSetNodeType(n, YGNodeTypeDefault);
    }
    scale_[i] = 1;
    return n;
  }

  static bool ratioLeaf(const Spec& spec) {
    return spec.children.empty() && prop(spec, "ar") != nullptr && prop(spec, "w") == nullptr && prop(spec, "h") == nullptr;
  }

  void attachDetached(int i) {
    YGNodeRef n = node(i);
    const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
    if (spec.text || island_[static_cast<size_t>(i)] != nullptr) return;
    for (int c : spec.children) attach(c, n);
  }

  void attach(int i, YGNodeRef parent) {
    const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
    if (prop(spec, "anchor") != nullptr) {
      detached_[static_cast<size_t>(i)] = true;
      attachDetached(i);
      anchored_.push_back(i);
      return;
    }
    YGNodeRef n = node(i);
    YGNodeInsertChild(parent, n, YGNodeGetChildCount(parent));
    if (spec.text || island_[static_cast<size_t>(i)] != nullptr) return;
    for (int c : spec.children) attach(c, n);
  }

  void applyStyle(YGNodeRef node, const Spec& spec, bool root) {
    (void)root;
    const std::string* dir = prop(spec, "dir");
    YGNodeStyleSetFlexDirection(node, dir != nullptr && *dir == "row" ? YGFlexDirectionRow : YGFlexDirectionColumn);
    YGNodeStyleSetFlexGrow(node, number(spec, "grow", 0));
    YGNodeStyleSetFlexShrink(node, number(spec, "shrink", 0));
    const std::string* basis = prop(spec, "basis");
    if (basis == nullptr || *basis == "auto" || *basis == "fit") {
      YGNodeStyleSetFlexBasisAuto(node);
    } else {
      YGNodeStyleSetFlexBasis(node, std::stof(*basis));
    }
#ifdef LB_ERRATA_NONE
    if (sc_.minZero) {
      YGNodeStyleSetMinWidth(node, 0);
      YGNodeStyleSetMinHeight(node, 0);
    }
#endif
    setLength(node, spec, "w", YGNodeStyleSetWidth, YGNodeStyleSetWidthPercent);
    setLength(node, spec, "h", YGNodeStyleSetHeight, YGNodeStyleSetHeightPercent);
    setLength(node, spec, "minw", YGNodeStyleSetMinWidth, YGNodeStyleSetMinWidthPercent);
    setLength(node, spec, "minh", YGNodeStyleSetMinHeight, YGNodeStyleSetMinHeightPercent);
    setLength(node, spec, "maxw", YGNodeStyleSetMaxWidth, YGNodeStyleSetMaxWidthPercent);
    setLength(node, spec, "maxh", YGNodeStyleSetMaxHeight, YGNodeStyleSetMaxHeightPercent);
    const std::string* ai = prop(spec, "ai");
    YGNodeStyleSetAlignItems(node, ai == nullptr ? YGAlignStretch : align(*ai));
    if (const std::string* v = prop(spec, "as")) YGNodeStyleSetAlignSelf(node, align(*v));
    const std::string* jc = prop(spec, "jc");
    YGNodeStyleSetJustifyContent(node, jc == nullptr ? YGJustifyFlexStart : justify(*jc));
    edges(spec, "m", [&](YGEdge e, float v) { YGNodeStyleSetMargin(node, e, v); });
    edges(spec, "p", [&](YGEdge e, float v) { YGNodeStyleSetPadding(node, e, v); });
    if (const std::string* v = prop(spec, "gap")) YGNodeStyleSetGap(node, YGGutterAll, std::stof(*v));
    if (const std::string* v = prop(spec, "ar")) {
      float ratio = std::stof(*v), cap = number(spec, "armax", 0);
      YGNodeStyleSetAspectRatio(node, cap > 0 ? std::max(ratio, 1 / cap) : ratio);
    }
    if (prop(spec, "wrap") != nullptr) YGNodeStyleSetFlexWrap(node, YGWrapWrap);
    const std::string* pos = prop(spec, "pos");
    if (pos != nullptr && *pos == "abs") {
      YGNodeStyleSetPositionType(node, YGPositionTypeAbsolute);
      edges(spec, "ins", [&](YGEdge e, float v) { YGNodeStyleSetPosition(node, e, v); });
    } else {
      YGNodeStyleSetPositionType(node, YGPositionTypeRelative);
    }
    if (const std::string* g = prop(spec, "grid")) {
      auto tracks = split(*g, ',');
      YGNodeStyleSetDisplay(node, YGDisplayGrid);
      YGNodeStyleSetJustifyItems(node, YGJustifyStretch);
      YGNodeStyleSetGridTemplateColumnsCount(node, tracks.size());
      for (size_t k = 0; k < tracks.size(); k++) {
        const std::string& track = tracks[k];
        if (track == "max") {
          YGNodeStyleSetGridTemplateColumn(node, k, YGGridTrackTypeMaxContent, 0);
        } else if (track.size() > 2 && track.compare(track.size() - 2, 2, "fr") == 0) {
          YGNodeStyleSetGridTemplateColumn(node, k, YGGridTrackTypeFr, std::stof(track.substr(0, track.size() - 2)));
        } else {
          YGNodeStyleSetGridTemplateColumn(node, k, YGGridTrackTypePoints, std::stof(track));
        }
      }
    }
    if (const std::string* c = prop(spec, "cell")) {
      auto parts = split(*c, '.');
      int row = std::stoi(parts[0]), column = std::stoi(parts[1]);
      YGNodeStyleSetGridRowStart(node, row + 1);
      YGNodeStyleSetGridRowEnd(node, row + 2);
      YGNodeStyleSetGridColumnStart(node, column + 1);
      YGNodeStyleSetGridColumnEnd(node, column + 2);
    }
  }

  template <typename P, typename Q>
  static void setLength(YGNodeRef node, const Spec& spec, const char* key, P points, Q percent) {
    const std::string* v = prop(spec, key);
    if (v == nullptr || *v == "auto") return;
    Len l = length(*v);
    if (l.unit == Len::Percent && l.offset == 0) {
      percent(node, l.value);
    } else if (l.unit == Len::Points) {
      points(node, l.value);
    }
  }

  std::array<float, 2> estimate(int i) const {
    const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
    std::array<float, 2> outer;
    if (spec.parent < 0) {
      outer = {sc_.width, sc_.height};
    } else {
      auto p = estimate(spec.parent);
      auto m = edgeValues(spec, "m");
      outer = {p[0] - m[0] - m[2], p[1] - m[1] - m[3]};
    }
    const char* keys[2] = {"w", "h"};
    for (int a = 0; a < 2; a++) {
      const std::string* v = prop(spec, keys[a]);
      if (v == nullptr || *v == "auto") continue;
      Len l = length(*v);
      if (l.unit == Len::Points) outer[static_cast<size_t>(a)] = l.value;
      if (l.unit == Len::Percent && spec.parent >= 0) {
        auto p = estimate(spec.parent);
        outer[static_cast<size_t>(a)] = l.value * p[static_cast<size_t>(a)] * 0.01f + l.offset;
      }
    }
    auto pad = edgeValues(spec, "p");
    return {outer[0] - pad[0] - pad[2], outer[1] - pad[1] - pad[3]};
  }

  bool marked(int i) const {
    for (; i >= 0;) {
      const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
      if (prop(spec, "mark") != nullptr) return true;
      i = spec.children.empty() ? -1 : spec.children[0];
    }
    return false;
  }

  void decide() {
    if (!full_) return;
    for (size_t i = 0; i < sc_.nodes.size(); i++) {
      const std::string* v = prop(sc_.nodes[i], "when");
      if (v == nullptr || yg_[i] == nullptr) continue;
      Cond c = condition(*v);
      bool holds;
      if (c.kind == CondKind::Mark) {
        holds = marked(c.subject) != c.negate;
      } else {
        auto avail = estimate(sc_.nodes[i].parent);
        float left = c.kind == CondKind::Env ? sc_.safeBottom : avail[static_cast<size_t>(c.left)];
        float right = c.right == 2 ? c.value : avail[static_cast<size_t>(c.right)] * c.factor;
        holds = compare(left, c.op, right);
      }
      hidden_[i] = !holds;
      YGNodeStyleSetDisplay(yg_[i], holds ? (prop(sc_.nodes[i], "grid") != nullptr ? YGDisplayGrid : YGDisplayFlex) : YGDisplayNone);
    }
  }

  YGNodeRef copy(int i) {
    const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
    YGNodeRef n = YGNodeNewWithConfig(config_);
    applyStyle(n, spec, false);
    YGNodeStyleSetPositionType(n, YGPositionTypeRelative);
    for (const Ref& r : refs_) {
      if (r.target == i && r.prop <= P_MAXH) setRef(n, r.prop, evaluateSize(r));
    }
    if (spec.text) {
      YGNodeSetContext(n, &ctx_[static_cast<size_t>(i)]);
      YGNodeSetMeasureFunc(n, measureText);
      return n;
    }
    if (ratioLeaf(spec)) {
      YGNodeSetMeasureFunc(n, measureRatio);
      YGNodeSetNodeType(n, YGNodeTypeDefault);
      return n;
    }
    for (int c : spec.children) YGNodeInsertChild(n, copy(c), YGNodeGetChildCount(n));
    return n;
  }

  std::array<float, 2> standalone(int i) {
    YGNodeRef n = copy(i);
    int parent = sc_.nodes[static_cast<size_t>(i)].parent;
    auto avail = estimate(parent >= 0 ? parent : 0);
    if (!std::isnan(YGNodeStyleGetMaxWidth(n).value) && YGNodeStyleGetMaxWidth(n).unit == YGUnitPoint) {
      avail[0] = std::min(avail[0], YGNodeStyleGetMaxWidth(n).value);
    }
    YGNodeStyleSetMaxWidth(n, avail[0]);
    YGNodeCalculateLayout(n, YGUndefined, YGUndefined, dir_);
    std::array<float, 2> size{YGNodeLayoutGetWidth(n), YGNodeLayoutGetHeight(n)};
    YGNodeFreeRecursive(n);
    return size;
  }

  float evaluateSize(const Ref& r) {
    float value = r.offset;
    for (const Term& t : r.terms) {
      if (t.node == kParent) {
        auto avail = estimate(sc_.nodes[static_cast<size_t>(r.target)].parent);
        value += t.factor * (t.prop == P_H ? avail[1] : avail[0]);
      } else {
        auto size = sourceSize(t.node);
        value += t.factor * (t.prop == P_H ? size[1] : size[0]);
      }
    }
    return value;
  }

  std::array<float, 2> sourceSize(int i) {
    auto it = sourceSizes_.find(i);
    if (it != sourceSizes_.end()) return it->second;
    auto size = standalone(i);
    sourceSizes_[i] = size;
    return size;
  }

  static void setRef(YGNodeRef n, int p, float v) {
    switch (p) {
      case P_W:
        YGNodeStyleSetWidth(n, v);
        break;
      case P_H:
        YGNodeStyleSetHeight(n, v);
        break;
      case P_MINW:
        YGNodeStyleSetMinWidth(n, v);
        break;
      case P_MAXW:
        YGNodeStyleSetMaxWidth(n, v);
        break;
      case P_MINH:
        YGNodeStyleSetMinHeight(n, v);
        break;
      default:
        YGNodeStyleSetMaxHeight(n, v);
        break;
    }
  }

  void applyRefs() {
    sourceSizes_.clear();
    for (const Ref& r : refs_) {
      if (r.prop > P_MAXH || yg_[static_cast<size_t>(r.target)] == nullptr) continue;
      setRef(yg_[static_cast<size_t>(r.target)], r.prop, evaluateSize(r));
    }
  }

  void sizeTrailers() {
    for (size_t i = 0; i < trailer_.size(); i++) {
      int r = trailer_[i];
      if (r >= 0) trailerSize_[static_cast<size_t>(r)] = standalone(r);
    }
  }

  void calc(int i, float width, float height) {
    YGNodeRef wrapper = wrap_[static_cast<size_t>(i)];
    YGNodeCalculateLayout(wrapper != nullptr ? wrapper : yg_[static_cast<size_t>(i)], width, height, dir_);
  }

  YGSize altSize(Island& is, float width, YGMeasureMode wm, float height, YGMeasureMode hm) {
    is.chosen = -1;
    int last = -1;
    for (int k : is.children) {
      if (!hidden_[static_cast<size_t>(k)]) last = k;
    }
    for (int k : is.children) {
      if (hidden_[static_cast<size_t>(k)]) continue;
      YGNodeRef r = yg_[static_cast<size_t>(k)];
      const std::string* mw = prop(sc_.nodes[static_cast<size_t>(k)], "maxw");
      YGNodeStyleSetMaxWidth(r, mw != nullptr && length(*mw).unit == Len::Points ? length(*mw).value : YGUndefined);
      calc(k, YGUndefined, YGUndefined);
      float ideal = YGNodeLayoutGetWidth(r);
      bool fits = wm == YGMeasureModeUndefined || ideal <= width + 0.01f;
      if (!fits && k != last) continue;
      if (!fits) {
        YGNodeStyleSetMaxWidth(r, width);
        calc(k, YGUndefined, YGUndefined);
      }
      is.chosen = k;
      break;
    }
    if (is.chosen < 0) return {0, 0};
    YGNodeRef r = yg_[static_cast<size_t>(is.chosen)];
    float w = wm == YGMeasureModeExactly ? width : YGNodeLayoutGetWidth(r);
    float h = hm == YGMeasureModeExactly ? height : YGNodeLayoutGetHeight(r);
    (void)height;
    return {w, h};
  }

  int childSlot(const Island& is, int node) const {
    for (size_t j = 0; j < is.children.size(); j++) {
      if (is.children[j] == node) return static_cast<int>(j);
    }
    return -1;
  }

  int expand(const Island& is, const STerm& t, int* vars, double* coefs) const {
    if (t.var == V_FREE) {
      vars[0] = is.free0 + t.free;
      coefs[0] = t.coef;
      return 1;
    }
    if (t.node == is.node) {
      if (t.var == V_L || t.var == V_T) return 0;
      bool wide = t.var == V_W || t.var == V_R || t.var == V_CX;
      vars[0] = wide ? is.cw : is.ch;
      coefs[0] = t.coef * (t.var == V_CX || t.var == V_CY ? 0.5 : 1);
      return 1;
    }
    int j = childSlot(is, t.node);
    if (j < 0) return -1;
    int l = 4 * j, top = l + 1, w = l + 2, h = l + 3;
    switch (t.var) {
      case V_L:
        vars[0] = l;
        coefs[0] = t.coef;
        return 1;
      case V_T:
        vars[0] = top;
        coefs[0] = t.coef;
        return 1;
      case V_W:
        vars[0] = w;
        coefs[0] = t.coef;
        return 1;
      case V_H:
        vars[0] = h;
        coefs[0] = t.coef;
        return 1;
      case V_R:
      case V_CX:
        vars[0] = l;
        vars[1] = w;
        coefs[0] = t.coef;
        coefs[1] = t.coef * (t.var == V_R ? 1 : 0.5);
        return 2;
      default:
        vars[0] = top;
        vars[1] = h;
        coefs[0] = t.coef;
        coefs[1] = t.coef * (t.var == V_B ? 1 : 0.5);
        return 2;
    }
  }

  void add(sv_solver* sv, std::vector<int> vars, std::vector<double> coefs, double constant, int op, double strength) {
    sv_add(sv, static_cast<int>(vars.size()), vars.data(), coefs.data(), constant, op, strength);
  }

  void parseRelations() {
    for (const auto& [container, line] : sc_.rels) {
      auto fields = split(line, ' ');
      if (fields.size() != 4) fail("bad relation " + line);
      Island* is = island_[static_cast<size_t>(container)];
      if (is == nullptr) fail("relation outside a constraint container");
      Rel rel;
      rel.container = container;
      rel.op = fields[1] == "<=" ? -1 : fields[1] == ">=" ? 1 : 0;
      rel.strength = strengthNamed(fields[3]);
      for (int side = 0; side < 2; side++) {
        double sign = side == 0 ? 1 : -1;
        for (const auto& term : split(fields[static_cast<size_t>(side * 2)], '+')) {
          float coef;
          std::string operand;
          splitTerm(term, coef, operand);
          if (operand.empty()) {
            rel.constant += sign * coef;
            continue;
          }
          STerm s;
          s.coef = sign * coef;
          if (operand[0] == '$') {
            s.var = V_FREE;
            std::string name = operand.substr(1);
            auto it = std::find(is->freeNames.begin(), is->freeNames.end(), name);
            s.free = static_cast<int>(it - is->freeNames.begin());
            if (it == is->freeNames.end()) is->freeNames.push_back(name);
          } else {
            size_t dot = operand.find('.');
            s.node = std::stoi(operand.substr(0, dot));
            s.var = varNamed(operand.substr(dot + 1));
          }
          rel.terms.push_back(s);
        }
      }
      rels_.push_back(rel);
    }
  }

  void buildSolve(Island& is) {
    int count = static_cast<int>(is.children.size()), frees = static_cast<int>(is.freeNames.size());
    is.sv = sv_new(4 * count + 6 + frees);
    sv_solver* sv = is.sv;
    for (int j = 0; j < 4 * count; j++) sv_var(sv);
    is.cw = sv_var(sv);
    is.ch = sv_var(sv);
    is.minw = sv_var(sv);
    is.maxw = sv_var(sv);
    is.minh = sv_var(sv);
    is.maxh = sv_var(sv);
    is.free0 = is.maxh + 1;
    for (int j = 0; j < frees; j++) sv_var(sv);
    for (int j = 0; j < count; j++) {
      int l = 4 * j, top = l + 1, w = l + 2, h = l + 3;
      add(sv, {l}, {1}, 0, 1, SV_REQUIRED);
      add(sv, {top}, {1}, 0, 1, SV_REQUIRED);
      add(sv, {l, w, is.cw}, {1, 1, -1}, 0, -1, SV_REQUIRED);
      add(sv, {top, h, is.ch}, {1, 1, -1}, 0, -1, SV_REQUIRED);
      add(sv, {l}, {1}, 0, 0, SV_WEAK);
      add(sv, {top}, {1}, 0, 0, SV_WEAK);
      const Spec& spec = sc_.nodes[static_cast<size_t>(is.children[static_cast<size_t>(j)])];
      const std::string* fw = prop(spec, "w");
      const std::string* fh = prop(spec, "h");
      sv_edit(sv, w, fw != nullptr && *fw != "auto" ? SV_STRONG : SV_NATURAL);
      sv_edit(sv, h, fh != nullptr && *fh != "auto" ? SV_STRONG : SV_NATURAL);
    }
    add(sv, {is.cw, is.maxw}, {1, -1}, 0, -1, SV_REQUIRED);
    add(sv, {is.ch, is.maxh}, {1, -1}, 0, -1, SV_REQUIRED);
    add(sv, {is.cw, is.minw}, {1, -1}, 0, 1, SV_REQUIRED);
    add(sv, {is.ch, is.minh}, {1, -1}, 0, 1, SV_REQUIRED);
    add(sv, {is.cw}, {1}, 0, 0, SV_WEAK);
    add(sv, {is.ch}, {1}, 0, 0, SV_WEAK);
    for (int j = 0; j < frees; j++) add(sv, {is.free0 + j}, {1}, 0, 0, SV_WEAK);
    sv_edit(sv, is.minw, SV_STRONG);
    sv_edit(sv, is.maxw, SV_STRONG);
    sv_edit(sv, is.minh, SV_STRONG);
    sv_edit(sv, is.maxh, SV_STRONG);
    for (const Rel& rel : rels_) {
      if (rel.container != is.node) continue;
      std::vector<int> vars;
      std::vector<double> coefs;
      bool valid = true;
      for (const STerm& t : rel.terms) {
        int v[2];
        double c[2];
        int added = expand(is, t, v, c);
        if (added < 0) valid = false;
        for (int k = 0; k < added; k++) {
          vars.push_back(v[k]);
          coefs.push_back(c[k]);
        }
      }
      if (!valid || sv_add(sv, static_cast<int>(vars.size()), vars.data(), coefs.data(), rel.constant, rel.op, rel.strength) != 0) refused_++;
    }
    is.solved.assign(static_cast<size_t>(count), {0, 0, 0, 0});
  }

  YGSize solveSize(Island& is, float width, YGMeasureMode wm, float height, YGMeasureMode hm) {
    double started = nowUs(), spent = 0;
    if (is.sv == nullptr) buildSolve(is);
    spent += nowUs() - started;
    sv_solver* sv = is.sv;
    size_t count = is.children.size();
    std::vector<float> natural(count);
    for (size_t j = 0; j < count; j++) {
      int k = is.children[j];
      calc(k, YGUndefined, YGUndefined);
      natural[j] = YGNodeLayoutGetWidth(yg_[static_cast<size_t>(k)]);
      started = nowUs();
      sv_suggest(sv, static_cast<int>(4 * j + 2), natural[j]);
      sv_suggest(sv, static_cast<int>(4 * j + 3), YGNodeLayoutGetHeight(yg_[static_cast<size_t>(k)]));
      spent += nowUs() - started;
    }
    started = nowUs();
    sv_suggest(sv, is.minw, wm == YGMeasureModeExactly ? width : 0);
    sv_suggest(sv, is.maxw, wm == YGMeasureModeUndefined ? kFar : width);
    sv_suggest(sv, is.minh, hm == YGMeasureModeExactly ? height : 0);
    sv_suggest(sv, is.maxh, hm == YGMeasureModeUndefined ? kFar : height);
    sv_update(sv);
    spent += nowUs() - started;
    bool changed = false;
    for (size_t j = 0; j < count; j++) {
      int k = is.children[j];
      float w = static_cast<float>(sv_value(sv, static_cast<int>(4 * j + 2)));
      if (std::fabs(w - natural[j]) < 0.01f) continue;
      calc(k, w, YGUndefined);
      started = nowUs();
      sv_suggest(sv, static_cast<int>(4 * j + 2), w);
      sv_suggest(sv, static_cast<int>(4 * j + 3), YGNodeLayoutGetHeight(yg_[static_cast<size_t>(k)]));
      spent += nowUs() - started;
      changed = true;
    }
    if (changed) {
      started = nowUs();
      sv_update(sv);
      spent += nowUs() - started;
    }
    gSolverUs += spent;
    solves_ += changed ? 2 : 1;
    for (size_t j = 0; j < count; j++) {
      for (size_t q = 0; q < 4; q++) is.solved[j][q] = static_cast<float>(sv_value(sv, static_cast<int>(4 * j + q)));
    }
    return {static_cast<float>(sv_value(sv, is.cw)), static_cast<float>(sv_value(sv, is.ch))};
  }

  void settleIslands(int i) {
    const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
    YGNodeRef n = yg_[static_cast<size_t>(i)];
    if (n == nullptr || hidden_[static_cast<size_t>(i)]) return;
    Island* is = island_[static_cast<size_t>(i)];
    if (is != nullptr) {
      islandSize(*is, YGNodeLayoutGetWidth(n), YGMeasureModeExactly, YGNodeLayoutGetHeight(n), YGMeasureModeExactly);
      for (int c : is->children) settleIslands(c);
      return;
    }
    for (int c : spec.children) settleIslands(c);
  }

  void compose(int i, float x, float y, bool hidden) {
    const Spec& spec = sc_.nodes[static_cast<size_t>(i)];
    YGNodeRef n = yg_[static_cast<size_t>(i)];
    if (n == nullptr) return;
    bool gone = hidden || hidden_[static_cast<size_t>(i)];
    Frame& f = frames_[static_cast<size_t>(i)];
    f.x = x;
    f.y = y;
    f.w = YGNodeLayoutGetWidth(n);
    f.h = YGNodeLayoutGetHeight(n);
    f.hidden = gone;
    Island* is = island_[static_cast<size_t>(i)];
    if (is != nullptr) {
      for (size_t j = 0; j < is->children.size(); j++) {
        int k = is->children[j];
        YGNodeRef c = yg_[static_cast<size_t>(k)];
        float cw = YGNodeLayoutGetWidth(c), ch = YGNodeLayoutGetHeight(c), cx = 0, cy = 0;
        if (is->solve) {
          cx = is->solved[j][0];
          cy = is->solved[j][1];
          cw = is->solved[j][2];
          ch = is->solved[j][3];
        }
        float left = rtl_ ? f.w - cx - cw : cx;
        compose(k, x + left, y + cy, gone || (!is->solve && k != is->chosen));
        frames_[static_cast<size_t>(k)].w = cw;
        frames_[static_cast<size_t>(k)].h = ch;
      }
      return;
    }
    if (spec.text) return;
    for (int c : spec.children) {
      if (detached_[static_cast<size_t>(c)] || yg_[static_cast<size_t>(c)] == nullptr) continue;
      YGNodeRef cn = yg_[static_cast<size_t>(c)];
      compose(c, x + YGNodeLayoutGetLeft(cn), y + YGNodeLayoutGetTop(cn), gone);
    }
  }

  void shift(int i, float dx, float dy) {
    frames_[static_cast<size_t>(i)].x += dx;
    frames_[static_cast<size_t>(i)].y += dy;
    for (int c : sc_.nodes[static_cast<size_t>(i)].children) shift(c, dx, dy);
  }

  void placeTrailers() {
    for (size_t i = 0; i < trailer_.size(); i++) {
      int r = trailer_[i];
      if (r < 0 || frames_[i].hidden) continue;
      const Frame& t = frames_[i];
      const Spec& spec = sc_.nodes[i];
      Frame& rf = frames_[static_cast<size_t>(r)];
      float gap = number(spec, "tgap", 0), tw = rf.w, start;
      const Metrics& m = metrics_[i];
      if (after_[i]) {
        start = m.rtl == rtl_ ? m.lastLineEnd + gap : t.w - m.lastLineEnd - gap - tw;
      } else {
        start = t.w - tw;
      }
      float x = rtl_ ? t.x + t.w - start - tw : t.x + start;
      shift(r, x - rf.x, t.y + trailY_[i] - rf.y);
    }
  }

  float placeTerm(const Term& t, int container) const {
    const Frame& c = frames_[static_cast<size_t>(container)];
    if (t.node == kParent) return t.prop == P_H ? c.h : c.w;
    const Frame& s = frames_[static_cast<size_t>(t.node)];
    float x = rtl_ ? c.x + c.w - s.x - s.w : s.x - c.x, y = s.y - c.y;
    switch (t.prop) {
      case P_H:
      case P_MINH:
      case P_MAXH:
        return s.h;
      case P_X:
        return x;
      case P_Y:
        return y;
      case P_R:
        return x + s.w;
      case P_B:
        return y + s.h;
      case P_CX:
        return x + s.w / 2;
      case P_CY:
        return y + s.h / 2;
      case P_BL:
        return y + metrics_[static_cast<size_t>(t.node)].lastBaseline;
      default:
        return s.w;
    }
  }

  void placeByRefs() {
    for (const Ref& r : refs_) {
      if (r.prop < P_X) continue;
      int container = sc_.nodes[static_cast<size_t>(r.target)].parent;
      Frame& f = frames_[static_cast<size_t>(r.target)];
      const Frame& c = frames_[static_cast<size_t>(container)];
      float value = r.offset;
      for (const Term& t : r.terms) value += t.factor * placeTerm(t, container);
      float startX = rtl_ ? c.x + c.w - f.x - f.w : f.x - c.x, y = f.y - c.y;
      switch (r.prop) {
        case P_X:
          startX = value;
          break;
        case P_R:
          startX = value - f.w;
          break;
        case P_CX:
          startX = value - f.w / 2;
          break;
        case P_Y:
          y = value;
          break;
        case P_B:
          y = value - f.h;
          break;
        case P_CY:
          y = value - f.h / 2;
          break;
        default:
          y = value - metrics_[static_cast<size_t>(r.target)].lastBaseline;
          break;
      }
      float x = rtl_ ? c.x + c.w - startX - f.w : c.x + startX;
      shift(r.target, x - f.x, c.y + y - f.y);
    }
  }

  void placeAnchored() {
    float width = frames_[0].w, height = frames_[0].h;
    for (int k : anchored_) {
      const Spec& spec = sc_.nodes[static_cast<size_t>(k)];
      int a = std::stoi(*prop(spec, "anchor"));
      Frame at = frames_[static_cast<size_t>(a)];
      if (const std::string* range = prop(spec, "range")) {
        auto parts = split(*range, '-');
        auto r = rangeOf(texts_[static_cast<size_t>(a)], at.w, scale_[a], std::stoi(parts[0]), std::stoi(parts[1]));
        bool left = !metrics_[static_cast<size_t>(a)].rtl;
        at.x = left ? at.x + r[0] : at.x + at.w - r[0] - r[2];
        at.y += r[1];
        at.w = r[2];
        at.h = r[3];
      }
      const std::string* ay = prop(spec, "ay");
      int side = ay == nullptr || *ay == "above" ? 0 : *ay == "below" ? 1 : 2;
      float space = side == 0 ? at.y : side == 1 ? height - at.y - at.h : height;
      YGNodeRef n = yg_[static_cast<size_t>(k)];
      const std::string* mw = prop(spec, "maxw");
      YGNodeStyleSetMaxWidth(n, mw != nullptr ? std::min(width, std::stof(*mw)) : width);
      YGNodeStyleSetMaxHeight(n, space);
      YGNodeCalculateLayout(n, YGUndefined, YGUndefined, dir_);
      float w = YGNodeLayoutGetWidth(n), h = YGNodeLayoutGetHeight(n);
      const std::string* ax = prop(spec, "ax");
      std::string anchorX = ax == nullptr ? "start" : *ax;
      float x;
      if (anchorX == "center") {
        x = at.x + (at.w - w) / 2;
      } else if ((anchorX == "end") != rtl_) {
        x = at.x + at.w - w;
      } else {
        x = at.x;
      }
      bool above = side == 0 || (side == 2 && at.y - h >= 0);
      float y = above ? at.y - h : at.y + at.h;
      if (prop(spec, "clamp") != nullptr) {
        x = std::max(0.0f, std::min(x, std::max(0.0f, width - w)));
        y = std::max(0.0f, std::min(y, std::max(0.0f, height - h)));
      }
      compose(k, x, y, frames_[static_cast<size_t>(sc_.nodes[static_cast<size_t>(k)].parent)].hidden);
    }
  }

 public:
  uint64_t refused() const {
    return refused_;
  }
  int solves() const {
    return solves_;
  }
  void resetSolves() {
    solves_ = 0;
  }

 private:
  Scenario& sc_;
  std::vector<Text>& texts_;
  YGConfigRef config_;
  bool full_;
  YGNodeRef root_ = nullptr;
  bool rtl_ = false;
  YGDirection dir_ = YGDirectionLTR;
  std::vector<YGNodeRef> yg_, wrap_;
  std::vector<NodeCtx> ctx_;
  std::vector<bool> included_, detached_, hidden_;
  std::vector<Island*> island_;
  std::vector<std::unique_ptr<Island>> islands_;
  std::vector<Metrics> metrics_;
  std::map<int, float> scale_;
  std::vector<bool> after_;
  std::vector<float> trailY_;
  std::vector<int> trailer_;
  std::vector<std::array<float, 2>> trailerSize_;
  std::vector<Frame> frames_;
  std::vector<std::array<float, 2>> origin_;
  std::vector<Ref> refs_;
  std::vector<Rel> rels_;
  std::vector<int> anchored_;
  std::map<int, std::array<float, 2>> sourceSizes_;
  uint64_t refused_ = 0;
  int solves_ = 0;
};

YGSize measureText(YGNodeConstRef node, float width, YGMeasureMode wm, float height, YGMeasureMode hm) {
  auto* ctx = static_cast<NodeCtx*>(YGNodeGetContext(node));
  return ctx->engine->textSize(ctx->node, width, wm, height, hm);
}

YGSize measureIsland(YGNodeConstRef node, float width, YGMeasureMode wm, float height, YGMeasureMode hm);

struct IslandOwner {
  static Engine* engine;
};
Engine* IslandOwner::engine = nullptr;

YGSize measureIsland(YGNodeConstRef node, float width, YGMeasureMode wm, float height, YGMeasureMode hm) {
  auto* is = static_cast<Island*>(YGNodeGetContext(node));
  return IslandOwner::engine->islandSize(*is, width, wm, height, hm);
}

void countPass(YGNodeConstRef, facebook::yoga::Event::Type type, facebook::yoga::Event::Data data) {
  if (type == facebook::yoga::Event::LayoutPassEnd) {
    const auto* d = data.get<facebook::yoga::Event::LayoutPassEnd>().layoutData;
    gComputed += static_cast<uint64_t>(d->layouts + d->measures);
  }
}

double rank(std::vector<double> v, double p) {
  std::sort(v.begin(), v.end());
  size_t i = static_cast<size_t>(std::ceil(p * v.size()));
  return v[i == 0 ? 0 : i - 1];
}

struct Out {
  long x, y, w, h;
  bool hidden;
};

std::vector<Out> rounded(const std::vector<Frame>& frames) {
  std::vector<Out> out;
  for (const Frame& f : frames) out.push_back({std::lround(f.x), std::lround(f.y), std::lround(f.w), std::lround(f.h), f.hidden});
  return out;
}

uint64_t hashFrames(const std::vector<Out>& fs) {
  uint64_t h = 14695981039346656037ull;
  for (const Out& f : fs) {
    for (long v : {f.x, f.y, f.w, f.h}) {
      uint32_t bits = static_cast<uint32_t>(static_cast<int32_t>(v));
      for (int i = 0; i < 4; i++) {
        h ^= (bits >> (8 * i)) & 0xff;
        h *= 1099511628211ull;
      }
    }
  }
  return h;
}

class Bench {
 public:
  explicit Bench(Scenario sc) : sc_(std::move(sc)) {
    config_ = YGConfigNew();
    YGConfigSetPointScaleFactor(config_, 1.0f);
#ifdef LB_ERRATA_NONE
    YGConfigSetErrata(config_, YGErrataNone);
#endif
    texts_.resize(sc_.nodes.size());
    for (size_t i = 0; i < sc_.nodes.size(); i++) {
      if (sc_.nodes[i].text) {
        texts_[i] = parseText(sc_.nodes[i]);
        texts_[i].id = static_cast<int>(i);
      }
    }
  }

  ~Bench() {
    YGConfigFree(config_);
  }

  std::unique_ptr<Engine> build(const std::vector<int>& rows) {
    auto e = std::make_unique<Engine>(sc_, texts_, config_, rows, rows.size() == sc_.nodes[0].children.size());
    IslandOwner::engine = e.get();
    return e;
  }

  std::unique_ptr<Engine> buildAll() {
    return build(sc_.nodes[0].children);
  }

  void resetMemo() {
    for (Text& t : texts_) t.forget();
  }

  const Scenario& scenario() const {
    return sc_;
  }

  Text& text(int i) {
    return texts_[static_cast<size_t>(i)];
  }

 private:
  Scenario sc_;
  YGConfigRef config_;
  std::vector<Text> texts_;
};

void head(const char* measure, const Scenario& sc, const char* dir) {
  std::printf(
      "{\"engine\":\"" ENGINE "\",\"scenario\":\"%s\",\"dir\":\"%s\",\"measure\":\"%s\",\"cost_us\":%g,\"memo\":%s,\"line_memo\":%s",
      sc.name.c_str(),
      dir,
      measure,
      gCostUs,
      gMemo ? "true" : "false",
      gLineMemo ? "true" : "false");
}

void open(Bench& b, bool rtl, const char* dirName, const std::string& framesDir) {
  std::vector<double> builds, layouts, solvers;
  uint64_t calls = 0, measured = 0, computed = 0, refused = 0;
  int solves = 0;
  std::vector<Out> first;
  double spent = 0;
  while (layouts.empty() || (spent < 2e6 && layouts.size() < 31)) {
    if (gMemo || gLineMemo) b.resetMemo();
    double t0 = nowUs();
    auto e = b.buildAll();
    double t1 = nowUs();
    gCalls = gMeasured = gComputed = 0;
    gSolverUs = 0;
    e->layout(rtl);
    double t2 = nowUs();
    if (layouts.empty()) {
      calls = gCalls;
      measured = gMeasured;
      computed = gComputed;
      solves = e->solves();
      refused = e->refused();
      std::vector<Frame> fs;
      e->eachFrame(fs);
      first = rounded(fs);
    }
    builds.push_back(t1 - t0);
    layouts.push_back(t2 - t1);
    solvers.push_back(gSolverUs);
    spent += t2 - t0;
  }
  const Scenario& sc = b.scenario();
  double solver = rank(solvers, 0.5);
  head(sc.mode == MODE_ROWS ? "open" : sc.mode == MODE_RECORD ? "record" : "whole", sc, dirName);
  std::printf(
      ",\"n\":%zu,\"nodes\":%zu,\"layout_p50_us\":%.3f,\"layout_p90_us\":%.3f,\"layout_min_us\":%.3f,\"build_p50_us\":%.3f,\"calls\":%llu,\"measured\":%llu,\"computed\":%llu,\"solver_us\":%.3f,\"solves\":%d,\"refused\":%llu,\"hash\":\"%016llx\"}\n",
      layouts.size(),
      sc.nodes.size(),
      rank(layouts, 0.5),
      rank(layouts, 0.9),
      rank(layouts, 0.0),
      rank(builds, 0.5),
      static_cast<unsigned long long>(calls),
      static_cast<unsigned long long>(measured),
      static_cast<unsigned long long>(computed),
      solver,
      solves,
      static_cast<unsigned long long>(refused),
      static_cast<unsigned long long>(hashFrames(first)));
  std::fflush(stdout);
  if (!framesDir.empty()) {
    std::string path = framesDir + "/" ENGINE "." + sc.name + "." + dirName + ".frames";
    std::FILE* f = std::fopen(path.c_str(), "w");
    if (f == nullptr) fail("cannot write " + path);
    for (const Out& o : first) {
      if (o.hidden) {
        std::fprintf(f, "hidden\n");
      } else {
        std::fprintf(f, "%ld %ld %ld %ld\n", o.x, o.y, o.w, o.h);
      }
    }
    std::fclose(f);
  }
}

void warm(Bench& b, bool rtl, const char* dirName) {
  auto e = b.buildAll();
  e->layout(rtl);
  std::vector<double> times, solver;
  const Scenario& sc = b.scenario();
  for (int k = 0; k < 64; k++) {
    for (size_t i = 0; i < sc.nodes.size(); i++) {
      if (sc.nodes[i].text && e->nodeRef(static_cast<int>(i)) != nullptr) YGNodeMarkDirty(e->nodeRef(static_cast<int>(i)));
    }
    gSolverUs = 0;
    double t0 = nowUs();
    e->layout(rtl);
    times.push_back(nowUs() - t0);
    solver.push_back(gSolverUs);
  }
  head("warm", sc, dirName);
  std::printf(",\"n\":%zu,\"p50_us\":%.3f,\"solver_p50_us\":%.3f}\n", times.size(), rank(times, 0.5), rank(solver, 0.5));
  std::fflush(stdout);
}

void rows(Bench& b, bool rtl, const char* dirName) {
  std::vector<double> times;
  for (int r : b.scenario().nodes[0].children) {
    double best = 0;
    for (int k = 0; k < 3; k++) {
      if (gMemo || gLineMemo) b.resetMemo();
      auto e = b.build({r});
      double t0 = nowUs();
      e->layout(rtl);
      double t = nowUs() - t0;
      best = k == 0 ? t : std::min(best, t);
    }
    times.push_back(best);
  }
  head("rows", b.scenario(), dirName);
  std::printf(",\"n\":%zu,\"p50_us\":%.3f,\"p90_us\":%.3f,\"max_us\":%.3f}\n", times.size(), rank(times, 0.5), rank(times, 0.9), rank(times, 1.0));
  std::fflush(stdout);
}

void change(Bench& b, bool rtl, const char* dirName) {
  const Scenario& sc = b.scenario();
  std::vector<int> targets;
  for (size_t i = 0; i < sc.nodes.size(); i++) {
    if (sc.nodes[i].text && sc.nodes[i].props.count("chg") > 0) targets.push_back(static_cast<int>(i));
  }
  size_t k = std::min<size_t>(100, targets.size());
  if (k == 0) return;
  if (gMemo || gLineMemo) b.resetMemo();
  auto e = b.buildAll();
  e->layout(rtl);
  std::vector<double> times, calls, measured, computed;
  for (size_t j = 0; j < k; j++) {
    int i = targets[j * targets.size() / k];
    b.text(i).extra = !b.text(i).extra;
    b.text(i).forget();
    YGNodeMarkDirty(e->nodeRef(i));
    gCalls = gMeasured = gComputed = 0;
    double t0 = nowUs();
    e->layout(rtl);
    times.push_back(nowUs() - t0);
    calls.push_back(static_cast<double>(gCalls));
    measured.push_back(static_cast<double>(gMeasured));
    computed.push_back(static_cast<double>(gComputed));
    b.text(i).extra = !b.text(i).extra;
    b.text(i).forget();
    YGNodeMarkDirty(e->nodeRef(i));
    e->layout(rtl);
  }
  head("change", sc, dirName);
  std::printf(
      ",\"n\":%zu,\"p50_us\":%.3f,\"p90_us\":%.3f,\"max_us\":%.3f,\"calls_p50\":%.0f,\"calls_max\":%.0f,\"measured_p50\":%.0f,\"measured_max\":%.0f,\"computed_p50\":%.0f}\n",
      times.size(),
      rank(times, 0.5),
      rank(times, 0.9),
      rank(times, 1.0),
      rank(calls, 0.5),
      rank(calls, 1.0),
      rank(measured, 0.5),
      rank(measured, 1.0),
      rank(computed, 0.5));
  std::fflush(stdout);
}

} // namespace

int main(int argc, char** argv) {
  std::vector<std::string> args(argv + 1, argv + argc);
  std::vector<std::string> positional;
  for (size_t i = 0; i < args.size(); i++) {
    if (args[i] == "--cost" && i + 1 < args.size()) {
      gCostUs = std::stod(args[++i]);
    } else if (args[i] == "--memo") {
      gMemo = true;
    } else if (args[i] == "--line-memo") {
      gLineMemo = true;
    } else {
      positional.push_back(args[i]);
    }
  }
  if (positional.size() < 3 || positional.size() > 4) {
    std::fprintf(stderr, "usage: " ENGINE "-bench <scenarios> <scenario> ltr|rtl [frames dir] [--cost <us>] [--memo | --line-memo]\n");
    return 2;
  }
  facebook::yoga::Event::subscribe(countPass);
  bool rtl = positional[2] == "rtl";
  const char* dirName = rtl ? "rtl" : "ltr";
  Bench b(load(positional[0], positional[1]));
  open(b, rtl, dirName, positional.size() == 4 ? positional[3] : std::string());
  if (b.scenario().mode == MODE_ROWS) {
    rows(b, rtl, dirName);
    change(b, rtl, dirName);
  }
  if (b.scenario().mode == MODE_RECORD && !b.scenario().rels.empty()) warm(b, rtl, dirName);
  return 0;
}
