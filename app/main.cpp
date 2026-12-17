#include "controller.hpp"
#include "endurance.hpp"
#include "graphics_startup.hpp"
#include <QProcess>
#include "spectrum_item.hpp"
#include "window_chrome.hpp"
#include <QGuiApplication>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QSize>
#include <QTimer>
#include <QThread>

#include "recording_channel.hpp"

int main(int argc, char **argv) {
    if (recorderRequested(argc, argv)) {
        QCoreApplication recorder(argc, argv);
        return runRecorder();
    }
    QString renderer;
    for (int i = 1; i < argc; ++i) {
        const auto arg = QString::fromLocal8Bit(argv[i]);
        if (!arg.startsWith("--renderer="))
            continue;
        if (!renderer.isEmpty() || arg.size() == 11)
            return 2;
        renderer = arg.mid(11);
    }
    const bool automatic = renderer.isEmpty() && qEnvironmentVariableIsEmpty("QT_QUICK_BACKEND") &&
                           qEnvironmentVariableIsEmpty("QSG_RHI_BACKEND") &&
                           qEnvironmentVariableIsEmpty("QSG_RHI_PREFER_SOFTWARE_RENDERER");
    if (!renderer.isEmpty()) {
        qunsetenv("QT_QUICK_BACKEND");
        qunsetenv("QSG_RHI_PREFER_SOFTWARE_RENDERER");
        qunsetenv("QSG_RHI_BACKEND");
        if (renderer == "software")
            qputenv("QT_QUICK_BACKEND", "software");
        else if (renderer == "opengl")
            qputenv("QSG_RHI_BACKEND", "opengl");
#ifdef Q_OS_WIN
        else if (renderer == "d3d11" || renderer == "warp") {
            qputenv("QSG_RHI_BACKEND", "d3d11");
            if (renderer == "warp")
                qputenv("QSG_RHI_PREFER_SOFTWARE_RENDERER", "1");
        }
#endif
        else {
            qCritical("Unknown or unavailable renderer");
            return 2;
        }
    }
    QGuiApplication app(argc, argv);
    QCoreApplication::setOrganizationName("sdr-app");
    QCoreApplication::setApplicationName("sdr-app");
    QGuiApplication::setApplicationDisplayName("SDR Next");
    QCoreApplication::setApplicationVersion("0.1.0");
    QIcon application_icon;
    const int icon_sizes[]{16, 20, 24, 32, 40, 48, 64, 96, 128, 256, 512};
    for (const int size : icon_sizes)
        application_icon.addFile(QStringLiteral(":/icons/sdrnext-%1.png").arg(size),
                                 QSize(size, size));
    QGuiApplication::setWindowIcon(application_icon);
#ifdef Q_OS_WIN
    if (qEnvironmentVariableIsEmpty("QT_MEDIA_BACKEND"))
        qputenv("QT_MEDIA_BACKEND", "windows");
#endif
    QQuickStyle::setStyle("Fusion");
    qmlRegisterType<SpectrumItem>("SDR.Native", 1, 0, "SpectrumView");
    const auto args = app.arguments();
    const auto endurance_index = args.indexOf("--endurance-dir");
    Controller controller(nullptr, endurance_index >= 0 && args.contains("--trace-audio"),
                          endurance_index < 0 || !args.contains("--fixed-audio-rate"));
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty("receiver", &controller);
    QObject::connect(
        &engine, &QQmlApplicationEngine::objectCreationFailed, &app,
        [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    engine.setInitialProperties({{"visible", false}});
    engine.loadFromModule("SDR", "Main");
    auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().value(0));
    if (!window)
        return 1;
    WindowChrome chrome(window);
    const bool diagnostic = endurance_index >= 0 || args.contains("--smoke-test") ||
                            args.contains("--smoke-rx");
    if (renderer == "software" && args.contains("--graphics-recovery"))
        controller.reportGraphicsError("Graphics initialization failed. Using software rendering.");
    watchGraphicsStartup(window, automatic && !diagnostic,
        [&](bool startup, bool retry, const QString &message) {
            qCritical() << "Qt Quick graphics error:" << message;
            controller.reportGraphicsError("Graphics error: " + message);
            const auto state = controller.receiverSnapshot();
            if (!startup || state.running || state.recording)
                return;
            if (retry && QProcess::startDetached(QCoreApplication::applicationFilePath(),
                    args.mid(1) + QStringList{"--renderer=software", "--graphics-recovery"})) {
                app.exit(0);
                return;
            }
            qCritical("Graphics startup failed. No further retry.");
            app.exit(2);
        });
#ifdef Q_OS_WIN
    if (window) {
        QObject::connect(
            window, &QQuickWindow::beforeSynchronizing, window,
            [] {
                if (QThread::isMainThread())
                    return;
                // Qt may recreate the render thread after the window is hidden.
                static thread_local const bool configured = [] {
                    const auto thread = GetCurrentThread();
                    const auto initial = GetThreadPriority(thread);
                    if (initial == THREAD_PRIORITY_NORMAL &&
                        !SetThreadPriority(thread, THREAD_PRIORITY_ABOVE_NORMAL))
                        qWarning("Cannot raise render thread priority");
                    qInfo("Render thread priority %d -> %d", initial, GetThreadPriority(thread));
                    return true;
                }();
                Q_UNUSED(configured);
            },
            Qt::DirectConnection);
    }
#endif
    window->show();
    std::unique_ptr<Endurance> endurance;
    if (endurance_index >= 0) {
        const auto value = [&](const QString &flag, const QString &fallback) {
            const auto i = args.indexOf(flag);
            return i >= 0 && i + 1 < args.size() ? args[i + 1] : fallback;
        };
        bool valid = false;
        const double duration = value("--endurance-seconds", "28800").toDouble(&valid);
        try {
            if (!valid || engine.rootObjects().isEmpty())
                return 2;
            if (window && args.contains("--endurance-keep-visible")) {
                window->setFlag(Qt::WindowStaysOnTopHint, true);
                window->show();
                window->requestActivate();
            }
            endurance = std::make_unique<Endurance>(
                controller, window,
                value("--endurance-dir", ""), duration, value("--endurance-provider", ""),
                args.contains("--endurance-observe-power"), value("--endurance-audio-output", ""));
        } catch (const std::exception &e) {
            qCritical("Endurance setup failed: %s", e.what());
            return 2;
        }
    }
    const auto index = args.indexOf("--smoke-test");
    if (index >= 0)
        QTimer::singleShot(2000, &app, &QCoreApplication::quit);
    QTimer receiver_smoke;
    if (args.contains("--smoke-rx")) {
        QTimer::singleShot(100, &app, [&] {
            controller.start(0, {{"centerMHz", 100.0},
                                 {"rate", 2400000.0},
                                 {"offsetKHz", 0.0},
                                 {"mode", "WFM"},
                                 {"gain", 0.0},
                                 {"ppm", 0.0},
                                 {"biasT", false},
                                 {"directSampling", 0},
                                 {"squelch", -120.0}});
        });
        QObject::connect(&receiver_smoke, &QTimer::timeout, &app, [&] {
            const auto status = controller.status();
            if (!status["error"].toString().isEmpty()) {
                app.exit(2);
                return;
            }
            if (status["running"].toBool() && status["frames"].toULongLong() > 20 &&
                status["samples"].toULongLong() >= 2400000) {
                const bool valid =
                    status["gaps"].toULongLong() == 0 && status["overflows"].toULongLong() == 0;
                controller.stop();
                app.exit(valid ? 0 : 2);
            }
        });
        receiver_smoke.start(50);
        QTimer::singleShot(15000, &app, [&] { app.exit(3); });
    }
    return app.exec();
}
