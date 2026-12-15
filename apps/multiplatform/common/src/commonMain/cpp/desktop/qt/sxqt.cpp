#include <QAccessible>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QGuiApplication>
#include <QKeyEvent>
#include <QNetworkAccessManager>
#include <QNetworkRequest>
#include <QQmlAbstractUrlInterceptor>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQmlError>
#include <QQmlNetworkAccessManagerFactory>
#include <QQuickItem>
#include <QQuickView>
#include <QSGRendererInterface>
#include <QTextStream>
#include <QTimer>
#include <QUrl>
#include <QWheelEvent>
#include <QWindow>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <chrono>
#include <cstdlib>
#include <mutex>
#include <thread>

#ifdef Q_OS_WIN
#define NOMINMAX
#include <windows.h>
#define SXQT_API extern "C" __declspec(dllexport)
#else
#define SXQT_API extern "C" __attribute__((visibility("default")))
#endif

typedef void (*sxqt_callback)(int event, const char *text);

#ifdef Q_OS_LINUX
static void keepXlibHandlers(bool beforeQt);
#endif

namespace sxqt {

enum Event { EventReady = 1, EventTabOut = 2, EventFocusRequest = 3 };

sxqt_callback callback = nullptr;
FILE *logFile = nullptr;
std::atomic<bool> hostFocused{false};

void logLine(const QString &line)
{
    const QByteArray text = "sxqt " + QByteArray::number(QDateTime::currentMSecsSinceEpoch()) + ' ' + line.toUtf8() + '\n';
    std::fputs(text.constData(), stderr);
    std::fflush(stderr);
    if (logFile) {
        std::fputs(text.constData(), logFile);
        std::fflush(logFile);
    }
}

void emitEvent(Event event, const QByteArray &text)
{
    logLine(QStringLiteral("event %1 %2").arg(int(event)).arg(QString::fromUtf8(text)));
    if (callback)
        callback(event, text.constData());
}

class Bridge : public QObject
{
    Q_OBJECT
public:
    Q_INVOKABLE void tabOut(bool forward) { emitEvent(EventTabOut, forward ? "next" : "previous"); }
};

class HostWindow : public QWindow
{
public:
    HostWindow(WId id, QQuickWindow *content) : content(content)
    {
        setProperty("_q_foreignWinId", QVariant::fromValue(id));
        create();
    }

    WId foreignId() const { return property("_q_foreignWinId").value<WId>(); }

    QAccessibleInterface *accessibleRoot() const override { return content->accessibleRoot(); }

private:
    QQuickWindow *content;
};

class PressFilter : public QObject
{
protected:
    bool eventFilter(QObject *watched, QEvent *event) override
    {
        if (event->type() == QEvent::MouseButtonPress) {
            logLine(QStringLiteral("press"));
#ifdef Q_OS_WIN
            if (hostFocused) {
                QWindow *window = static_cast<QWindow *>(watched);
                QMetaObject::invokeMethod(window, [window] { window->requestActivate(); }, Qt::QueuedConnection);
            }
#endif
            emitEvent(EventFocusRequest, "press");
        }
        if (event->type() == QEvent::Wheel)
            logLine(QStringLiteral("wheel %1").arg(static_cast<QWheelEvent *>(event)->angleDelta().y()));
        if (event->type() == QEvent::KeyPress)
            logLine(QStringLiteral("key %1").arg(static_cast<QKeyEvent *>(event)->key()));
        return false;
    }
};

#ifdef Q_OS_WIN
constexpr Qt::CaseSensitivity pathCase = Qt::CaseInsensitive;
#else
constexpr Qt::CaseSensitivity pathCase = Qt::CaseSensitive;
#endif

bool ownUrl(const QUrl &url, const QString &root)
{
    if (url.scheme() == QStringLiteral("qrc"))
        return url.authority().isEmpty();
    return url.isLocalFile() && url.host().isEmpty() && QDir::cleanPath(url.toLocalFile()).startsWith(root, pathCase);
}

class LocalOnly : public QQmlAbstractUrlInterceptor
{
public:
    explicit LocalOnly(const QString &root) : root(root) {}

    QUrl intercept(const QUrl &url, DataType) override
    {
        if (ownUrl(url, root))
            return url;
        logLine(QStringLiteral("url refused: ") + url.toString());
        return QUrl();
    }

private:
    QString root;
};

class OfflineAccessManager : public QNetworkAccessManager
{
public:
    OfflineAccessManager(const QString &root, QObject *parent) : QNetworkAccessManager(parent), root(root) {}

protected:
    QNetworkReply *createRequest(Operation op, const QNetworkRequest &request, QIODevice *data) override
    {
        if (ownUrl(request.url(), root))
            return QNetworkAccessManager::createRequest(op, request, data);
        logLine(QStringLiteral("network request refused: ") + request.url().toString());
        return QNetworkAccessManager::createRequest(op, QNetworkRequest(QUrl(QStringLiteral("refused:"))), data);
    }

private:
    QString root;
};

class OfflineNetwork : public QQmlNetworkAccessManagerFactory
{
public:
    explicit OfflineNetwork(const QString &root) : root(root) {}

    QNetworkAccessManager *create(QObject *parent) override { return new OfflineAccessManager(root, parent); }

private:
    QString root;
};

QByteArray inputModules()
{
    const QByteArray xim = qgetenv("XMODIFIERS");
    const QByteArray gtk = qgetenv("GTK_IM_MODULE");
    if (xim.contains("@im=fcitx") || gtk.startsWith("fcitx"))
        return "fcitx;compose";
    if (xim.contains("@im=ibus") || gtk == "ibus")
        return "ibus;compose";
    return "compose";
}

struct Embed
{
    QQuickView *view = nullptr;
    QQuickItem *root = nullptr;
    HostWindow *host = nullptr;
    QString state;
    QElapsedTimer sinceAttach;
    bool framed = false;
};

Embed *embed = nullptr;
std::mutex startMutex;
std::condition_variable startCondition;
bool startRequested = false;
bool startDone = false;
int startResult = -1;

QString describe(QQuickItem *item)
{
    if (!item)
        return QStringLiteral("none");
    const QMetaObject *meta = item->metaObject();
    while (meta->superClass() && QByteArray(meta->className()).contains("_QML"))
        meta = meta->superClass();
    QString text = QString::fromLatin1(meta->className()) + '/' + item->objectName();
    const QVariant name = item->property("name");
    if (name.isValid())
        text += ':' + name.toString();
    return text;
}

void logState(Embed &e)
{
    QObject *chats = e.root->findChild<QObject *>(QStringLiteral("chats"));
    QObject *field = e.root->findChild<QObject *>(QStringLiteral("field"));
    QWindow *focusWindow = QGuiApplication::focusWindow();
    QString state;
    QTextStream s(&state);
    s << "state focusWindow=" << (focusWindow == e.view ? "view" : focusWindow ? "other" : "none")
      << " focusItem=" << describe(e.view->activeFocusItem())
      << " currentIndex=" << chats->property("currentIndex").toInt()
      << " contentY=" << chats->property("contentY").toDouble()
      << " field=\"" << field->property("text").toString() << '"'
      << " preedit=\"" << field->property("preeditText").toString() << '"'
      << " geometry=" << e.view->x() << ',' << e.view->y() << ' ' << e.view->width() << 'x' << e.view->height()
      << " dpr=" << e.view->devicePixelRatio()
      << " zoom=" << e.root->property("zoom").toDouble()
      << " rowHeight=" << e.root->property("rowHeight").toDouble()
      << " visible=" << e.view->isVisible();
    s.flush();
    if (state != e.state) {
        e.state = state;
        logLine(state);
    }
}

void resizeView(Embed &e, int width, int height, double scale)
{
    if (width <= 0 || height <= 0)
        return;
    const qreal ratio = e.view->devicePixelRatio();
    e.view->setGeometry(0, 0, qRound(width * scale / ratio), qRound(height * scale / ratio));
}

void detach(Embed &e)
{
    if (!e.host)
        return;
    e.view->hide();
    e.view->setParent(nullptr);
    delete e.host;
    e.host = nullptr;
    logLine(QStringLiteral("detached"));
}

void attach(Embed &e, WId parent, int width, int height, double scale)
{
    if (!e.host || e.host->foreignId() != parent) {
        detach(e);
        e.host = new HostWindow(parent, e.view);
        e.view->setParent(e.host);
    }
    e.framed = false;
    e.sinceAttach.start();
    resizeView(e, width, height, scale);
    e.view->show();
    resizeView(e, width, height, scale);
#ifdef Q_OS_WIN
    HWND hwnd = reinterpret_cast<HWND>(parent);
    SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) | WS_CLIPCHILDREN);
#endif
    QString line;
    QTextStream s(&line);
    s << "attached to " << quint64(parent) << ": native window " << quint64(e.view->winId())
      << ", size " << width << 'x' << height << " at scale " << scale
      << ", qt dpr " << e.view->devicePixelRatio() << ", in " << e.sinceAttach.elapsed() << " ms";
    s.flush();
    logLine(line);
}

void focusEdge(Embed &e, int edge)
{
    e.view->requestActivate();
    QMetaObject::invokeMethod(e.root, "focusEdge", Q_ARG(QVariant, QVariant(edge)));
}

void runQt(QString dir, double scale)
{
    QElapsedTimer timer;
    timer.start();
#ifdef Q_OS_LINUX
    qputenv("QT_QPA_PLATFORM", "xcb");
    qputenv("QT_ENABLE_HIGHDPI_SCALING", "0");
    qputenv("QT_SCALE_FACTOR", QByteArray::number(scale));
    qputenv("QT_FONT_DPI", "96");
    if (!qEnvironmentVariableIsSet("QT_IM_MODULE") && !qEnvironmentVariableIsSet("QT_IM_MODULES"))
        qputenv("QT_IM_MODULES", inputModules());
    logLine(QStringLiteral("input modules: QT_IM_MODULE \"%1\", QT_IM_MODULES \"%2\"")
                .arg(qEnvironmentVariable("QT_IM_MODULE"), qEnvironmentVariable("QT_IM_MODULES")));
#endif
    qputenv("QT_PLUGIN_PATH", QFile::encodeName(dir + QStringLiteral("/plugins")));
    qputenv("QML_IMPORT_PATH", QFile::encodeName(dir + QStringLiteral("/qml")));
    if (qEnvironmentVariableIsSet("SXQT_SOFTWARE"))
        QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);

    static int argc = 1;
    static char name[] = "simplex";
    static char *argv[] = {name, nullptr};
#ifdef Q_OS_LINUX
    keepXlibHandlers(true);
#endif
    QGuiApplication app(argc, argv);
#ifdef Q_OS_LINUX
    keepXlibHandlers(false);
#endif
    app.setApplicationName(QStringLiteral("SimpleX"));
    app.setQuitOnLastWindowClosed(false);
    const qint64 appMs = timer.elapsed();

    Embed e;
    const QString root = QDir::cleanPath(dir) + QLatin1Char('/');
    LocalOnly urls(root);
    OfflineNetwork network(root);
    QQuickView view;
    view.setTitle(QStringLiteral("Qt Quick chats"));
    view.setResizeMode(QQuickView::SizeRootObjectToView);
    view.setColor(Qt::white);
    Bridge bridge;
    if (qEnvironmentVariableIsSet("SXQT_UNFILTERED")) {
        logLine(QStringLiteral("url and network filters off"));
    } else {
        view.engine()->addUrlInterceptor(&urls);
        view.engine()->setNetworkAccessManagerFactory(&network);
    }
    view.rootContext()->setContextProperty(QStringLiteral("bridge"), &bridge);
    view.rootContext()->setContextProperty(QStringLiteral("uiZoom"), 1.0);
    view.rootContext()->setContextProperty(QStringLiteral("uiFontScale"), 1.0);
    view.setSource(QUrl::fromLocalFile(dir + QStringLiteral("/chats.qml")));
    for (const QQmlError &error : view.errors())
        logLine(QStringLiteral("qml error: ") + error.toString());
    e.view = &view;
    e.root = view.rootObject();

    PressFilter filter;
    view.installEventFilter(&filter);
    QObject::connect(&view, &QQuickWindow::frameSwapped, &view, [&e] {
        if (!e.framed) {
            e.framed = true;
            emitEvent(EventReady, QByteArray::number(e.sinceAttach.elapsed()));
        }
    });
    QTimer stateTimer;
    if (e.root) {
        QObject::connect(&stateTimer, &QTimer::timeout, &view, [&e] { logState(e); });
        stateTimer.start(250);
    }
    logLine(QStringLiteral("started: application %1 ms, qml %2 ms, platform %3, graphics api %4, java scale %5")
                .arg(appMs)
                .arg(timer.elapsed() - appMs)
                .arg(QGuiApplication::platformName())
                .arg(int(QQuickWindow::graphicsApi()))
                .arg(scale));
    {
        std::lock_guard<std::mutex> lock(startMutex);
        embed = &e;
        startResult = e.root ? 0 : 1;
        startDone = true;
    }
    startCondition.notify_all();
    app.exec();
}

template <typename F>
void onQt(F f, Qt::ConnectionType type = Qt::QueuedConnection)
{
    if (embed && embed->root)
        QMetaObject::invokeMethod(qApp, std::move(f), type);
}

} // namespace sxqt

using namespace sxqt;

SXQT_API int sxqt_start(const char *qtDir, double scale, sxqt_callback cb)
{
    std::unique_lock<std::mutex> lock(startMutex);
    if (!startRequested) {
        startRequested = true;
        callback = cb;
        if (const char *path = std::getenv("SXQT_LOG"))
            logFile = std::fopen(path, "a");
        std::thread(runQt, QString::fromUtf8(qtDir), scale).detach();
    }
    startCondition.wait(lock, [] { return startDone; });
    return startResult;
}

SXQT_API void sxqt_attach(int64_t parent, int width, int height, double scale)
{
    onQt([=] { attach(*embed, WId(parent), width, height, scale); });
}

SXQT_API void sxqt_resize(int width, int height, double scale)
{
    onQt([=] {
        if (embed->host)
            resizeView(*embed, width, height, scale);
    });
}

SXQT_API void sxqt_focus(int edge)
{
    onQt([=] { focusEdge(*embed, edge); });
}

SXQT_API void sxqt_host_focus(int focused)
{
    hostFocused = focused != 0;
}

SXQT_API void sxqt_detach()
{
    onQt([] { detach(*embed); }, Qt::BlockingQueuedConnection);
}

SXQT_API void sxqt_set_zoom(double zoom, double fontScale)
{
    onQt([=] {
        embed->view->rootContext()->setContextProperty(QStringLiteral("uiZoom"), zoom);
        embed->view->rootContext()->setContextProperty(QStringLiteral("uiFontScale"), fontScale);
        logLine(QStringLiteral("zoom %1, font scale %2").arg(zoom).arg(fontScale));
    });
}

SXQT_API void sxqt_block(int ms)
{
    onQt([=] {
        logLine(QStringLiteral("qt thread blocked for %1 ms").arg(ms));
        std::this_thread::sleep_for(std::chrono::milliseconds(ms));
        logLine(QStringLiteral("qt thread unblocked"));
    });
}

#ifdef Q_OS_WIN
static HHOOK hostHook = nullptr;
static std::atomic<int> hostBlockMs{0};

static LRESULT CALLBACK blockHostThread(int code, WPARAM wParam, LPARAM lParam)
{
    const int ms = hostBlockMs.exchange(0);
    if (ms > 0) {
        logLine(QStringLiteral("host window thread blocked for %1 ms").arg(ms));
        Sleep(DWORD(ms));
        logLine(QStringLiteral("host window thread unblocked"));
    }
    return CallNextHookEx(hostHook, code, wParam, lParam);
}
#endif

SXQT_API void sxqt_block_host(int ms)
{
    onQt([=] {
#ifdef Q_OS_WIN
        if (!embed->host)
            return;
        const HWND parent = reinterpret_cast<HWND>(embed->host->foreignId());
        if (!hostHook)
            hostHook = SetWindowsHookExW(WH_GETMESSAGE, blockHostThread, nullptr, GetWindowThreadProcessId(parent, nullptr));
        hostBlockMs = ms;
        PostMessageW(parent, WM_NULL, 0, 0);
#else
        logLine(QStringLiteral("blocking the host window thread is implemented on Windows only, %1 ms").arg(ms));
#endif
    });
}

#include "sxqt.moc"

#ifdef Q_OS_LINUX
#include <X11/Xlib.h>

static XErrorHandler awtErrorHandler = nullptr;
static XIOErrorHandler awtIOErrorHandler = nullptr;

static void keepXlibHandlers(bool beforeQt)
{
    if (beforeQt) {
        awtErrorHandler = XSetErrorHandler(nullptr);
        XSetErrorHandler(awtErrorHandler);
        awtIOErrorHandler = XSetIOErrorHandler(nullptr);
        XSetIOErrorHandler(awtIOErrorHandler);
        return;
    }
    const XErrorHandler qtErrorHandler = XSetErrorHandler(awtErrorHandler);
    const XIOErrorHandler qtIOErrorHandler = XSetIOErrorHandler(awtIOErrorHandler);
    logLine(QStringLiteral("xlib handlers: qt replaced error handler %1, io handler %2; restored")
                .arg(qtErrorHandler != awtErrorHandler ? QStringLiteral("yes") : QStringLiteral("no"))
                .arg(qtIOErrorHandler != awtIOErrorHandler ? QStringLiteral("yes") : QStringLiteral("no")));
}
#endif
