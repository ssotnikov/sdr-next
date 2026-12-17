#pragma once
#include <QQuickWindow>
#include <atomic>
#include <functional>
#include <memory>

// Atomically distinguish an initial context failure from a later device loss.
// Only the GUI thread invokes the handler, even with Qt's threaded render loop.
inline void watchGraphicsStartup(QQuickWindow *window, bool automatic,
                                 std::function<void(bool, bool, QString)> handler) {
    enum class Phase { starting, displayed, failed };
    auto phase = std::make_shared<std::atomic<Phase>>(Phase::starting);
    QObject::connect(window, &QQuickWindow::frameSwapped, window, [phase] {
        auto expected = Phase::starting;
        phase->compare_exchange_strong(expected, Phase::displayed);
    }, Qt::DirectConnection);
    QObject::connect(window, &QQuickWindow::sceneGraphError, window,
        [window, phase, automatic, handler](QQuickWindow::SceneGraphError error,
                                           const QString &message) {
            const auto previous = phase->exchange(Phase::failed);
            if (previous == Phase::failed)
                return;
            const bool startup = previous == Phase::starting;
            const bool retry = startup && automatic && error == QQuickWindow::ContextNotAvailable;
            QMetaObject::invokeMethod(window, [handler, startup, retry, message] {
                handler(startup, retry, message);
            }, Qt::QueuedConnection);
        }, Qt::DirectConnection);
}
