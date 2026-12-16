#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <map>
#include <sstream>
#include <string>
#include <vector>

#include <yoga/Yoga.h>
#include <yoga/event/event.h>

#ifdef LB_CAPTURE
#include <capture/CaptureTree.h>
#endif

#ifndef LB_ENGINE
#define LB_ENGINE "yoga"
#endif

namespace {

constexpr float kCharWidth = 8.0f;
constexpr float kLineHeight = 20.0f;
constexpr int kExtraWord = 5;

struct Measured {
  float width;
  float height;
};

struct Memo {
  int mode;
  float width;
  Measured result;
};

struct Span {
  float low;
  float high;
  bool unwrapped;
  int count;
  float visible;
  bool truncated;
};

struct Text {
  int id = 0;
  std::vector<std::vector<int>> paragraphs;
  int maxLines = 0;
  int reserve = 0;
  bool extra = false;
  std::vector<Memo> memo;
  std::vector<Span> spans;
  bool hasMin = false;
  Measured minResult{0, 0};

  void forget() {
    memo.clear();
    spans.clear();
    hasMin = false;
  }
};

struct Spec {
  int parent = -1;
  bool text = false;
  std::map<std::string, std::string> props;
  std::vector<int> children;
};

struct Scenario {
  std::string name;
  float width = NAN;
  bool rows = false;
  bool minZero = false;
  std::vector<Spec> nodes;
};

enum class Mode { Undefined, Exactly, AtMost, MinContent };

uint64_t gCalls = 0;
uint64_t gMeasured = 0;
double gCostUs = 0;
bool gMemo = false;
bool gLineMemo = false;
std::FILE* gTrace = nullptr;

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
  if (!in) {
    std::fprintf(stderr, "cannot read %s\n", path.c_str());
    std::exit(2);
  }
  Scenario sc;
  bool found = false;
  std::string line;
  while (std::getline(in, line)) {
    if (!line.empty() && line.back() == '\r') {
      line.pop_back();
    }
    if (line.empty()) {
      continue;
    }
    auto fields = split(line, ' ');
    if (fields[0] == "scenario") {
      if (found) {
        break;
      }
      if (fields[1] == name) {
        found = true;
        sc.name = name;
        sc.width = fields[2] == "max" ? NAN : std::stof(fields[2]);
        sc.rows = fields[3] == "rows";
        sc.minZero = fields[4] == "zero";
      }
      continue;
    }
    if (!found) {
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
    if (spec.parent >= 0) {
      sc.nodes[spec.parent].children.push_back(index);
    }
    sc.nodes.push_back(spec);
  }
  if (!found) {
    std::fprintf(stderr, "no scenario %s\n", name.c_str());
    std::exit(2);
  }
  return sc;
}

Text parseText(const Spec& spec) {
  Text t;
  for (const auto& p : split(spec.props.at("t"), '/')) {
    std::vector<int> words;
    if (!p.empty()) {
      for (const auto& w : split(p, '.')) {
        words.push_back(std::stoi(w));
      }
    }
    t.paragraphs.push_back(words);
  }
  auto lines = spec.props.find("lines");
  if (lines != spec.props.end()) {
    t.maxLines = std::stoi(lines->second);
  }
  auto res = spec.props.find("res");
  if (res != spec.props.end()) {
    t.reserve = std::stoi(res->second);
  }
  return t;
}

struct Lines {
  int count;
  float longest;
  float visible;
  bool truncated;
  bool wrapped;
};

template <typename F>
void eachWord(const Text& t, size_t paragraph, F f) {
  for (int w : t.paragraphs[paragraph]) {
    f(w);
  }
  if (paragraph + 1 == t.paragraphs.size()) {
    if (t.extra) {
      f(kExtraWord);
    }
    if (t.reserve > 0) {
      f(t.reserve);
    }
  }
}

Lines lay(const Text& t, bool bounded, float maxWidth) {
  int count = 0;
  float longest = 0;
  auto emit = [&](int chars) {
    count++;
    if (t.maxLines == 0 || count <= t.maxLines) {
      longest = std::max(longest, chars * kCharWidth);
    }
  };
  for (size_t p = 0; p < t.paragraphs.size(); p++) {
    int cur = -1;
    eachWord(t, p, [&](int w) {
      if (cur < 0) {
        cur = w;
      } else if (!bounded || (cur + 1 + w) * kCharWidth <= maxWidth + 0.01f) {
        cur += 1 + w;
      } else {
        emit(cur);
        cur = w;
      }
    });
    emit(cur < 0 ? 0 : cur);
  }
  bool wrapped = count > static_cast<int>(t.paragraphs.size());
  float visible = longest;
  bool truncated = t.maxLines > 0 && count > t.maxLines;
  if (truncated) {
    count = t.maxLines;
    if (bounded) {
      longest = maxWidth;
    }
  }
  return {count, longest, visible, truncated, wrapped};
}

float longestWord(const Text& t) {
  int longest = 0;
  for (size_t p = 0; p < t.paragraphs.size(); p++) {
    eachWord(t, p, [&](int w) { longest = std::max(longest, w); });
  }
  return longest * kCharWidth;
}

void spend(double us) {
  if (us <= 0) {
    return;
  }
  auto end = std::chrono::steady_clock::now() + std::chrono::nanoseconds(static_cast<int64_t>(us * 1000));
  while (std::chrono::steady_clock::now() < end) {
  }
}

Measured lineBox(const Text& t, Mode mode, float width);

Measured fromSpan(const Span& s, Mode mode, float width) {
  float height = s.count * kLineHeight;
  switch (mode) {
    case Mode::Undefined:
      return {s.visible, height};
    case Mode::Exactly:
      return {width, height};
    default:
      return {s.truncated ? width : std::min(s.visible, width), height};
  }
}

Measured measureByLines(Text& t, Mode mode, float width) {
  if (mode == Mode::MinContent) {
    if (!t.hasMin) {
      gMeasured++;
      spend(gCostUs);
      t.minResult = lineBox(t, mode, width);
      t.hasMin = true;
    }
    return t.minResult;
  }
  for (const Span& s : t.spans) {
    bool serves = mode == Mode::Undefined ? (std::isinf(s.high) || s.unwrapped) : (s.low <= width + 0.01f && width <= s.high);
    if (serves) {
      return fromSpan(s, mode, width);
    }
  }
  gMeasured++;
  spend(gCostUs);
  bool bounded = mode != Mode::Undefined;
  Lines l = lay(t, bounded, width);
  Span s{l.visible, bounded ? width : INFINITY, !l.wrapped, l.count, l.visible, l.truncated};
  t.spans.push_back(s);
  return fromSpan(s, mode, width);
}

Measured measure(Text& t, Mode mode, float width) {
  gCalls++;
  if (gLineMemo) {
    return measureByLines(t, mode, width);
  }
  if (gMemo) {
    for (const Memo& m : t.memo) {
      if (m.mode == static_cast<int>(mode) && (mode == Mode::Undefined || mode == Mode::MinContent || m.width == width)) {
        return m.result;
      }
    }
  }
  gMeasured++;
  if (gCostUs > 0) {
    spend(gCostUs);
  }
  Measured result = lineBox(t, mode, width);
  if (gMemo) {
    t.memo.push_back({static_cast<int>(mode), width, result});
  }
  return result;
}

Measured lineBox(const Text& t, Mode mode, float width) {
  switch (mode) {
    case Mode::Undefined: {
      Lines l = lay(t, false, 0);
      return {l.longest, l.count * kLineHeight};
    }
    case Mode::Exactly: {
      Lines l = lay(t, true, width);
      return {width, l.count * kLineHeight};
    }
    case Mode::AtMost: {
      Lines l = lay(t, true, width);
      return {std::min(l.longest, width), l.count * kLineHeight};
    }
    case Mode::MinContent: {
      float w = longestWord(t);
      Lines l = lay(t, true, w);
      return {w, l.count * kLineHeight};
    }
  }
  return {0, 0};
}

YGSize measureNode(
    YGNodeConstRef node,
    float width,
    YGMeasureMode widthMode,
    float height,
    YGMeasureMode heightMode) {
  Text& t = *static_cast<Text*>(YGNodeGetContext(node));
  Mode mode = widthMode == YGMeasureModeExactly ? Mode::Exactly
      : widthMode == YGMeasureModeAtMost        ? Mode::AtMost
                                                : Mode::Undefined;
  if (gTrace != nullptr) {
    const char* modes[] = {"undefined", "exactly", "at-most"};
    std::fprintf(gTrace, "%d width %s %g height %s %g\n", t.id, modes[widthMode], width, modes[heightMode], height);
  }
  Measured m = measure(t, mode, width);
  return {m.width, heightMode == YGMeasureModeExactly ? height : m.height};
}

#ifdef LB_CAPTURE
YGSize measureAndCapture(
    YGNodeConstRef node,
    float width,
    YGMeasureMode widthMode,
    float height,
    YGMeasureMode heightMode) {
  YGSize size = measureNode(node, width, widthMode, height, heightMode);
  facebook::yoga::captureMeasureFunc(
      node,
      width,
      widthMode,
      height,
      heightMode,
      size,
      std::chrono::steady_clock::duration::zero());
  return size;
}
#endif

YGMeasureFunc gMeasure = measureNode;

const std::string* prop(const Spec& spec, const char* key) {
  auto it = spec.props.find(key);
  return it == spec.props.end() ? nullptr : &it->second;
}

float number(const Spec& spec, const char* key, float fallback) {
  const std::string* v = prop(spec, key);
  return v == nullptr ? fallback : std::stof(*v);
}

bool isPercent(const std::string& v) {
  return !v.empty() && v.back() == '%';
}

float percent(const std::string& v) {
  return std::stof(v.substr(0, v.size() - 1));
}

YGAlign align(const std::string& v) {
  if (v == "start") {
    return YGAlignFlexStart;
  }
  if (v == "center") {
    return YGAlignCenter;
  }
  if (v == "end") {
    return YGAlignFlexEnd;
  }
  if (v == "stretch") {
    return YGAlignStretch;
  }
  return YGAlignAuto;
}

YGJustify justify(const std::string& v) {
  if (v == "center") {
    return YGJustifyCenter;
  }
  if (v == "end") {
    return YGJustifyFlexEnd;
  }
  if (v == "between") {
    return YGJustifySpaceBetween;
  }
  return YGJustifyFlexStart;
}

template <typename F>
void edges(const Spec& spec, const char* key, F set) {
  const std::string* v = prop(spec, key);
  if (v == nullptr) {
    return;
  }
  auto parts = split(*v, ',');
  if (parts.size() == 1) {
    parts = {parts[0], parts[0], parts[0], parts[0]};
  }
  const YGEdge order[] = {YGEdgeTop, YGEdgeEnd, YGEdgeBottom, YGEdgeStart};
  for (size_t i = 0; i < 4; i++) {
    if (parts[i] != "auto") {
      set(order[i], std::stof(parts[i]));
    }
  }
}

void applyStyle(YGNodeRef node, const Spec& spec) {
  const std::string* dir = prop(spec, "dir");
  YGNodeStyleSetFlexDirection(
      node,
      dir != nullptr && *dir == "row" ? YGFlexDirectionRow
                                      : YGFlexDirectionColumn);
  YGNodeStyleSetFlexGrow(node, number(spec, "grow", 0));
  YGNodeStyleSetFlexShrink(node, number(spec, "shrink", 0));
  const std::string* basis = prop(spec, "basis");
  if (basis == nullptr || *basis == "auto") {
    YGNodeStyleSetFlexBasisAuto(node);
  } else {
    YGNodeStyleSetFlexBasis(node, std::stof(*basis));
  }
  if (const std::string* v = prop(spec, "w")) {
    if (*v == "auto") {
      YGNodeStyleSetWidthAuto(node);
    } else if (isPercent(*v)) {
      YGNodeStyleSetWidthPercent(node, percent(*v));
    } else {
      YGNodeStyleSetWidth(node, std::stof(*v));
    }
  }
  if (const std::string* v = prop(spec, "h")) {
    if (*v == "auto") {
      YGNodeStyleSetHeightAuto(node);
    } else if (isPercent(*v)) {
      YGNodeStyleSetHeightPercent(node, percent(*v));
    } else {
      YGNodeStyleSetHeight(node, std::stof(*v));
    }
  }
  if (const std::string* v = prop(spec, "minw")) {
    if (isPercent(*v)) {
      YGNodeStyleSetMinWidthPercent(node, percent(*v));
    } else {
      YGNodeStyleSetMinWidth(node, std::stof(*v));
    }
  }
  if (const std::string* v = prop(spec, "minh")) {
    if (isPercent(*v)) {
      YGNodeStyleSetMinHeightPercent(node, percent(*v));
    } else {
      YGNodeStyleSetMinHeight(node, std::stof(*v));
    }
  }
  if (const std::string* v = prop(spec, "maxw")) {
    if (isPercent(*v)) {
      YGNodeStyleSetMaxWidthPercent(node, percent(*v));
    } else {
      YGNodeStyleSetMaxWidth(node, std::stof(*v));
    }
  }
  if (const std::string* v = prop(spec, "maxh")) {
    if (isPercent(*v)) {
      YGNodeStyleSetMaxHeightPercent(node, percent(*v));
    } else {
      YGNodeStyleSetMaxHeight(node, std::stof(*v));
    }
  }
  const std::string* ai = prop(spec, "ai");
  YGNodeStyleSetAlignItems(node, ai == nullptr ? YGAlignStretch : align(*ai));
  if (const std::string* v = prop(spec, "as")) {
    YGNodeStyleSetAlignSelf(node, align(*v));
  }
  const std::string* jc = prop(spec, "jc");
  YGNodeStyleSetJustifyContent(
      node, jc == nullptr ? YGJustifyFlexStart : justify(*jc));
  edges(spec, "m", [&](YGEdge e, float v) {
    YGNodeStyleSetMargin(node, e, v);
  });
  edges(spec, "p", [&](YGEdge e, float v) {
    YGNodeStyleSetPadding(node, e, v);
  });
  if (const std::string* v = prop(spec, "gap")) {
    YGNodeStyleSetGap(node, YGGutterAll, std::stof(*v));
  }
  if (const std::string* v = prop(spec, "ar")) {
    YGNodeStyleSetAspectRatio(node, std::stof(*v));
  }
  const std::string* pos = prop(spec, "pos");
  if (pos != nullptr && *pos == "abs") {
    YGNodeStyleSetPositionType(node, YGPositionTypeAbsolute);
    edges(spec, "ins", [&](YGEdge e, float v) {
      YGNodeStyleSetPosition(node, e, v);
    });
  } else {
    YGNodeStyleSetPositionType(node, YGPositionTypeRelative);
  }
}

struct Tree {
  YGNodeRef root = nullptr;
  std::vector<YGNodeRef> nodes;
};

class Bench {
 public:
  explicit Bench(Scenario sc) : sc_(std::move(sc)) {
    config_ = YGConfigNew();
    YGConfigSetPointScaleFactor(config_, 1.0f);
    texts_.resize(sc_.nodes.size());
    for (size_t i = 0; i < sc_.nodes.size(); i++) {
      if (sc_.nodes[i].text) {
        texts_[i] = parseText(sc_.nodes[i]);
        texts_[i].id = static_cast<int>(i);
      }
    }
  }

  void resetMemo() {
    for (Text& t : texts_) {
      t.forget();
    }
  }

  ~Bench() {
    YGConfigFree(config_);
  }

  Tree build(const std::vector<int>& rows) {
    Tree tree;
    tree.nodes.assign(sc_.nodes.size(), nullptr);
    tree.root = node(0, tree);
    for (int r : rows) {
      attach(r, tree.root, tree);
    }
    return tree;
  }

  Tree buildAll() {
    return build(sc_.nodes[0].children);
  }

  void layout(const Tree& tree, YGDirection dir) {
    YGNodeCalculateLayout(tree.root, sc_.width, NAN, dir);
  }

  const Scenario& scenario() const {
    return sc_;
  }

  Text& text(int i) {
    return texts_[i];
  }

 private:
  YGNodeRef node(int i, Tree& tree) {
    YGNodeRef n = YGNodeNewWithConfig(config_);
    applyStyle(n, sc_.nodes[i]);
    if (sc_.nodes[i].text) {
      YGNodeSetContext(n, &texts_[i]);
      YGNodeSetMeasureFunc(n, gMeasure);
    }
    tree.nodes[i] = n;
    return n;
  }

  void attach(int i, YGNodeRef parent, Tree& tree) {
    YGNodeRef n = node(i, tree);
    YGNodeInsertChild(parent, n, YGNodeGetChildCount(parent));
    for (int c : sc_.nodes[i].children) {
      attach(c, n, tree);
    }
  }

  Scenario sc_;
  YGConfigRef config_;
  std::vector<Text> texts_;
};

double micros(std::chrono::steady_clock::time_point a, std::chrono::steady_clock::time_point b) {
  return std::chrono::duration<double, std::micro>(b - a).count();
}

double rank(std::vector<double> v, double p) {
  std::sort(v.begin(), v.end());
  size_t i = static_cast<size_t>(std::ceil(p * v.size()));
  return v[i == 0 ? 0 : i - 1];
}

struct Frame {
  long x, y, w, h;
};

void frames(const Scenario& sc, const Tree& tree, std::vector<Frame>& out) {
  out.assign(tree.nodes.size(), Frame{0, 0, 0, 0});
  std::vector<std::pair<float, float>> abs(tree.nodes.size(), {0.0f, 0.0f});
  for (size_t i = 0; i < tree.nodes.size(); i++) {
    YGNodeRef n = tree.nodes[i];
    float x = YGNodeLayoutGetLeft(n);
    float y = YGNodeLayoutGetTop(n);
    int parent = sc.nodes[i].parent;
    if (parent >= 0) {
      x += abs[parent].first;
      y += abs[parent].second;
    }
    abs[i] = {x, y};
    out[i] = {std::lround(x), std::lround(y), std::lround(YGNodeLayoutGetWidth(n)), std::lround(YGNodeLayoutGetHeight(n))};
  }
}

uint64_t hashFrames(const std::vector<Frame>& fs) {
  uint64_t h = 14695981039346656037ull;
  for (const Frame& f : fs) {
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

void head(const char* measure, const Scenario& sc, const char* dir) {
  std::printf(
      "{\"engine\":\"%s\",\"scenario\":\"%s\",\"dir\":\"%s\",\"measure\":\"%s\",\"cost_us\":%g,\"memo\":%s,\"line_memo\":%s",
      LB_ENGINE,
      sc.name.c_str(),
      dir,
      measure,
      gCostUs,
      gMemo ? "true" : "false",
      gLineMemo ? "true" : "false");
}

void open(Bench& b, YGDirection dir, const char* dirName, const std::string& framesDir, const std::string& tracePath) {
  using clock = std::chrono::steady_clock;
  std::vector<double> builds, layouts;
  uint64_t calls = 0, measured = 0;
  std::vector<Frame> fs;
  double spent = 0;
  while (layouts.empty() || (spent < 2e6 && layouts.size() < 31)) {
    if (gMemo || gLineMemo) {
      b.resetMemo();
    }
    if (layouts.empty() && !tracePath.empty()) {
      gTrace = std::fopen(tracePath.c_str(), "w");
    }
    auto t0 = clock::now();
    Tree tree = b.buildAll();
    auto t1 = clock::now();
    gCalls = 0;
    gMeasured = 0;
    b.layout(tree, dir);
    auto t2 = clock::now();
    if (gTrace != nullptr) {
      std::fclose(gTrace);
      gTrace = nullptr;
    }
    if (layouts.empty()) {
      calls = gCalls;
      measured = gMeasured;
      frames(b.scenario(), tree, fs);
    }
    builds.push_back(micros(t0, t1));
    layouts.push_back(micros(t1, t2));
    spent += micros(t0, t2);
    YGNodeFreeRecursive(tree.root);
  }
  const Scenario& sc = b.scenario();
  head(sc.rows ? "open" : "whole", sc, dirName);
  std::printf(
      ",\"n\":%zu,\"nodes\":%zu,\"layout_p50_us\":%.3f,\"layout_p90_us\":%.3f,\"layout_min_us\":%.3f,\"build_p50_us\":%.3f,\"calls\":%llu,\"measured\":%llu,\"hash\":\"%016llx\"}\n",
      layouts.size(),
      sc.nodes.size(),
      rank(layouts, 0.5),
      rank(layouts, 0.9),
      rank(layouts, 0.0),
      rank(builds, 0.5),
      static_cast<unsigned long long>(calls),
      static_cast<unsigned long long>(measured),
      static_cast<unsigned long long>(hashFrames(fs)));
  std::fflush(stdout);
  if (!framesDir.empty()) {
    std::string path = framesDir + "/" + LB_ENGINE + "." + sc.name + "." + dirName + ".frames";
    std::FILE* f = std::fopen(path.c_str(), "w");
    if (f == nullptr) {
      std::fprintf(stderr, "cannot write %s\n", path.c_str());
      std::exit(2);
    }
    for (const Frame& fr : fs) {
      std::fprintf(f, "%ld %ld %ld %ld\n", fr.x, fr.y, fr.w, fr.h);
    }
    std::fclose(f);
  }
}

void rows(Bench& b, YGDirection dir, const char* dirName) {
  using clock = std::chrono::steady_clock;
  std::vector<double> times;
  for (int r : b.scenario().nodes[0].children) {
    double best = 0;
    for (int k = 0; k < 3; k++) {
      if (gMemo || gLineMemo) {
        b.resetMemo();
      }
      Tree tree = b.build({r});
      auto t0 = clock::now();
      b.layout(tree, dir);
      auto t1 = clock::now();
      double t = micros(t0, t1);
      best = k == 0 ? t : std::min(best, t);
      YGNodeFreeRecursive(tree.root);
    }
    times.push_back(best);
  }
  head("rows", b.scenario(), dirName);
  std::printf(
      ",\"n\":%zu,\"p50_us\":%.3f,\"p90_us\":%.3f,\"max_us\":%.3f}\n",
      times.size(),
      rank(times, 0.5),
      rank(times, 0.9),
      rank(times, 1.0));
  std::fflush(stdout);
}

void change(Bench& b, YGDirection dir, const char* dirName) {
  using clock = std::chrono::steady_clock;
  const Scenario& sc = b.scenario();
  std::vector<int> targets;
  for (size_t i = 0; i < sc.nodes.size(); i++) {
    if (sc.nodes[i].text && sc.nodes[i].props.count("chg") > 0) {
      targets.push_back(static_cast<int>(i));
    }
  }
  size_t k = std::min<size_t>(100, targets.size());
  if (k == 0) {
    return;
  }
  if (gMemo || gLineMemo) {
    b.resetMemo();
  }
  Tree tree = b.buildAll();
  b.layout(tree, dir);
  std::vector<double> times, calls, measured;
  for (size_t j = 0; j < k; j++) {
    int i = targets[j * targets.size() / k];
    b.text(i).extra = !b.text(i).extra;
    b.text(i).forget();
    YGNodeMarkDirty(tree.nodes[i]);
    gCalls = 0;
    gMeasured = 0;
    auto t0 = clock::now();
    b.layout(tree, dir);
    auto t1 = clock::now();
    times.push_back(micros(t0, t1));
    calls.push_back(static_cast<double>(gCalls));
    measured.push_back(static_cast<double>(gMeasured));
    b.text(i).extra = !b.text(i).extra;
    b.text(i).forget();
    YGNodeMarkDirty(tree.nodes[i]);
    b.layout(tree, dir);
  }
  YGNodeFreeRecursive(tree.root);
  head("change", sc, dirName);
  std::printf(
      ",\"n\":%zu,\"p50_us\":%.3f,\"p90_us\":%.3f,\"max_us\":%.3f,\"calls_p50\":%.0f,\"calls_max\":%.0f,\"measured_p50\":%.0f,\"measured_max\":%.0f}\n",
      times.size(),
      rank(times, 0.5),
      rank(times, 0.9),
      rank(times, 1.0),
      rank(calls, 0.5),
      rank(calls, 1.0),
      rank(measured, 0.5),
      rank(measured, 1.0));
  std::fflush(stdout);
}

struct Visits {
  bool counting = false;
  std::map<YGNodeConstRef, size_t> depth;
  std::vector<int> computed;
  std::vector<int> cached;
  facebook::yoga::LayoutData pass{};
};

Visits gVisits;

void countVisit(YGNodeConstRef node, facebook::yoga::Event::Type type, facebook::yoga::Event::Data data) {
  using facebook::yoga::Event;
  using facebook::yoga::LayoutType;
  if (!gVisits.counting) {
    return;
  }
  if (type == Event::NodeLayout) {
    LayoutType layoutType = data.get<Event::NodeLayout>().layoutType;
    bool computed = layoutType == LayoutType::kLayout || layoutType == LayoutType::kMeasure;
    (computed ? gVisits.computed : gVisits.cached)[gVisits.depth.at(node)]++;
  } else if (type == Event::LayoutPassEnd) {
    gVisits.pass = *data.get<Event::LayoutPassEnd>().layoutData;
  }
}

std::string jsonList(const std::vector<int>& values) {
  std::string s = "[";
  for (size_t i = 0; i < values.size(); i++) {
    s += (i == 0 ? "" : ",") + std::to_string(values[i]);
  }
  return s + "]";
}

void visits(Bench& b, YGDirection dir, const char* dirName) {
  const Scenario& sc = b.scenario();
  Tree tree = b.buildAll();
  std::vector<size_t> depth(sc.nodes.size(), 0);
  for (size_t i = 0; i < sc.nodes.size(); i++) {
    if (sc.nodes[i].parent >= 0) {
      depth[i] = depth[sc.nodes[i].parent] + 1;
    }
    gVisits.depth[tree.nodes[i]] = depth[i];
  }
  size_t deepest = *std::max_element(depth.begin(), depth.end());
  gVisits.computed.assign(deepest + 1, 0);
  gVisits.cached.assign(deepest + 1, 0);
  facebook::yoga::Event::subscribe(countVisit);
  gVisits.counting = true;
  b.layout(tree, dir);
  gVisits.counting = false;
  YGNodeFreeRecursive(tree.root);
  head("visits", sc, dirName);
  std::printf(
      ",\"computed\":%s,\"cached\":%s,\"layouts\":%d,\"measures\":%d,\"cached_layouts\":%d,\"cached_measures\":%d,\"max_measure_cache\":%u}\n",
      jsonList(gVisits.computed).c_str(),
      jsonList(gVisits.cached).c_str(),
      gVisits.pass.layouts,
      gVisits.pass.measures,
      gVisits.pass.cachedLayouts,
      gVisits.pass.cachedMeasures,
      static_cast<unsigned>(gVisits.pass.maxMeasureCache));
  std::fflush(stdout);
}

#ifdef LB_CAPTURE
void capture(Bench& b, YGDirection dir, const std::string& path) {
  Tree tree = b.buildAll();
  facebook::yoga::YGNodeCalculateLayoutWithCapture(tree.root, b.scenario().width, NAN, dir, path);
  YGNodeFreeRecursive(tree.root);
}
#endif

int usage() {
  std::fprintf(stderr, "usage: yoga-bench <scenarios> <scenario> ltr|rtl [frames dir] [--cost <us>] [--memo | --line-memo] [--trace <file>] [--visits]\n");
#ifdef LB_CAPTURE
  std::fprintf(stderr, "       yoga-bench capture <scenarios> <scenario> ltr|rtl <capture.json>\n");
#endif
  return 2;
}

} // namespace

int main(int argc, char** argv) {
  std::vector<std::string> args(argv + 1, argv + argc);
  if (!args.empty() && args[0] == "capture") {
#ifdef LB_CAPTURE
    if (args.size() != 5) {
      return usage();
    }
    gMeasure = measureAndCapture;
    Bench b(load(args[1], args[2]));
    capture(b, args[3] == "rtl" ? YGDirectionRTL : YGDirectionLTR, args[4]);
    return 0;
#else
    return usage();
#endif
  }
  std::vector<std::string> positional;
  std::string tracePath;
  bool countVisits = false;
  for (size_t i = 0; i < args.size(); i++) {
    if (args[i] == "--cost" && i + 1 < args.size()) {
      gCostUs = std::stod(args[++i]);
    } else if (args[i] == "--visits") {
      countVisits = true;
    } else if (args[i] == "--memo") {
      gMemo = true;
    } else if (args[i] == "--line-memo") {
      gLineMemo = true;
    } else if (args[i] == "--trace" && i + 1 < args.size()) {
      tracePath = args[++i];
    } else {
      positional.push_back(args[i]);
    }
  }
  if (positional.size() < 3 || positional.size() > 4) {
    return usage();
  }
  const char* dirName = positional[2] == "rtl" ? "rtl" : "ltr";
  YGDirection dir = positional[2] == "rtl" ? YGDirectionRTL : YGDirectionLTR;
  Bench b(load(positional[0], positional[1]));
  if (countVisits) {
    visits(b, dir, dirName);
    return 0;
  }
  open(b, dir, dirName, positional.size() == 4 ? positional[3] : std::string(), tracePath);
  if (b.scenario().rows) {
    rows(b, dir, dirName);
    change(b, dir, dirName);
  }
  return 0;
}
