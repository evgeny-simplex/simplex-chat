#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <psapi.h>
#endif

#include <QAccessible>
#include <QAccessibleObject>
#include <QColor>
#include <QDir>
#include <QFile>
#include <QFont>
#include <QFontInfo>
#include <QFontMetricsF>
#include <QGuiApplication>
#include <QImage>
#include <QKeyEvent>
#include <QMetaProperty>
#include <QMouseEvent>
#include <QPointingDevice>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSGRendererInterface>
#include <QScreen>
#include <QTextLayout>
#include <QTimer>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <vector>

extern "C" {
#include "gen.h"
}
#include "simplex_layout.h"
#include "stream.h"

namespace {

constexpr uint32_t STREAM = 1;
constexpr int ROOT = GEN_ROOT;
constexpr float POINT_SCALE_UNROUNDED = 4294967296.0f;
constexpr uint64_t MS = 1000000;
constexpr uint64_t MOVE_MS = 250, FADE_MS = 200;
enum { OP_CREATE = 1, OP_DROP, OP_MOVE, OP_FRAME, OP_CHILDREN, OP_PAINT, OP_A11Y, OP_INPUT, OP_LIST };
const char *const ACTION_NAMES[] = {"Pin", "Mark read", "Delete"};
const char *const ACTION_KINDS[] = {"accessibility action Pin", "accessibility action Mark read", "accessibility action Delete"};
const char *const MENU_KINDS[] = {"context menu Pin", "context menu Mark read", "context menu Delete"};

uint64_t now() {
  return simplex_stream_now();
}

std::mutex logLock;
FILE *logFile;
std::atomic<int> qtWarnings{0};

void logLine(const char *line) {
  std::lock_guard<std::mutex> g(logLock);
  double t = (double)now() / 1e9;
  fprintf(stdout, "%.3f %s\n", t, line);
  fflush(stdout);
  if (logFile != nullptr) {
    fprintf(logFile, "%.3f %s\n", t, line);
    fflush(logFile);
  }
}

void say(const char *fmt, ...) {
  char line[4096];
  va_list a;
  va_start(a, fmt);
  vsnprintf(line, sizeof line, fmt, a);
  va_end(a);
  logLine(line);
}

void qtMessage(QtMsgType type, const QMessageLogContext &, const QString &msg) {
  const char *kind = type == QtDebugMsg ? "debug" : type == QtInfoMsg ? "info" : type == QtWarningMsg ? "warning" : "critical";
  if (type == QtWarningMsg || type == QtCriticalMsg || type == QtFatalMsg) qtWarnings++;
  say("qt %s: %s", kind, qUtf8Printable(msg));
}

struct RoleStyle {
  int px;
  QFont::Weight weight;
  QRgb color;
};

const RoleStyle ROLES[] = {{16, QFont::Medium, 0xff1c1b1fu}, {15, QFont::Normal, 0xff6e6e73u}, {13, QFont::Normal, 0xff8e8e93u}, {12, QFont::Bold, 0xffffffffu}};
constexpr int NROLES = 4;
const QRgb PAINTS[] = {0, 0xffffffffu, 0xff0088ffu, 0, 0, 0, 0, 0, 0, 0, 0xffef9a9au, 0xfff48fb1u, 0xffce93d8u, 0xff9fa8dau, 0xff81d4fau, 0xff80cbc4u, 0xffc5e1a5u, 0xffffcc80u};
constexpr QRgb PRIMARY = 0xff1c1b1fu;
QFont baseFont;

QFont roleFont(int role) {
  QFont f = baseFont;
  f.setPixelSize(ROLES[role].px);
  f.setWeight(ROLES[role].weight);
  return f;
}

QRgb paintColor(int paint) {
  return paint >= 0 && paint < (int)(sizeof PAINTS / sizeof PAINTS[0]) ? PAINTS[paint] : 0;
}

struct Span {
  int start, end;
  uint16_t style, role;
};

int utf16At(const char *utf8, uint32_t len, uint32_t byteOffset) {
  int units = 0;
  for (uint32_t i = 0; i < byteOffset && i < len; i++) {
    unsigned char b = (unsigned char)utf8[i];
    if ((b & 0xc0) != 0x80) units += b >= 0xf0 ? 2 : 1;
  }
  return units;
}

QString styledText(const QString &s, const std::vector<Span> &spans) {
  std::vector<int> cuts = {0, (int)s.size()};
  for (const Span &sp : spans) {
    cuts.push_back(sp.start);
    cuts.push_back(sp.end);
  }
  std::sort(cuts.begin(), cuts.end());
  cuts.erase(std::unique(cuts.begin(), cuts.end()), cuts.end());
  QString out;
  for (size_t i = 0; i + 1 < cuts.size(); i++) {
    int a = cuts[i], b = cuts[i + 1];
    if (a < 0 || b > s.size() || a >= b) continue;
    bool bold = false, italic = false, primary = false;
    for (const Span &sp : spans) {
      if (sp.start <= a && b <= sp.end) {
        bold |= (sp.style & SIMPLEX_STREAM_RUN_BOLD) != 0;
        italic |= (sp.style & SIMPLEX_STREAM_RUN_ITALIC) != 0;
        primary |= sp.role == 1;
      }
    }
    if (primary) out += QStringLiteral("<font color=\"#1c1b1f\">");
    if (bold) out += QStringLiteral("<b>");
    if (italic) out += QStringLiteral("<i>");
    out += s.mid(a, b - a).toHtmlEscaped();
    if (italic) out += QStringLiteral("</i>");
    if (bold) out += QStringLiteral("</b>");
    if (primary) out += QStringLiteral("</font>");
  }
  return out;
}

struct TextOut {
  uint64_t serial;
  uint32_t node;
  int role, maxLines;
  QString text, styled;
  float height;
  int lines;
  bool elided;
};

struct Batch {
  std::vector<int32_t> ops;
  std::vector<std::shared_ptr<TextOut>> texts;
  std::vector<std::pair<uint32_t, QString>> labels;
  uint64_t take = 0, applied = 0, laidOut = 0, opened = 0, posted = 0, measureNs = 0;
  uint32_t bytes = 0, records = 0, seq = 0, measures = 0;
};

class Series {
 public:
  void add(uint64_t v) { values.push_back(v); }
  size_t count() const { return values.size(); }
  size_t over(uint64_t limit) const {
    size_t k = 0;
    for (uint64_t v : values) k += v > limit;
    return k;
  }
  std::string ms() const {
    if (values.empty()) return "none";
    std::vector<uint64_t> s = values;
    std::sort(s.begin(), s.end());
    char b[160];
    snprintf(b, sizeof b, "p50 %.2f p90 %.2f p99 %.2f max %.2f ms (n %zu)", at(s, 0.5) / 1e6, at(s, 0.9) / 1e6, at(s, 0.99) / 1e6, s.back() / 1e6, s.size());
    return b;
  }
  std::string plain() const {
    if (values.empty()) return "none";
    std::vector<uint64_t> s = values;
    std::sort(s.begin(), s.end());
    char b[96];
    snprintf(b, sizeof b, "p50 %llu p90 %llu max %llu", (unsigned long long)at(s, 0.5), (unsigned long long)at(s, 0.9), (unsigned long long)s.back());
    return b;
  }

 private:
  static uint64_t at(const std::vector<uint64_t> &sorted, double q) {
    size_t k = (size_t)std::ceil(q * (double)sorted.size());
    return sorted[k > 0 ? k - 1 : 0];
  }
  std::vector<uint64_t> values;
};

struct Phase {
  std::string name;
  Series firstWriteToTake, applyTree, layout, measure, queue, main, mainOps, mainBinds, mainMoves, mainVisible, takeToApplied, appliedToSwap, takeToSwap;
  Series records, bytes, measures, opInts, frameOps, rowBinds, textSets, textSet, rowFill;
  Series frameTotal, frameInterval, frameRender, frameSync, scrollAttach;
  size_t over16 = 0, late = 0, skipped = 0, activeIntervals = 0, over12 = 0;
};

class Stats {
 public:
  void periodNs(uint64_t ns) { period = ns; }
  uint64_t periodNs() const { return period; }

  void block(const Batch &b, int frames, int bound, int textSets, uint64_t textNs, uint64_t start, uint64_t ops, uint64_t binds, uint64_t moves, uint64_t end) {
    std::lock_guard<std::mutex> g(lock);
    Phase &p = *current;
    p.opInts.add(b.ops.size());
    p.frameOps.add(frames);
    p.rowBinds.add(bound);
    p.textSets.add(textSets);
    p.textSet.add(textNs);
    if (b.opened != 0) p.firstWriteToTake.add(b.take - b.opened);
    p.applyTree.add(b.applied - b.take);
    p.layout.add(b.laidOut - b.applied);
    p.measure.add(b.measureNs);
    p.queue.add(start - b.posted);
    p.main.add(end - start);
    p.mainOps.add(ops - start);
    p.mainBinds.add(binds - ops);
    p.mainMoves.add(moves - binds);
    p.mainVisible.add(end - moves);
    p.takeToApplied.add(end - b.take);
    p.records.add(b.records);
    p.bytes.add(b.bytes);
    p.measures.add(b.measures);
  }

  void scroll(uint64_t ns) {
    std::lock_guard<std::mutex> g(lock);
    current->scrollAttach.add(ns);
  }

  void fill(uint64_t ns) {
    std::lock_guard<std::mutex> g(lock);
    current->rowFill.add(ns);
  }

  void applied(uint64_t take) {
    std::lock_guard<std::mutex> g(lock);
    appliedTakes.push_back(take);
  }

  void synced() {
    std::lock_guard<std::mutex> g(lock);
    syncedTakes.insert(syncedTakes.end(), appliedTakes.begin(), appliedTakes.end());
    appliedTakes.clear();
  }

  void frame(uint64_t swap, uint64_t total, uint64_t interval, bool active, uint64_t render, uint64_t sync, uint64_t appliedToSwap) {
    std::lock_guard<std::mutex> g(lock);
    Phase &p = *current;
    p.frameTotal.add(total);
    if (interval != 0) p.frameInterval.add(interval);
    p.frameRender.add(render);
    p.frameSync.add(sync);
    if (appliedToSwap != 0) p.appliedToSwap.add(appliedToSwap);
    for (uint64_t take : syncedTakes) p.takeToSwap.add(swap - take);
    syncedTakes.clear();
    if (total > 16700000) p.over16++;
    if (active && interval != 0) {
      p.activeIntervals++;
      if (interval * 5 > period * 6) p.over12++;
      if (interval * 2 > period * 3) {
        p.late++;
        p.skipped += (size_t)std::llround((double)interval / (double)period) - 1;
      }
    }
  }

  void phase(const char *name) {
    std::unique_ptr<Phase> done;
    {
      std::lock_guard<std::mutex> g(lock);
      done = std::move(current);
      current = std::make_unique<Phase>();
      current->name = name;
    }
    log(*done);
  }

 private:
  void log(const Phase &p) {
    const char *n = p.name.c_str();
    say("phase %s: blocks %zu, vsync period %.2f ms", n, p.main.count(), period / 1e6);
    say("phase %s first write to take: %s", n, p.firstWriteToTake.ms().c_str());
    say("phase %s take to applied: %s", n, p.takeToApplied.ms().c_str());
    say("phase %s applied to frame swapped: %s", n, p.appliedToSwap.ms().c_str());
    say("phase %s take to frame swapped: %s", n, p.takeToSwap.ms().c_str());
    say("phase %s apply to tree: %s", n, p.applyTree.ms().c_str());
    say("phase %s layout: %s", n, p.layout.ms().c_str());
    say("phase %s text measured by QTextLayout per block: %s", n, p.measure.ms().c_str());
    say("phase %s gui queue: %s", n, p.queue.ms().c_str());
    say("phase %s gui thread per block: %s", n, p.main.ms().c_str());
    say("phase %s gui thread parts: ops %s; row binds %s; moves %s; visible rows %s", n, p.mainOps.ms().c_str(), p.mainBinds.ms().c_str(), p.mainMoves.ms().c_str(), p.mainVisible.ms().c_str());
    say("phase %s gui thread per scroll step that attached or recycled rows: %s", n, p.scrollAttach.ms().c_str());
    say("phase %s gui thread setting texts on Text items per block: %s", n, p.textSet.ms().c_str());
    say("phase %s gui thread per row filled, parts placed and texts set: %s", n, p.rowFill.ms().c_str());
    say("phase %s records per block: %s; bytes per block: %s; texts measured per block: %s", n, p.records.plain().c_str(), p.bytes.plain().c_str(), p.measures.plain().c_str());
    say("phase %s mount ints per block: %s; frames per block: %s; attached rows bound per block: %s; text items set per block: %s", n, p.opInts.plain().c_str(), p.frameOps.plain().c_str(), p.rowBinds.plain().c_str(), p.textSets.plain().c_str());
    say("phase %s frames: %zu, total over 16.7 ms %zu; intervals while animating %zu, late %zu, vsyncs skipped %zu; over 1.2 periods %zu", n, p.frameTotal.count(), p.over16, p.activeIntervals, p.late, p.skipped, p.over12);
    say("phase %s frame total: %s", n, p.frameTotal.ms().c_str());
    say("phase %s frame interval: %s", n, p.frameInterval.ms().c_str());
    say("phase %s frame render: %s", n, p.frameRender.ms().c_str());
    say("phase %s frame sync: %s", n, p.frameSync.ms().c_str());
  }

  std::mutex lock;
  std::unique_ptr<Phase> current = std::make_unique<Phase>();
  std::vector<uint64_t> appliedTakes, syncedTakes;
  uint64_t period = 16666667;
};

Stats stats;
std::atomic<uint64_t> lastAnimating{0}, lastApplyEnd{0};

class MotionWindows {
 public:
  void motionStarted(uint64_t t) {
    std::lock_guard<std::mutex> g(lock);
    motion = push(t, UINT64_MAX);
  }

  void motionEnded(uint64_t t) {
    std::lock_guard<std::mutex> g(lock);
    if (motion >= 0 && windows[motion].until == UINT64_MAX) windows[motion].until = t;
    motion = -1;
  }

  void animating(uint64_t t, uint64_t until) {
    std::lock_guard<std::mutex> g(lock);
    if (animation >= 0 && windows[animation].until >= t) {
      windows[animation].until = std::max(windows[animation].until, until);
    } else {
      animation = push(t, until);
    }
  }

  bool at(uint64_t t, uint64_t period) {
    std::lock_guard<std::mutex> g(lock);
    for (const Window &w : windows) {
      if (w.since != 0 && w.since <= t && t + period <= w.until) return true;
    }
    return false;
  }

 private:
  struct Window {
    uint64_t since = 0, until = 0;
  };

  int push(uint64_t since, uint64_t until) {
    int k = next;
    next = (next + 1) % SIZE;
    if (k == motion) motion = -1;
    if (k == animation) animation = -1;
    windows[k] = {since, until};
    return k;
  }

  static constexpr int SIZE = 64;
  std::mutex lock;
  Window windows[SIZE];
  int next = 0, motion = -1, animation = -1;
};

MotionWindows motionWindows;

void animating(uint64_t ms) {
  uint64_t t = now();
  motionWindows.animating(t, t + ms * MS);
}

bool animatingAt(uint64_t t) {
  return motionWindows.at(t, stats.periodNs());
}

class Mount;
Mount *theMount;

class RowItem : public QQuickItem {
  Q_OBJECT
  Q_PROPERTY(QString label READ label NOTIFY labelChanged)
  Q_PROPERTY(bool animate READ animate NOTIFY animateChanged)

 public:
  explicit RowItem(QQuickItem *parent = nullptr) : QQuickItem(parent) { setActiveFocusOnTab(true); }
  QString label() const { return label_; }
  void setLabel(const QString &l) {
    if (l == label_) return;
    label_ = l;
    emit labelChanged();
  }
  bool animate() const { return animate_; }
  void placeAtOnce(const char *property, qreal value) {
    animate_ = false;
    emit animateChanged();
    setProperty(property, value);
    animate_ = true;
    emit animateChanged();
    if (std::strcmp(property, "y") == 0) moveUntil = 0;
  }
  Q_INVOKABLE void tapped();
  Q_INVOKABLE void contextMenu(qreal x, qreal y);

  int node = 0, actions = 0, tapAction = 0, menuAction = 0;
  uint64_t shape = 0, moveUntil = 0;
  std::vector<QQuickItem *> parts;
  std::vector<uint64_t> bound;
  std::vector<int> roles, maxLines, paints, textFormats;
  std::vector<float> radii;

 signals:
  void labelChanged();
  void animateChanged();

 protected:
  void keyPressEvent(QKeyEvent *event) override;

 private:
  QString label_;
  bool animate_ = true;
};

class RowAccessible : public QAccessibleObject, public QAccessibleActionInterface {
 public:
  explicit RowAccessible(RowItem *row) : QAccessibleObject(row) {}
  RowItem *row() const { return static_cast<RowItem *>(object()); }
  QWindow *window() const override { return row()->window(); }
  QAccessibleInterface *parent() const override {
    for (QQuickItem *p = row()->parentItem(); p != nullptr; p = p->parentItem()) {
      if (QAccessibleInterface *i = QAccessible::queryAccessibleInterface(p)) return i;
    }
    return row()->window() != nullptr ? QAccessible::queryAccessibleInterface(row()->window()) : nullptr;
  }
  QAccessibleInterface *child(int) const override { return nullptr; }
  int childCount() const override { return 0; }
  int indexOfChild(const QAccessibleInterface *) const override { return -1; }
  QString text(QAccessible::Text t) const override { return t == QAccessible::Name ? row()->label() : QString(); }
  QAccessible::Role role() const override { return QAccessible::ListItem; }
  QAccessible::State state() const override {
    QAccessible::State s;
    s.focusable = true;
    s.focused = row()->hasActiveFocus();
    s.invisible = !row()->isVisible() || row()->window() == nullptr;
    QQuickItem *content = row()->parentItem(), *view = content != nullptr ? content->parentItem() : nullptr;
    if (view != nullptr) {
      QRectF r = row()->mapRectToItem(view, QRectF(0, 0, row()->width(), row()->height()));
      s.offscreen = !r.intersects(QRectF(0, 0, view->width(), view->height()));
    }
    return s;
  }
  QRect rect() const override {
    if (row()->window() == nullptr) return QRect();
    QRectF r = row()->mapRectToScene(QRectF(0, 0, row()->width(), row()->height()));
    return QRect(row()->window()->mapToGlobal(r.topLeft().toPoint()), r.size().toSize());
  }
  void *interface_cast(QAccessible::InterfaceType t) override {
    return t == QAccessible::ActionInterface ? static_cast<QAccessibleActionInterface *>(this) : QAccessibleObject::interface_cast(t);
  }
  QStringList actionNames() const override {
    QStringList names = {pressAction()};
    for (int k = 0; k < 3; k++) {
      if ((row()->actions & (1 << k)) != 0) names << QLatin1String(ACTION_NAMES[k]);
    }
    return names;
  }
  void doAction(const QString &name) override;
  QStringList keyBindingsForAction(const QString &) const override { return {}; }
};

QAccessibleInterface *rowAccessibleFactory(const QString &, QObject *object) {
  if (auto *row = qobject_cast<RowItem *>(object)) return new RowAccessible(row);
  return nullptr;
}

class Mount : public QObject {
  Q_OBJECT

 public:
  Mount(QQuickWindow *window, QQuickItem *list, QQmlEngine *engine, qreal dpr, bool animator) : window(window), list(list), dpr(dpr) {
    content = list->property("contentItem").value<QQuickItem *>();
    QByteArray row = QByteArrayLiteral(
        "import QtQuick\nimport SimplexSpike 1.0\nSpikeRow {\n"
        "  Accessible.role: Accessible.ListItem\n  Accessible.name: label\n  Accessible.focusable: true\n"
        "  Behavior on y { enabled: animate; MOVE { duration: 250; easing.type: Easing.OutQuad } }\n"
        "  Behavior on opacity { enabled: animate; NumberAnimation { duration: 200 } }\n"
        "  TapHandler { onTapped: parent.tapped() }\n"
        "  TapHandler { acceptedButtons: Qt.RightButton; onTapped: (point, button) => parent.contextMenu(point.position.x, point.position.y) }\n}\n");
    rowComponent = component(engine, row.replace("MOVE", animator ? "YAnimator" : "NumberAnimation").constData());
    textComponent = component(engine, "import QtQuick\nText { textFormat: Text.PlainText; elide: Text.ElideRight; wrapMode: Text.NoWrap; maximumLineCount: 1 }\n");
    boxComponent = component(engine, "import QtQuick\nRectangle { }\n");
    QQmlComponent *menuComponent = component(engine,
                                             "import QtQuick\nimport QtQuick.Controls.Basic\nMenu {\n  id: menu\n  popupType: Popup.Item\n  signal chosen(int bit)\n"
                                             "  readonly property var names: [\"Pin\", \"Mark read\", \"Delete\"]\n"
                                             "  property var made: []\n"
                                             "  property Component entry: Component { MenuItem { property int bit: 0; onTriggered: menu.chosen(bit) } }\n"
                                             "  Component.onCompleted: contentItem.parent.Accessible.name = \"Actions\"\n"
                                             "  function openFor(row, px, py, bits, byKeys) {\n    while (count > 0) takeItem(0)\n    for (const old of made) old.destroy()\n    made = []\n"
                                             "    for (let k = 0; k < names.length; k++) {\n      if ((bits & (1 << k)) === 0) continue\n"
                                             "      const item = entry.createObject(null, { text: names[k], bit: 1 << k })\n      made.push(item)\n      addItem(item)\n    }\n"
                                             "    contentItem.focus = false\n    popup(row, px, py)\n    if (byKeys) currentIndex = 0\n  }\n"
                                             "  function itemNames() {\n    let s = []\n    for (let k = 0; k < count; k++) s.push(itemAt(k).text)\n    return s.join(\", \")\n  }\n}\n");
    menu = menuComponent->create();
    if (menu == nullptr) {
      say("context menu component: %s", qPrintable(menuComponent->errorString()));
    } else {
      menu->setParent(this);
      connect(menu, SIGNAL(chosen(int)), this, SLOT(menuChosen(int)));
      auto *menuContent = menu->property("contentItem").value<QQuickItem *>();
      menuBox = menuContent != nullptr ? menuContent->parentItem() : nullptr;
    }
    connect(list, SIGNAL(contentYChanged()), this, SLOT(scrolled()));
    connect(list, SIGNAL(movingChanged()), this, SLOT(movingChanged()));
  }

  void apply(const Batch &b);

  void openMenu(RowItem *v, qreal x, qreal y, const char *how, bool byKeys) {
    if (menu == nullptr || v->menuAction == 0 || v->actions == 0) {
      say("context menu by %s on row %d: none", how, v->node);
      return;
    }
    menuNode = v->node;
    QMetaObject::invokeMethod(menu, "openFor", Q_ARG(QVariant, QVariant::fromValue<QObject *>(v)), Q_ARG(QVariant, x), Q_ARG(QVariant, y), Q_ARG(QVariant, v->actions), Q_ARG(QVariant, byKeys));
    QQuickItem *f = window->activeFocusItem();
    bool focusEvent = f != nullptr && f == menuBox && QAccessible::isActive();
    if (focusEvent) {
      QAccessibleEvent ev(f, QAccessible::Focus);
      QAccessible::updateAccessibility(&ev);
    }
    QAccessibleInterface *i = menuBox != nullptr ? QAccessible::queryAccessibleInterface(menuBox) : nullptr;
    say("context menu opened by %s on row %d, long press action %d; menu \"%s\", accessible role %d; focus on %s%s", how, v->node, v->menuAction, i != nullptr ? qUtf8Printable(i->text(QAccessible::Name)) : "", i != nullptr ? (int)i->role() : -1,
        qUtf8Printable(focusText()), focusEvent ? ", focus event sent for the menu" : "");
  }

  QString focusText() const {
    QQuickItem *f = window->activeFocusItem();
    QString focus = f == nullptr ? QStringLiteral("none") : QString::fromLatin1(f->metaObject()->className());
    if (auto *r = qobject_cast<RowItem *>(f)) focus += QStringLiteral(" row ") + QString::number(r->node);
    if (f != nullptr && f->property("text").isValid()) focus += QStringLiteral(" \"") + f->property("text").toString() + QStringLiteral("\"");
    return focus;
  }

  void menuReport(const char *when) {
    if (menu == nullptr) return;
    QVariant names;
    QMetaObject::invokeMethod(menu, "itemNames", Q_RETURN_ARG(QVariant, names));
    say("context menu %s: opened %d, items [%s], focus on %s", when, menu->property("opened").toBool() ? 1 : 0, qUtf8Printable(names.toString()), qUtf8Printable(focusText()));
  }

  bool menuOpened() const { return menu != nullptr && menu->property("opened").toBool(); }

  void menuClose() {
    if (menu != nullptr) QMetaObject::invokeMethod(menu, "close");
  }

  void menuPress(const QString &name) {
    if (menu == nullptr) return;
    int n = menu->property("count").toInt();
    for (int k = 0; k < n; k++) {
      QQuickItem *item = nullptr;
      QMetaObject::invokeMethod(menu, "itemAt", Q_RETURN_ARG(QQuickItem *, item), Q_ARG(int, k));
      if (item == nullptr || item->property("text").toString() != name) continue;
      QAccessibleInterface *i = QAccessible::queryAccessibleInterface(item);
      QAccessibleActionInterface *a = i != nullptr ? i->actionInterface() : nullptr;
      say("context menu item \"%s\": accessible role %d, actions [%s]", qUtf8Printable(name), i != nullptr ? (int)i->role() : -1, a != nullptr ? qUtf8Printable(a->actionNames().join(QLatin1String(", "))) : "");
      if (a != nullptr) a->doAction(QAccessibleActionInterface::pressAction());
      return;
    }
    say("context menu item \"%s\": not found", qUtf8Printable(name));
  }

  void input(RowItem *v, int event, int action, const char *kind) {
    tapNs = now();
    tapRow = v->node;
    tapKind = kind;
    say("%s on row %d", kind, v->node);
    simplex_stream_ev e = {{(uint16_t)event, (uint16_t)sizeof(simplex_stream_ev), (uint32_t)v->node}, (uint32_t)action, 0};
    simplex_stream_event(STREAM, &e, sizeof e);
  }

  RowItem *row(int index) {
    if (index < 0 || index >= (int)rowOrder.size()) return nullptr;
    auto it = attached.find(rowOrder[index]);
    return it != attached.end() ? it->second : nullptr;
  }

  int firstVisibleIndex() {
    double top = list->property("contentY").toDouble() * dpr;
    for (int i = 0; i < (int)rowOrder.size(); i++) {
      if (py[rowOrder[i]] >= top && row(i) != nullptr) return i;
    }
    return -1;
  }

  void report() {
    size_t children = content->childItems().size();
    say("mount: rows %zu of %d, attached %zu, row items created %d, recycled %d, items under the list %zu; rows moved in pixels %d, of them with a changed pixel height %d", rowOrder.size(), count, attached.size(), created, recycled, children, rowsMoved, rowsMovedResized);
    say("text items: texts set %d, height differs from the engine frame by more than 0.5 px %d, line count differs from QTextLayout's %d, truncation differs from QTextLayout's elision %d, elided %d", textSets, heightMismatch, lineMismatch,
        elisionMismatch, elidedTexts);
    say("row moves of attached rows: started by the Behavior on y %d, placed at once although written through it %d, placed at once for animation none %d; written while the row's move animation was running %d", movesAnimated, movesAtOnce, movesStill,
        movesInterrupting);
    if (rowOrder.empty()) return;
    RowItem *v = row(0);
    if (v == nullptr) return;
    QAccessibleInterface *i = QAccessible::queryAccessibleInterface(v);
    if (i == nullptr) {
      say("a11y first row: no interface");
      return;
    }
    QAccessibleInterface *p = i->parent();
    say("a11y first row: role %d, name \"%s\", actions [%s], parent role %d with %d children, rect %d,%d %dx%d", (int)i->role(), qUtf8Printable(i->text(QAccessible::Name)),
        i->actionInterface() != nullptr ? qUtf8Printable(i->actionInterface()->actionNames().join(QLatin1String(", "))) : "", p != nullptr ? (int)p->role() : -1, p != nullptr ? p->childCount() : -1,
        i->rect().x(), i->rect().y(), i->rect().width(), i->rect().height());
  }

 public slots:
  void scrolled() {
    uint64_t t = now();
    int before = created + recycled + attachedCount;
    updateVisible();
    if (created + recycled + attachedCount != before) {
      orderItems();
      stats.scroll(now() - t);
    }
  }
  void movingChanged() {
    if (list->property("moving").toBool()) {
      motionWindows.motionStarted(now());
    } else {
      motionWindows.motionEnded(now());
    }
  }
  void menuChosen(int bit) {
    auto it = attached.find(menuNode);
    if (it == attached.end()) {
      say("context menu choice %d: row %d not attached", bit, menuNode);
      return;
    }
    for (int k = 0; k < 3; k++) {
      if (bit == (1 << k)) {
        input(it->second, SIMPLEX_STREAM_EV_ACTION, bit, MENU_KINDS[k]);
        return;
      }
    }
  }

 private:
  QQmlComponent *component(QQmlEngine *engine, const char *qml) {
    auto *c = new QQmlComponent(engine, this);
    c->setData(QByteArray(qml), QUrl());
    if (c->isError()) say("qml component error: %s", qPrintable(c->errorString()));
    return c;
  }

  bool live(int id) const { return id > 0 && id < (int)liveFlags.size() && liveFlags[id]; }

  void ensure(int id) {
    if (id < (int)liveFlags.size()) return;
    size_t n = std::max<size_t>(1024, liveFlags.size());
    while ((int)n <= id) n *= 2;
    liveFlags.resize(n, false);
    textKind.resize(n, false);
    parentOf.resize(n, 0);
    rowOf.resize(n, 0);
    paint.resize(n, 0);
    actions.resize(n, 0);
    tapAction.resize(n, 0);
    longPress.resize(n, 0);
    py.resize(n, 0);
    ph.resize(n, 0);
    fx.resize(n, 0);
    fy.resize(n, 0);
    fw.resize(n, 0);
    fh.resize(n, 0);
    radius.resize(n, 0);
    kids.resize(n);
    text.resize(n);
    label.resize(n);
  }

  void touch(int row) {
    if (live(row) && touchedSet.insert(row).second) touched.push_back(row);
  }

  void create(int id, int kind, int parentId, int animation) {
    ensure(id);
    liveFlags[id] = true;
    textKind[id] = kind == SIMPLEX_STREAM_KIND_TEXT;
    parentOf[id] = parentId;
    rowOf[id] = parentId == ROOT ? id : live(parentId) ? rowOf[parentId] : 0;
    kids[id].clear();
    paint[id] = actions[id] = tapAction[id] = longPress[id] = 0;
    fx[id] = fy[id] = fw[id] = fh[id] = radius[id] = 0;
    py[id] = ph[id] = 0;
    text[id].reset();
    label[id].clear();
    if (parentId == ROOT) {
      if (animation != 0) animateIn.insert(id);
    } else {
      touch(rowOf[id]);
    }
  }

  void drop(int id, int animation) {
    if (!live(id)) return;
    int r = rowOf[id];
    if (r == id) {
      auto it = attached.find(id);
      if (it != attached.end()) {
        RowItem *v = it->second;
        attached.erase(it);
        if (animation != 0) {
          v->setProperty("opacity", 0.0);
          animating(FADE_MS);
          QTimer::singleShot((int)FADE_MS, this, [this, v] { detach(v); });
        } else {
          detach(v);
        }
      }
      animateIn.erase(id);
    } else {
      touch(r);
    }
    kill(id);
  }

  void kill(int id) {
    liveFlags[id] = false;
    for (int k : kids[id]) {
      if (live(k)) kill(k);
    }
    kids[id].clear();
    text[id].reset();
    label[id].clear();
  }

  void frame(int id, float x, float y, float w, float h) {
    if (!live(id) && id != ROOT) return;
    ensure(id);
    if (id != ROOT && rowOf[id] == id) {
      if (fw[id] != w || fh[id] != h) touch(id);
    } else if (id != ROOT) {
      touch(rowOf[id]);
    }
    fx[id] = x;
    fy[id] = y;
    fw[id] = w;
    fh[id] = h;
  }

  static int grid(double value, bool up, bool down) {
    double whole = std::floor(value), fraction = value - whole;
    if (fraction < 0.0001) return (int)whole;
    if (fraction > 0.9999 || up) return (int)whole + 1;
    if (down) return (int)whole;
    return (int)whole + (fraction - 0.5 > -0.0001 ? 1 : 0);
  }

  static int size(double start, double size, bool isText) {
    if (isText && std::fabs(std::rint(size) - size) < 0.0001) return (int)std::rint(size);
    return grid(start + size, isText, false) - grid(start, false, isText);
  }

  void placeRows() {
    int y = 0;
    for (int r : rowOrder) {
      int h = grid(fh[r] * dpr, true, false);
      if (ph[r] != 0 && py[r] != y) {
        rowsMoved++;
        if (ph[r] != h) rowsMovedResized++;
        if (attached.count(r) != 0) movedIds.push_back(r);
      }
      py[r] = y;
      ph[r] = h;
      y += h;
    }
    rowsPx = y;
  }

  int collect(int id, int n) {
    for (int k : kids[id]) {
      if (!live(k)) continue;
      if (textKind[k] || paint[k] != 0) {
        if (n < 64) {
          scratch[n] = k;
          scratchText[n] = textKind[k];
          n++;
        }
      }
      n = collect(k, n);
    }
    return n;
  }

  uint64_t shapeOf(int n) const {
    uint64_t s = 1;
    for (int j = 0; j < n; j++) s = s * 3 + (scratchText[j] ? 1 : 2);
    return s;
  }

  RowItem *obtain(uint64_t shape, int n) {
    auto &q = pool[shape];
    if (!q.empty()) {
      RowItem *v = q.back();
      q.pop_back();
      return v;
    }
    created++;
    auto *v = qobject_cast<RowItem *>(rowComponent->create());
    if (v == nullptr) {
      say("row component: %s", qPrintable(rowComponent->errorString()));
      std::abort();
    }
    v->shape = shape;
    for (int j = 0; j < n; j++) {
      auto *c = qobject_cast<QQuickItem *>((scratchText[j] ? textComponent : boxComponent)->create());
      c->setParentItem(v);
      v->parts.push_back(c);
    }
    v->bound.assign(n, 0);
    v->roles.assign(n, -1);
    v->maxLines.assign(n, 1);
    v->textFormats.assign(n, 0);
    v->paints.assign(n, -1);
    v->radii.assign(n, -1);
    return v;
  }

  void setText(RowItem *v, int j, QQuickItem *c, const TextOut &t, float frameHeight) {
    if (v->roles[j] != t.role) {
      c->setProperty("font", roleFont(t.role));
      c->setProperty("color", QColor::fromRgba(ROLES[t.role].color));
      v->roles[j] = t.role;
    }
    if (v->maxLines[j] != t.maxLines) {
      c->setProperty("wrapMode", t.maxLines > 1 ? 4 : 0);
      c->setProperty("maximumLineCount", t.maxLines);
      v->maxLines[j] = t.maxLines;
    }
    uint64_t t0 = now();
    int format = t.styled.isEmpty() ? 0 : 4;
    if (v->textFormats[j] != format) {
      c->setProperty("textFormat", format);
      v->textFormats[j] = format;
    }
    c->setProperty("text", format == 0 ? t.text : t.styled);
    textSetNs += now() - t0;
    textSets++;
    qreal h = c->property("contentHeight").toReal();
    int lines = c->property("lineCount").toInt();
    bool truncated = c->property("truncated").toBool();
    bool heightDiffers = std::fabs(h - frameHeight) > 0.5, linesDiffer = lines != t.lines, elisionDiffers = truncated != t.elided;
    heightMismatch += heightDiffers;
    lineMismatch += linesDiffer;
    elisionMismatch += elisionDiffers;
    elidedTexts += t.elided;
    if ((heightDiffers || linesDiffer || elisionDiffers) && mismatchLogged < 8) {
      mismatchLogged++;
      say("text item differs: node %u role %d, width %.2f, frame height %.2f, QTextLayout height %.2f, %d lines, elided %d, Text item content height %.2f, %d lines, truncated %d: \"%s\"", t.node, t.role, c->width(), frameHeight, t.height, t.lines,
          t.elided ? 1 : 0, h, lines, truncated ? 1 : 0, qUtf8Printable(t.text.left(60)));
    }
  }

  void fill(RowItem *v, int r, int n) {
    uint64_t t0 = now();
    v->node = r;
    for (int j = 0; j < n; j++) {
      int id = scratch[j];
      float ax = 0, ay = 0;
      for (int k = id; k != r && k > 0; k = parentOf[k]) {
        ax += fx[k];
        ay += fy[k];
      }
      double x = ax * dpr, y = ay * dpr;
      bool isText = textKind[id];
      int lx = grid(x, false, isText), ly = grid(y, false, isText);
      int lr = lx + size(x, fw[id] * dpr, isText), lb = ly + size(y, fh[id] * dpr, isText);
      QQuickItem *c = v->parts[j];
      c->setPosition(QPointF(lx / dpr, ly / dpr));
      c->setSize(QSizeF((lr - lx) / dpr, (lb - ly) / dpr));
      if (isText) {
        const std::shared_ptr<TextOut> &t = text[id];
        if (t && v->bound[j] != t->serial) {
          setText(v, j, c, *t, (float)((lb - ly) / dpr));
          v->bound[j] = t->serial;
        }
      } else if (v->paints[j] != paint[id] || v->radii[j] != radius[id]) {
        c->setProperty("color", QColor::fromRgba(paintColor(paint[id])));
        c->setProperty("radius", (qreal)radius[id]);
        v->paints[j] = paint[id];
        v->radii[j] = radius[id];
      }
    }
    v->setLabel(label[r]);
    v->actions = actions[r];
    v->tapAction = tapAction[r];
    v->menuAction = longPress[r];
    v->setSize(QSizeF(list->width(), ph[r] / dpr));
    stats.fill(now() - t0);
  }

  void bind(RowItem *v, int r) {
    int n = collect(r, 0);
    if (shapeOf(n) != v->shape) {
      bool focused = v->hasActiveFocus();
      attached.erase(r);
      detach(v);
      attach(r, false);
      if (focused) {
        attached[r]->forceActiveFocus();
        say("focus kept on row %d, attached again for its new shape", r);
      }
      return;
    }
    fill(v, r, n);
  }

  void attach(int r, bool fadeIn) {
    int n = collect(r, 0);
    RowItem *v = obtain(shapeOf(n), n);
    fill(v, r, n);
    v->placeAtOnce("y", py[r] / dpr);
    v->placeAtOnce("opacity", fadeIn ? 0.0 : 1.0);
    v->setParentItem(content);
    v->setVisible(true);
    attached[r] = v;
    attachedCount++;
    if (fadeIn) {
      v->setProperty("opacity", 1.0);
      animating(FADE_MS);
    }
  }

  void detach(RowItem *v) {
    v->placeAtOnce("y", v->y());
    v->placeAtOnce("opacity", 1.0);
    v->setVisible(false);
    v->setParentItem(nullptr);
    pool[v->shape].push_back(v);
    recycled++;
  }

  void orderItems() {
    RowItem *previous = nullptr;
    for (int r : rowOrder) {
      auto it = attached.find(r);
      if (it == attached.end()) continue;
      if (previous != nullptr) it->second->stackAfter(previous);
      previous = it->second;
    }
  }

  void updateContentHeight() {
    size_t n = rowOrder.size();
    float rows = fh[ROOT];
    float average = n > 0 ? rows / (float)n : 80;
    double h = (rowsPx + std::lround(std::max<double>(0, count - (double)n) * average * dpr)) / dpr;
    if (h != contentHeight) {
      contentHeight = h;
      list->setProperty("contentHeight", h);
    }
  }

  size_t firstEndingAfter(int y) const {
    size_t lo = 0, hi = rowOrder.size();
    while (lo < hi) {
      size_t mid = (lo + hi) / 2;
      int r = rowOrder[mid];
      if (py[r] + ph[r] < y) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  void updateVisible() {
    int height = (int)std::lround(list->height() * dpr);
    if (height == 0 || rowOrder.empty()) return;
    int top = (int)std::lround(list->property("contentY").toDouble() * dpr);
    int from = top - height, to = top + 2 * height;
    for (auto it = attached.begin(); it != attached.end();) {
      int r = it->first;
      if (!live(r) || py[r] + ph[r] < from || py[r] > to) {
        RowItem *v = it->second;
        it = attached.erase(it);
        detach(v);
      } else {
        ++it;
      }
    }
    for (size_t i = firstEndingAfter(from); i < rowOrder.size(); i++) {
      int r = rowOrder[i];
      if (py[r] > to) break;
      if (live(r) && attached.count(r) == 0) attach(r, animateIn.count(r) != 0);
    }
    animateIn.clear();
    size_t bottom = firstEndingAfter(top + height);
    int wanted = std::min<int>(count, (int)rowOrder.size() + 40);
    if ((int)rowOrder.size() < count && bottom + 20 > rowOrder.size() && requestedTo < wanted) {
      requestedTo = wanted;
      simplex_stream_ev e = {{SIMPLEX_STREAM_EV_RANGE, (uint16_t)sizeof(simplex_stream_ev), (uint32_t)ROOT}, 0, (uint32_t)wanted};
      simplex_stream_event(STREAM, &e, sizeof e);
    }
  }

  QQuickWindow *window;
  QQuickItem *list, *content;
  qreal dpr;
  QQmlComponent *rowComponent, *textComponent, *boxComponent;
  std::vector<bool> liveFlags, textKind;
  std::vector<int> parentOf, rowOf, paint, actions, tapAction, longPress, py, ph;
  std::vector<float> fx, fy, fw, fh, radius;
  std::vector<std::vector<int>> kids;
  std::vector<std::shared_ptr<TextOut>> text;
  std::vector<QString> label;
  std::vector<int> rowOrder;
  int count = 0, requestedTo = 0;
  std::unordered_map<int, RowItem *> attached;
  std::unordered_map<uint64_t, std::vector<RowItem *>> pool;
  std::unordered_set<int> animateIn, still, touchedSet;
  std::vector<int> touched, movedIds;
  int rowsPx = 0, rowsMoved = 0, rowsMovedResized = 0, created = 0, recycled = 0, attachedCount = 0;
  int textSets = 0, heightMismatch = 0, lineMismatch = 0, elisionMismatch = 0, elidedTexts = 0, mismatchLogged = 0, movesAnimated = 0, movesAtOnce = 0, movesStill = 0, movesInterrupting = 0;
  double contentHeight = -1;
  uint64_t textSetNs = 0;
  int scratch[64];
  bool scratchText[64];
  bool firstApplied = false;
  uint64_t tapNs = 0;
  int tapRow = 0;
  const char *tapKind = "";
  QObject *menu = nullptr;
  QQuickItem *menuBox = nullptr;
  int menuNode = 0;

 public:
  uint64_t started = 0;
};

void RowItem::tapped() {
  theMount->input(this, SIMPLEX_STREAM_EV_TAP, tapAction, "tap");
}

void RowItem::contextMenu(qreal x, qreal y) {
  theMount->openMenu(this, x, y, "the right button", false);
}

void RowItem::keyPressEvent(QKeyEvent *event) {
  bool menuKey = event->key() == Qt::Key_Menu, shiftF10 = event->key() == Qt::Key_F10 && (event->modifiers() & Qt::ShiftModifier) != 0;
  if (menuKey || shiftF10) {
    theMount->openMenu(this, width() / 2, height() / 2, menuKey ? "the menu key" : "Shift+F10", true);
    event->accept();
    return;
  }
  QQuickItem::keyPressEvent(event);
}

void RowAccessible::doAction(const QString &name) {
  if (name == pressAction()) {
    theMount->input(row(), SIMPLEX_STREAM_EV_TAP, row()->tapAction, "accessibility press");
    return;
  }
  for (int k = 0; k < 3; k++) {
    if (name == QLatin1String(ACTION_NAMES[k]) && (row()->actions & (1 << k)) != 0) {
      theMount->input(row(), SIMPLEX_STREAM_EV_ACTION, 1 << k, ACTION_KINDS[k]);
      return;
    }
  }
}

void Mount::apply(const Batch &b) {
  uint64_t start = now();
  const std::vector<int32_t> &o = b.ops;
  int frames = 0, bound = 0, setsBefore = textSets;
  uint64_t textNsBefore = textSetNs;
  auto f = [](int32_t bits) {
    float v;
    std::memcpy(&v, &bits, sizeof v);
    return v;
  };
  for (size_t i = 0; i < o.size();) {
    switch (o[i]) {
      case OP_CREATE:
        create(o[i + 1], o[i + 2], o[i + 3], o[i + 4]);
        i += 5;
        break;
      case OP_DROP:
        drop(o[i + 1], o[i + 2]);
        i += 3;
        break;
      case OP_MOVE:
        if (o[i + 2] == 0) {
          still.insert(o[i + 1]);
        } else if (live(o[i + 1]) && attached.count(o[i + 1]) == 0) {
          animateIn.insert(o[i + 1]);
        }
        i += 3;
        break;
      case OP_FRAME:
        frame(o[i + 1], f(o[i + 2]), f(o[i + 3]), f(o[i + 4]), f(o[i + 5]));
        frames++;
        i += 6;
        break;
      case OP_CHILDREN: {
        int id = o[i + 1], n = o[i + 2];
        std::vector<int> c(o.begin() + (long)i + 3, o.begin() + (long)i + 3 + n);
        if (id == ROOT) {
          rowOrder = std::move(c);
        } else if (live(id)) {
          kids[id] = std::move(c);
          touch(rowOf[id]);
        }
        i += 3 + (size_t)n;
        break;
      }
      case OP_PAINT: {
        int id = o[i + 1];
        if (live(id)) {
          paint[id] = o[i + 2];
          radius[id] = f(o[i + 3]);
          touch(rowOf[id]);
        }
        i += 4;
        break;
      }
      case OP_A11Y: {
        int id = o[i + 1];
        if (live(id)) {
          actions[id] = o[i + 3];
          touch(rowOf[id]);
        }
        i += 4;
        break;
      }
      case OP_INPUT:
        if (live(o[i + 1])) {
          tapAction[o[i + 1]] = o[i + 2];
          longPress[o[i + 1]] = o[i + 3];
          touch(rowOf[o[i + 1]]);
        }
        i += 4;
        break;
      case OP_LIST:
        count = o[i + 2];
        i += 5;
        break;
      default:
        say("mount: unknown op %d at %zu", o[i], i);
        return;
    }
  }
  for (const std::shared_ptr<TextOut> &t : b.texts) {
    if (live((int)t->node)) {
      text[t->node] = t;
      touch(rowOf[t->node]);
    }
  }
  bool tapAnswered = false;
  for (const auto &l : b.labels) {
    int id = (int)l.first;
    if (live(id)) {
      label[id] = l.second;
      touch(rowOf[id]);
      tapAnswered |= id == tapRow && tapNs != 0;
    }
  }
  placeRows();
  uint64_t ops = now();
  for (int r : touched) {
    auto it = attached.find(r);
    if (it != attached.end() && live(r)) {
      bind(it->second, r);
      bound++;
    }
  }
  touched.clear();
  touchedSet.clear();
  uint64_t binds = now();
  for (int r : movedIds) {
    auto it = attached.find(r);
    if (it == attached.end()) continue;
    RowItem *v = it->second;
    if (still.count(r) != 0) {
      v->placeAtOnce("y", py[r] / dpr);
      movesStill++;
      continue;
    }
    uint64_t t = now();
    if (t < v->moveUntil) movesInterrupting++;
    v->moveUntil = t + MOVE_MS * MS;
    v->setProperty("y", py[r] / dpr);
    if (std::fabs(v->y() - py[r] / dpr) > 0.01) {
      movesAnimated++;
    } else {
      movesAtOnce++;
    }
    animating(MOVE_MS);
  }
  movedIds.clear();
  still.clear();
  uint64_t moves = now();
  updateContentHeight();
  updateVisible();
  orderItems();
  uint64_t end = now();
  lastApplyEnd = end;
  stats.block(b, frames, bound, textSets - setsBefore, textSetNs - textNsBefore, start, ops, binds, moves, end);
  stats.applied(b.take);
  if (tapAnswered) {
    say("%s to applied: %.2f ms", tapKind, (end - tapNs) / 1e6);
    tapNs = 0;
  }
  if (!firstApplied) {
    firstApplied = true;
    say("open: first block applied %.2f ms after start", (end - started) / 1e6);
  }
}

struct Node {
  bool live = false, dirty = false, shown = false;
  uint8_t kind = 0;
  float x = 0, y = 0, w = 0, h = 0;
  uint32_t parent = 0;
  uint64_t key = 0;
  std::vector<uint32_t> kids;
  int32_t role = 0, maxLines = 0;
};

struct TextEntry {
  QString text, styled;
  QList<QTextLayout::FormatRange> formats;
  int role = 0, maxLines = 1;
  int pending = -1;
  bool fresh = true;
};

class LayoutThread {
 public:
  LayoutThread(Mount *mount, float widthDp, qreal dpr) : mount(mount), widthDp(widthDp), pixelDp((float)(1 / dpr)) {}

  void start() { thread = std::thread([this] { run(); }); }

  void stop() {
    stopping = true;
    if (thread.joinable()) thread.join();
  }

  void report() {
    static const char *names[SIMPLEX_STREAM_OPS] = {"NOP", "NODE_NEW", "NODE_MOVE", "NODE_DROP", "STYLE", "PAINT", "TEXT", "A11Y", "INPUT", "FIELD", "HINT", "LIST"};
    std::string line = "records applied in " + std::to_string(blocks.load()) + " blocks, " + std::to_string(recordsTotal.load()) + " records:";
    for (int i = 1; i < SIMPLEX_STREAM_OPS; i++) line += std::string(" ") + names[i] + "=" + std::to_string(opCounts[i].load());
    say("%s", line.c_str());
    say("layout errors %u, qt warnings %d", layoutErrors.load(), qtWarnings.load());
    say("frames listed as changed by the engine: emitted %llu, within a quarter pixel of the emitted frame %llu", (unsigned long long)framesEmitted.load(), (unsigned long long)framesWithinPixel.load());
  }

 private:
  static SimplexLayoutTextMetrics measureCallback(void *ctx, int64_t textId, float maxWidth, SimplexLayoutWidthMode mode, float, SimplexLayoutDirection) {
    return static_cast<LayoutThread *>(ctx)->measure((uint32_t)textId, maxWidth, mode);
  }

  void check(SimplexLayoutResult r) {
    if (r != SIMPLEX_LAYOUT_OK) layoutErrors++;
  }

  bool live(uint32_t id) const { return id < nodes.size() && nodes[id].live; }

  void ensure(uint32_t id) {
    if (id < nodes.size()) return;
    size_t n = std::max<size_t>(1024, nodes.size());
    while (n <= id) n *= 2;
    nodes.resize(n);
  }

  void push(int32_t v) { ops.push_back(v); }

  static int32_t bits(float f) {
    int32_t i;
    std::memcpy(&i, &f, sizeof i);
    return i;
  }

  void markDirty(uint32_t id) {
    if (nodes[id].dirty) return;
    nodes[id].dirty = true;
    dirty.push_back(id);
  }

  bool before(uint32_t a, uint32_t b) const { return nodes[a].key < nodes[b].key || (nodes[a].key == nodes[b].key && a < b); }

  void kidAdd(uint32_t p, uint32_t id) {
    std::vector<uint32_t> &k = nodes[p].kids;
    auto at = std::lower_bound(k.begin(), k.end(), id, [this](uint32_t x, uint32_t y) { return before(x, y); });
    k.insert(at, id);
    markDirty(p);
  }

  void kidRemove(uint32_t p, uint32_t id) {
    std::vector<uint32_t> &k = nodes[p].kids;
    auto at = std::find(k.begin(), k.end(), id);
    if (at == k.end()) return;
    k.erase(at);
    markDirty(p);
  }

  void killNode(uint32_t id) {
    Node &x = nodes[id];
    for (uint32_t k : x.kids) killNode(k);
    if (x.kind == SIMPLEX_STREAM_KIND_TEXT) texts.erase(id);
    x.kids.clear();
    x.live = false;
  }

  void textStyle(uint32_t id) {
    TextEntry &e = texts[id];
    e.role = nodes[id].role >= 0 && nodes[id].role < NROLES ? nodes[id].role : 0;
    e.maxLines = nodes[id].maxLines > 0 ? nodes[id].maxLines : 1;
    e.fresh = true;
    check(simplex_layout_text_changed(tree, id));
  }

  void applyStyle(uint32_t id, const simplex_stream_style_rec *s) {
    SimplexLayoutValue v = {s->unit == SIMPLEX_STREAM_U_PERCENT ? SIMPLEX_LAYOUT_PERCENT : s->unit == SIMPLEX_STREAM_U_AUTO ? SIMPLEX_LAYOUT_AUTO : SIMPLEX_LAYOUT_POINTS, s->value};
    SimplexLayoutEdge edge = (SimplexLayoutEdge)s->edge;
    switch (s->prop) {
      case SIMPLEX_STREAM_S_DIRECTION:
        check(simplex_layout_style_enum(tree, id, SIMPLEX_LAYOUT_S_FLEX_DIRECTION, (int32_t)s->value));
        break;
      case SIMPLEX_STREAM_S_JUSTIFY:
        check(simplex_layout_style_enum(tree, id, SIMPLEX_LAYOUT_S_JUSTIFY, (int32_t)s->value));
        break;
      case SIMPLEX_STREAM_S_ALIGN_ITEMS:
        check(simplex_layout_style_enum(tree, id, SIMPLEX_LAYOUT_S_ALIGN_ITEMS, (int32_t)s->value));
        break;
      case SIMPLEX_STREAM_S_ALIGN_SELF:
        check(simplex_layout_style_enum(tree, id, SIMPLEX_LAYOUT_S_ALIGN_SELF, (int32_t)s->value));
        break;
      case SIMPLEX_STREAM_S_GROW:
        check(simplex_layout_style_float(tree, id, SIMPLEX_LAYOUT_S_GROW, s->value));
        break;
      case SIMPLEX_STREAM_S_SHRINK:
        check(simplex_layout_style_float(tree, id, SIMPLEX_LAYOUT_S_SHRINK, s->value));
        break;
      case SIMPLEX_STREAM_S_WIDTH:
        check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, v));
        break;
      case SIMPLEX_STREAM_S_HEIGHT:
        check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, v));
        break;
      case SIMPLEX_STREAM_S_MIN_WIDTH:
        check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_MIN_WIDTH, SIMPLEX_LAYOUT_EDGE_ALL, v));
        break;
      case SIMPLEX_STREAM_S_MIN_HEIGHT:
        check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_MIN_HEIGHT, SIMPLEX_LAYOUT_EDGE_ALL, v));
        break;
      case SIMPLEX_STREAM_S_MARGIN:
        check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_MARGIN, edge, v));
        break;
      case SIMPLEX_STREAM_S_PADDING:
        check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_PADDING, edge, v));
        break;
      case SIMPLEX_STREAM_S_GAP:
        check(simplex_layout_style_value(tree, id, SIMPLEX_LAYOUT_S_GAP, SIMPLEX_LAYOUT_EDGE_ALL, v));
        break;
      case SIMPLEX_STREAM_S_TEXT_ROLE:
        nodes[id].role = (int32_t)s->value;
        textStyle(id);
        break;
      case SIMPLEX_STREAM_S_MAX_LINES:
        nodes[id].maxLines = (int32_t)s->value;
        textStyle(id);
        break;
      default:
        layoutErrors++;
    }
  }

  void applyText(const simplex_stream_block *b, uint32_t id, const simplex_stream_text_rec *t) {
    const char *p = simplex_stream_pool(b, t->off);
    TextEntry &e = texts[id];
    e.text = QString::fromUtf8(p, (qsizetype)t->len);
    e.formats.clear();
    std::vector<Span> spans;
    const simplex_stream_run *r = (const simplex_stream_run *)simplex_stream_pool(b, t->runsOff);
    for (uint32_t i = 0; i < t->runCount; i++) {
      int s = utf16At(p, t->len, r[i].start), end = std::min<int>((int)e.text.size(), utf16At(p, t->len, r[i].end));
      if (s >= end) continue;
      spans.push_back({s, end, r[i].style, r[i].role});
      QTextLayout::FormatRange range;
      range.start = s;
      range.length = end - s;
      if ((r[i].style & SIMPLEX_STREAM_RUN_BOLD) != 0) range.format.setFontWeight(QFont::Bold);
      if ((r[i].style & SIMPLEX_STREAM_RUN_ITALIC) != 0) range.format.setFontItalic(true);
      if (r[i].role == 1) range.format.setForeground(QColor::fromRgba(PRIMARY));
      e.formats.push_back(range);
    }
    e.styled = spans.empty() ? QString() : styledText(e.text, spans);
    e.fresh = true;
    check(simplex_layout_text_changed(tree, id));
  }

  SimplexLayoutTextMetrics measure(uint32_t id, float maxWidth, SimplexLayoutWidthMode mode) {
    uint64_t t0 = now();
    measures++;
    SimplexLayoutTextMetrics m = {};
    auto it = texts.find(id);
    if (it == texts.end()) return m;
    TextEntry &e = it->second;
    bool bounded = mode != SIMPLEX_LAYOUT_UNBOUNDED && std::isfinite(maxWidth);
    QFont font = roleFont(e.role);
    QTextLayout tl(e.text, font);
    tl.setFormats(e.formats);
    QTextOption option;
    option.setWrapMode(e.maxLines > 1 ? QTextOption::WrapAtWordBoundaryOrAnywhere : QTextOption::NoWrap);
    option.setUseDesignMetrics(true);
    tl.setTextOption(option);
    qreal lineWidth = bounded && e.maxLines > 1 ? (qreal)maxWidth : 1e6;
    qreal y = 0, longest = 0, first = 0, lastBaseline = 0, lastEnd = 0;
    int lines = 0, consumed = 0;
    tl.beginLayout();
    while (lines < e.maxLines) {
      QTextLine line = tl.createLine();
      if (!line.isValid()) break;
      line.setLineWidth(lineWidth);
      line.setPosition(QPointF(0, y));
      if (lines == 0) first = line.ascent();
      lastBaseline = y + line.ascent();
      lastEnd = line.naturalTextWidth();
      longest = std::max(longest, line.naturalTextWidth());
      consumed = line.textStart() + line.textLength();
      y += line.height();
      lines++;
    }
    tl.endLayout();
    bool elided = e.maxLines > 1 ? consumed < e.text.size() : bounded && longest > (qreal)maxWidth + 0.01;
    if (lines == 0) {
      QFontMetricsF fm(font);
      y = fm.height();
      first = lastBaseline = fm.ascent();
      lines = 1;
    }
    float width = mode == SIMPLEX_LAYOUT_EXACTLY ? maxWidth : bounded ? std::min<float>(maxWidth, (float)std::ceil(longest)) : (float)std::ceil(longest);
    m.width = width;
    m.height = (float)y;
    m.firstBaseline = (float)first;
    m.lastBaseline = (float)lastBaseline;
    m.lastLineEnd = std::min<float>((float)lastEnd, width);
    m.longestLine = (float)longest;
    m.lineCount = lines;
    m.direction = SIMPLEX_LAYOUT_LTR;
    if (e.fresh) {
      e.fresh = false;
      e.pending = (int)pendingTexts.size();
      auto out = std::make_shared<TextOut>();
      out->serial = ++serial;
      out->node = id;
      out->role = e.role;
      out->maxLines = e.maxLines;
      out->text = e.text;
      out->styled = e.styled;
      pendingTexts.push_back(out);
    }
    if (e.pending >= 0) {
      pendingTexts[(size_t)e.pending]->height = m.height;
      pendingTexts[(size_t)e.pending]->lines = lines;
      pendingTexts[(size_t)e.pending]->elided = elided;
    }
    measureNs += now() - t0;
    return m;
  }

  void applyBlock(const simplex_stream_block *b, uint32_t *records) {
    for (const simplex_stream_rec *r = simplex_stream_first(b); r != nullptr; r = simplex_stream_next(b, r)) {
      if (r->op == SIMPLEX_STREAM_NOP) continue;
      (*records)++;
      if (r->op < SIMPLEX_STREAM_OPS) opCounts[r->op]++;
      uint32_t id = r->node;
      if (r->op != SIMPLEX_STREAM_NODE_NEW && !live(id)) continue;
      switch (r->op) {
        case SIMPLEX_STREAM_NODE_NEW: {
          const auto *n = (const simplex_stream_new_rec *)r;
          ensure(id);
          Node &x = nodes[id];
          x = Node();
          x.live = true;
          x.kind = (uint8_t)n->kind;
          x.parent = n->parent;
          x.key = n->key;
          check(n->kind == SIMPLEX_STREAM_KIND_TEXT ? simplex_layout_text(tree, id, id) : simplex_layout_box(tree, id));
          if (live(n->parent)) kidAdd(n->parent, id);
          push(OP_CREATE);
          push((int32_t)id);
          push(n->kind);
          push((int32_t)n->parent);
          push(n->animation);
          break;
        }
        case SIMPLEX_STREAM_NODE_MOVE: {
          const auto *m = (const simplex_stream_move_rec *)r;
          Node &x = nodes[id];
          if (live(x.parent)) kidRemove(x.parent, id);
          x.parent = m->parent;
          x.key = m->key;
          if (live(m->parent)) kidAdd(m->parent, id);
          push(OP_MOVE);
          push((int32_t)id);
          push(m->animation);
          break;
        }
        case SIMPLEX_STREAM_NODE_DROP: {
          if (live(nodes[id].parent)) kidRemove(nodes[id].parent, id);
          check(simplex_layout_remove(tree, id));
          killNode(id);
          push(OP_DROP);
          push((int32_t)id);
          push(((const simplex_stream_drop_rec *)r)->animation);
          break;
        }
        case SIMPLEX_STREAM_STYLE:
          applyStyle(id, (const simplex_stream_style_rec *)r);
          break;
        case SIMPLEX_STREAM_PAINT: {
          const auto *p = (const simplex_stream_paint_rec *)r;
          push(OP_PAINT);
          push((int32_t)id);
          push(p->background);
          push(bits(p->radius));
          break;
        }
        case SIMPLEX_STREAM_TEXT:
          applyText(b, id, (const simplex_stream_text_rec *)r);
          break;
        case SIMPLEX_STREAM_A11Y: {
          const auto *a = (const simplex_stream_a11y_rec *)r;
          pendingLabels.emplace_back(id, QString::fromUtf8(simplex_stream_pool(b, a->labelOff), (qsizetype)a->labelLen));
          push(OP_A11Y);
          push((int32_t)id);
          push(a->role);
          push(a->actions);
          break;
        }
        case SIMPLEX_STREAM_INPUT: {
          const auto *in = (const simplex_stream_input_rec *)r;
          push(OP_INPUT);
          push((int32_t)id);
          push((int32_t)in->tap);
          push((int32_t)in->longPress);
          break;
        }
        case SIMPLEX_STREAM_LIST: {
          const auto *l = (const simplex_stream_list_rec *)r;
          push(OP_LIST);
          push((int32_t)id);
          push((int32_t)l->count);
          push((int32_t)l->from);
          push((int32_t)l->to);
          break;
        }
      }
    }
  }

  void flushChildren() {
    for (uint32_t id : dirty) {
      Node &x = nodes[id];
      x.dirty = false;
      if (!x.live) continue;
      check(simplex_layout_set_children(tree, id, x.kids.data(), (int32_t)x.kids.size()));
      push(OP_CHILDREN);
      push((int32_t)id);
      push((int32_t)x.kids.size());
      for (uint32_t k : x.kids) push((int32_t)k);
    }
    dirty.clear();
  }

  void layoutEmit() {
    if (!live(ROOT)) return;
    check(simplex_layout_layout(tree, ROOT, widthDp, INFINITY, SIMPLEX_LAYOUT_LTR));
    int32_t n = simplex_layout_changed(tree, nullptr, 0);
    if ((int32_t)changed.size() < n) changed.resize((size_t)n * 2);
    n = simplex_layout_changed(tree, changed.data(), (int32_t)changed.size());
    for (int32_t i = 0; i < n; i++) {
      SimplexLayoutFrame f;
      if (simplex_layout_frame(tree, changed[i], &f) != SIMPLEX_LAYOUT_OK) continue;
      Node &x = nodes[changed[i]];
      float eps = pixelDp / 4;
      if (x.shown && std::fabs(f.x - x.x) < eps && std::fabs(f.y - x.y) < eps && std::fabs(f.width - x.w) < eps && std::fabs(f.height - x.h) < eps) {
        framesWithinPixel++;
        continue;
      }
      x.shown = true;
      x.x = f.x;
      x.y = f.y;
      x.w = f.width;
      x.h = f.height;
      framesEmitted++;
      push(OP_FRAME);
      push((int32_t)changed[i]);
      push(bits(f.x));
      push(bits(f.y));
      push(bits(f.width));
      push(bits(f.height));
    }
  }

  void run() {
    tree = simplex_layout_tree_new(measureCallback, this, POINT_SCALE_UNROUNDED);
    uint32_t s = STREAM;
    while (!stopping) {
      if (!simplex_stream_wait(&s, 1, 100 * (int64_t)MS)) continue;
      simplex_stream_block *b = simplex_stream_take(STREAM);
      if (b == nullptr) continue;
      auto batch = std::make_shared<Batch>();
      batch->take = now();
      batch->bytes = b->used + b->poolUsed;
      batch->seq = b->seq;
      batch->opened = b->opened;
      ops.clear();
      measures = 0;
      measureNs = 0;
      uint32_t records = 0;
      applyBlock(b, &records);
      simplex_stream_return(b);
      flushChildren();
      batch->applied = now();
      layoutEmit();
      batch->laidOut = now();
      blocks++;
      recordsTotal += records;
      batch->records = records;
      batch->measures = measures;
      batch->measureNs = measureNs;
      batch->ops = ops;
      batch->texts = std::move(pendingTexts);
      batch->labels = std::move(pendingLabels);
      pendingTexts.clear();
      pendingLabels.clear();
      for (const std::shared_ptr<TextOut> &t : batch->texts) {
        auto e = texts.find(t->node);
        if (e != texts.end()) e->second.pending = -1;
      }
      batch->posted = now();
      Mount *m = mount;
      QMetaObject::invokeMethod(mount, [m, batch] { m->apply(*batch); }, Qt::QueuedConnection);
    }
    simplex_gen_stop();
  }

  Mount *mount;
  float widthDp, pixelDp;
  std::thread thread;
  std::atomic<bool> stopping{false};
  SimplexLayoutTree *tree = nullptr;
  std::vector<Node> nodes;
  std::vector<uint32_t> dirty;
  std::vector<int32_t> ops;
  std::vector<SimplexLayoutNode> changed;
  std::unordered_map<uint32_t, TextEntry> texts;
  std::vector<std::shared_ptr<TextOut>> pendingTexts;
  std::vector<std::pair<uint32_t, QString>> pendingLabels;
  uint64_t serial = 0, measureNs = 0;
  uint32_t measures = 0;
  std::atomic<uint32_t> opCounts[SIMPLEX_STREAM_OPS] = {}, blocks{0}, layoutErrors{0};
  std::atomic<uint64_t> recordsTotal{0}, framesEmitted{0}, framesWithinPixel{0};
};

void genLog(const char *line) {
  logLine(line);
}

void command(uint32_t cmd) {
  simplex_stream_ev e = {{SIMPLEX_STREAM_EV_COMMAND, (uint16_t)sizeof(simplex_stream_ev), 0}, cmd, 0};
  simplex_stream_event(STREAM, &e, sizeof e);
}

void memoryReport(const char *when) {
#ifdef _WIN32
  PROCESS_MEMORY_COUNTERS_EX pmc = {};
  pmc.cb = sizeof pmc;
  if (GetProcessMemoryInfo(GetCurrentProcess(), (PROCESS_MEMORY_COUNTERS *)&pmc, sizeof pmc)) {
    say("memory %s: working set %zu kB, peak working set %zu kB, private %zu kB", when, (size_t)(pmc.WorkingSetSize / 1024), (size_t)(pmc.PeakWorkingSetSize / 1024), (size_t)(pmc.PrivateUsage / 1024));
  }
#else
  QFile f(QStringLiteral("/proc/self/status"));
  if (!f.open(QIODevice::ReadOnly)) return;
  QStringList kept;
  for (const QByteArray &l : f.readAll().split('\n')) {
    if (l.startsWith("VmRSS") || l.startsWith("VmHWM") || l.startsWith("RssAnon") || l.startsWith("RssFile")) kept << QString::fromLatin1(l.simplified());
  }
  say("memory %s: %s", when, qPrintable(kept.join(QLatin1String(", "))));
#endif
}

class Scenario : public QObject {
 public:
  Scenario(QQuickWindow *window, QQuickItem *list, Mount *mount, LayoutThread *layout, QString out, int hold) : window(window), list(list), mount(mount), layout(layout), out(std::move(out)), hold(hold) {}

  void begin() {
    stats.phase("open");
    at(4000, [this] { fling(); });
  }

 private:
  void at(int ms, std::function<void()> step) { QTimer::singleShot(ms, this, std::move(step)); }

  void flick(double velocity, int remaining, std::function<void()> next) {
    QMetaObject::invokeMethod(list, "flick", Q_ARG(qreal, 0), Q_ARG(qreal, velocity));
    at(1500, [this, velocity, remaining, next] {
      say("flick %+.0f px/s done, contentY %.0f", velocity, list->property("contentY").toDouble());
      if (remaining > 1) {
        flick(velocity, remaining - 1, next);
      } else {
        next();
      }
    });
  }

  void fling() {
    stats.phase("fling");
    flick(-4000, 6, [this] { flick(4000, 6, [this] { at(1000, [this] { burst(); }); }); });
  }

  void burst() {
    stats.phase("burst");
    command(GEN_CMD_BURST);
    at(4000, [this] { churn(); });
  }

  void churn() {
    stats.phase("churn");
    command(GEN_CMD_CHURN);
    at(7000, [this] { top(); });
  }

  void top() {
    stats.phase("tap");
    list->setProperty("contentY", 0.0);
    at(2000, [this] { tap(); });
  }

  void tap() {
    tapIndex = mount->firstVisibleIndex();
    RowItem *v = mount->row(tapIndex);
    if (v == nullptr) {
      say("tap target: none");
    } else {
      QPointF p = v->mapToScene(QPointF(v->width() / 2, v->height() / 2));
      say("tap target %.0f %.0f row %d at index %d", p.x(), p.y(), v->node, tapIndex);
      QMouseEvent press(QEvent::MouseButtonPress, p, p, window->mapToGlobal(p), Qt::LeftButton, Qt::LeftButton, Qt::NoModifier);
      QCoreApplication::sendEvent(window, &press);
      QMouseEvent release(QEvent::MouseButtonRelease, p, p, window->mapToGlobal(p), Qt::LeftButton, Qt::NoButton, Qt::NoModifier);
      QCoreApplication::sendEvent(window, &release);
    }
    at(2000, [this] { a11y(); });
  }

  void a11y() {
    stats.phase("a11y");
    int index = tapIndex >= 0 ? tapIndex + 1 : 1;
    RowItem *v = mount->row(index);
    QAccessibleInterface *i = v != nullptr ? QAccessible::queryAccessibleInterface(v) : nullptr;
    QAccessibleActionInterface *a = i != nullptr ? i->actionInterface() : nullptr;
    if (a != nullptr && a->actionNames().contains(QLatin1String("Mark read"))) {
      a->doAction(QStringLiteral("Mark read"));
      say("accessibility action Mark read on the row at index %d: performed on row %d", index, v->node);
    } else {
      say("accessibility action Mark read on the row at index %d: no row with the action", index);
    }
    at(2000, [this] { focus(0); });
  }

  void focus(int k) {
    if (k == 0) stats.phase("focus");
    if (k < 5) {
      int index = mount->firstVisibleIndex() + k;
      RowItem *v = mount->row(index);
      if (k == 0 && v != nullptr) {
        v->forceActiveFocus();
      } else {
        QKeyEvent press(QEvent::KeyPress, Qt::Key_Tab, Qt::NoModifier), release(QEvent::KeyRelease, Qt::Key_Tab, Qt::NoModifier);
        QCoreApplication::sendEvent(window, &press);
        QCoreApplication::sendEvent(window, &release);
      }
      auto *focused = qobject_cast<RowItem *>(window->activeFocusItem());
      say("focus %s: the row at index %d is row %d; the focused row is %d, window active %d, label \"%s\"", k == 0 ? "set" : "moved by Tab", index, v != nullptr ? v->node : -1, focused != nullptr ? focused->node : -1, window->isActive() ? 1 : 0,
          focused != nullptr ? qUtf8Printable(focused->label()) : "");
      at(300, [this, k] { focus(k + 1); });
      return;
    }
    at(1000, [this] { menu(); });
  }

  void key(Qt::Key k, Qt::KeyboardModifiers m = Qt::NoModifier) {
    QKeyEvent press(QEvent::KeyPress, k, m), release(QEvent::KeyRelease, k, m);
    QCoreApplication::sendEvent(window, &press);
    QCoreApplication::sendEvent(window, &release);
  }

  void closeMenu(std::function<void()> next) {
    key(Qt::Key_Escape);
    at(400, [this, next] {
      mount->menuReport("after Escape");
      if (mount->menuOpened()) {
        mount->menuClose();
        say("context menu closed by close()");
      }
      at(300, next);
    });
  }

  void menu() {
    stats.phase("menu");
    key(Qt::Key_Menu);
    at(400, [this] {
      mount->menuReport("after the menu key");
      closeMenu([this] { menuByButton(); });
    });
  }

  void menuByButton() {
    RowItem *v = mount->row(mount->firstVisibleIndex() + 1);
    if (v == nullptr) {
      say("context menu by the right button: no row");
      menuByShiftF10();
      return;
    }
    QPointF p = v->mapToScene(QPointF(v->width() / 2, v->height() / 2));
    QMouseEvent press(QEvent::MouseButtonPress, p, p, window->mapToGlobal(p), Qt::RightButton, Qt::RightButton, Qt::NoModifier);
    QCoreApplication::sendEvent(window, &press);
    QMouseEvent release(QEvent::MouseButtonRelease, p, p, window->mapToGlobal(p), Qt::RightButton, Qt::NoButton, Qt::NoModifier);
    QCoreApplication::sendEvent(window, &release);
    at(400, [this] {
      mount->menuReport("after the right button");
      closeMenu([this] { menuByKeys(); });
    });
  }

  void menuByKeys() {
    int first = mount->firstVisibleIndex();
    RowItem *v = nullptr;
    for (int k : {2, 3, 5, 6, 7}) {
      RowItem *r = mount->row(first + k);
      if (r != nullptr && r->label().contains(QStringLiteral(" unread, "))) {
        v = r;
        break;
      }
    }
    if (v == nullptr) {
      say("context menu by keys: no unread row");
      menuByShiftF10();
      return;
    }
    v->forceActiveFocus();
    key(Qt::Key_Menu);
    at(400, [this] {
      mount->menuReport("after the menu key on an unread row");
      key(Qt::Key_Down);
      at(300, [this] {
        mount->menuReport("after Down");
        key(Qt::Key_Return);
        at(600, [this] {
          mount->menuReport("after Return");
          at(300, [this] { menuByShiftF10(); });
        });
      });
    });
  }

  void menuByShiftF10() {
    RowItem *v = mount->row(mount->firstVisibleIndex() + 4);
    if (v != nullptr) v->forceActiveFocus();
    key(Qt::Key_F10, Qt::ShiftModifier);
    at(400, [this] {
      mount->menuReport("after Shift+F10");
      if (hold > 0) {
        at(400, [this] { idle(); });
        return;
      }
      mount->menuPress(QStringLiteral("Mark read"));
      at(600, [this] {
        mount->menuReport("after Mark read");
        at(400, [this] { idle(); });
      });
    });
  }

  void idle() {
    stats.phase("idle");
    QImage shot = window->grabWindow();
    shot.save(out + QStringLiteral("/screen.png"));
    say("screenshot %dx%d", shot.width(), shot.height());
    at(2000, [this] { report(); });
  }

  void report() {
    stats.phase("end");
    mount->report();
    layout->report();
    command(GEN_CMD_REPORT);
    memoryReport("at the end");
    at(500, [this] {
      QFile ready(out + QStringLiteral("/ready"));
      if (ready.open(QIODevice::WriteOnly)) ready.close();
      say("ready, hold %d s", hold);
      holdUntil = now() + (uint64_t)hold * 1000 * MS;
      waitDone();
    });
  }

  void waitDone() {
    if (QFile::exists(out + QStringLiteral("/done")) || now() >= holdUntil) {
      say("done");
      QCoreApplication::quit();
      return;
    }
    at(200, [this] { waitDone(); });
  }

  QQuickWindow *window;
  QQuickItem *list;
  Mount *mount;
  LayoutThread *layout;
  QString out;
  int hold;
  int tapIndex = -1;
  uint64_t holdUntil = 0;
};

const char *apiName(QSGRendererInterface::GraphicsApi api) {
  switch (api) {
    case QSGRendererInterface::Software:
      return "software";
    case QSGRendererInterface::OpenGL:
      return "OpenGL";
    case QSGRendererInterface::Direct3D11:
      return "Direct3D 11";
    case QSGRendererInterface::Direct3D12:
      return "Direct3D 12";
    case QSGRendererInterface::Vulkan:
      return "Vulkan";
    case QSGRendererInterface::Metal:
      return "Metal";
    default:
      return "other";
  }
}

}  // namespace

int main(int argc, char **argv) {
  uint64_t started = now();
  QGuiApplication app(argc, argv);
  QGuiApplication::setApplicationName(QStringLiteral("simplex_qt_spike"));
  QStringList args = QGuiApplication::arguments();
  QString out = QStringLiteral("."), pass = QStringLiteral("pass");
  int hold = 0;
  for (int i = 1; i + 1 < args.size(); i++) {
    if (args[i] == QLatin1String("--out")) out = args[i + 1];
    if (args[i] == QLatin1String("--pass")) pass = args[i + 1];
    if (args[i] == QLatin1String("--hold")) hold = args[i + 1].toInt();
  }
  bool animator = args.contains(QStringLiteral("--animator"));
  QDir().mkpath(out);
  logFile = fopen(qPrintable(out + QStringLiteral("/stream.txt")), "w");
  qInstallMessageHandler(qtMessage);
  say("pass %s: Qt %s, platform %s, QT_QUICK_BACKEND %s, cores %u, row moves by %s", qPrintable(pass), qVersion(), qPrintable(QGuiApplication::platformName()), qgetenv("QT_QUICK_BACKEND").isEmpty() ? "unset" : qgetenv("QT_QUICK_BACKEND").constData(),
      std::thread::hardware_concurrency(), animator ? "YAnimator" : "NumberAnimation");

  baseFont = QGuiApplication::font();
  for (int r = 0; r < NROLES; r++) {
    QTextLayout warm(QStringLiteral("Warm-up Ольга 😂 Søren"), roleFont(r));
    warm.beginLayout();
    warm.createLine().setLineWidth(300);
    warm.endLayout();
  }
  say("font %s, title role resolved to %s", qPrintable(baseFont.toString()), qPrintable(QFontInfo(roleFont(0)).family()));

  qmlRegisterType<RowItem>("SimplexSpike", 1, 0, "SpikeRow");
  QAccessible::installFactory(rowAccessibleFactory);

  QQmlEngine engine;
  QQuickWindow window;
  window.setTitle(QStringLiteral("SimpleX spike Q1"));
  window.resize(420, 700);
  QQmlComponent rootComponent(&engine);
  rootComponent.setData(QByteArrayLiteral("import QtQuick\nRectangle {\n  color: \"white\"\n  anchors.fill: parent\n"
                                          "  Flickable {\n    objectName: \"list\"\n    anchors.fill: parent\n    clip: true\n    contentWidth: width\n"
                                          "    boundsBehavior: Flickable.StopAtBounds\n    flickDeceleration: 2860\n    maximumFlickVelocity: 8000\n"
                                          "    Accessible.role: Accessible.List\n    Accessible.name: \"Chats\"\n  }\n}\n"),
                        QUrl());
  QObject *rootObject = rootComponent.beginCreate(engine.rootContext());
  auto *root = qobject_cast<QQuickItem *>(rootObject);
  if (root == nullptr) {
    say("root component: %s", qPrintable(rootComponent.errorString()));
    return 1;
  }
  root->setParentItem(window.contentItem());
  rootComponent.completeCreate();
  auto *list = root->findChild<QQuickItem *>(QStringLiteral("list"));

  QScreen *screen = window.screen();
  double rate = screen != nullptr ? screen->refreshRate() : 60;
  stats.periodNs((uint64_t)(1e9 / (rate > 1 ? rate : 60)));
  say("screen %s, %dx%d, refresh rate %.2f Hz, device pixel ratio %.2f", screen != nullptr ? qPrintable(screen->name()) : "none", screen != nullptr ? screen->size().width() : 0, screen != nullptr ? screen->size().height() : 0, rate,
      window.devicePixelRatio());

  Mount mount(&window, list, &engine, window.devicePixelRatio(), animator);
  mount.started = started;
  theMount = &mount;
  std::unique_ptr<LayoutThread> layout;
  std::unique_ptr<Scenario> scenario;

  QObject::connect(&window, &QQuickWindow::afterAnimating, &window, [] { lastAnimating = now(); }, Qt::DirectConnection);
  static uint64_t frameStart, syncStart, syncEnd, renderStart, lastSwap;
  QObject::connect(&window, &QQuickWindow::beforeSynchronizing, &window, [] {
    syncStart = now();
    frameStart = lastAnimating.load();
    stats.synced();
  }, Qt::DirectConnection);
  QObject::connect(&window, &QQuickWindow::afterSynchronizing, &window, [] { syncEnd = now(); }, Qt::DirectConnection);
  QObject::connect(&window, &QQuickWindow::beforeFrameBegin, &window, [] { renderStart = now(); }, Qt::DirectConnection);
  QObject::connect(&window, &QQuickWindow::frameSwapped, &window, [&] {
    uint64_t t = now(), applied = lastApplyEnd.load();
    bool active = lastSwap != 0 && animatingAt(lastSwap);
    stats.frame(t, frameStart != 0 && frameStart < t ? t - frameStart : 0, lastSwap != 0 ? t - lastSwap : 0, active, renderStart != 0 && renderStart < t ? t - renderStart : 0, syncEnd > syncStart ? syncEnd - syncStart : 0,
                applied > lastSwap && applied < t ? t - applied : 0);
    static bool openLogged = false;
    if (!openLogged && applied != 0 && applied < t) {
      openLogged = true;
      say("open: first frame with rows swapped %.2f ms after start", (t - started) / 1e6);
    }
    lastSwap = t;
  }, Qt::DirectConnection);

  auto *firstFrame = new QMetaObject::Connection;
  *firstFrame = QObject::connect(&window, &QQuickWindow::frameSwapped, &window, [&, firstFrame] {
    QObject::disconnect(*firstFrame);
    if (layout) return;
    say("first frame %.2f ms after start, graphics API %s, list %.0fx%.0f", (now() - started) / 1e6, apiName(window.rendererInterface()->graphicsApi()), list->width(), list->height());
    if (simplex_stream_open(STREAM, 64 * 1024) != 0) {
      say("error: the stream did not open");
      QCoreApplication::exit(2);
      return;
    }
    uint32_t s = STREAM;
    uint64_t t = now();
    int ready = simplex_stream_wait(&s, 1, 50 * (int64_t)MS);
    say("wait check: a wait of 50 ms on an empty stream returned %d after %.2f ms", ready, (now() - t) / 1e6);
    layout = std::make_unique<LayoutThread>(&mount, (float)list->width(), window.devicePixelRatio());
    layout->start();
    if (simplex_gen_start(STREAM, genLog) != 0) say("error: the generator did not start");
    say("layout thread started, width %.0f px", list->width());
    scenario = std::make_unique<Scenario>(&window, list, &mount, layout.get(), out, hold);
    scenario->begin();
  }, Qt::QueuedConnection);

  QObject::connect(&app, &QCoreApplication::aboutToQuit, [&] {
    if (layout) layout->stop();
  });

  window.show();
  window.requestActivate();
  memoryReport("at start");
  int code = app.exec();
  say("exit %d", code);
  return code;
}

#include "mount.moc"
