#include "controller.hpp"
#include <QCoreApplication>
#include <QElapsedTimer>
#include <QLibrary>
#include <QSemaphore>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QThread>
#include <QUuid>
#include <atomic>
#include <iostream>
#include <memory>
#include <sdr/device_plugin.h>
#include <stdexcept>

namespace {
std::atomic<bool> blocked{false};
std::atomic<int> probes{0};

// Each first call must receive an acknowledgement from the controller event loop.
// A finite timeout also catches a GUI caller synchronously waiting on a worker.
void SDR_CALL probe(const char *operation) {
    static std::atomic_flag scan{}, open{}, read{}, close{};
    const QByteArray name(operation);
    auto &seen = name == "enumerate" ? scan : name == "create" ? open : name == "read" ? read : close;
    if (seen.test_and_set())
        return;
    auto reply = std::make_shared<QSemaphore>();
    QMetaObject::invokeMethod(qApp, [reply] { reply->release(); }, Qt::QueuedConnection);
    if (QThread::currentThread() == qApp->thread() || !reply->tryAcquire(1, 2000)) {
        blocked = true;
        std::cerr << "GUI blocked during " << operation << '\n';
    }
    ++probes;
}
void check(bool ok, const char *reason) {
    if (!ok)
        throw std::runtime_error(reason);
}
template <typename F> void wait(F ready, const char *reason) {
    QElapsedTimer timer;
    timer.start();
    while (!ready()) {
        check(!blocked && timer.elapsed() < 5000, reason);
        QCoreApplication::processEvents(QEventLoop::AllEvents, 10);
        QThread::msleep(2);
    }
}
} // namespace

#include "recording_channel.hpp"

int main(int argc, char **argv) {
    if (recorderRequested(argc, argv)) {
        QCoreApplication recorder(argc, argv);
        return runRecorder();
    }
    QCoreApplication app(argc, argv);
    QStandardPaths::setTestModeEnabled(true);
    app.setApplicationName("sdr-controller-" + QUuid::createUuid().toString(QUuid::Id128));
    try {
        check(argc == 2, "Expected test provider");
        QLibrary module(app.arguments().at(1));
        using Install = void(SDR_CALL *)(decltype(&probe));
        auto install = reinterpret_cast<Install>(module.resolve("sdr_test_set_probe"));
        check(install, "Probe unavailable");
        install(probe);
        QTemporaryDir output;
        check(output.isValid(), "Temporary output");
        Controller rx(nullptr, false, true, Controller::AudioOutputMode::disabled);
        wait([&] { return rx.devices().size() == 3; }, "Device discovery");
        check(rx.devices().at(2).toMap()["id"] == "device:org.sdr.test.session:unit:0",
              "Unexpected provider");
        auto start = [&](double mhz, int gain) {
            rx.start(2, {{"centerMHz", mhz}, {"rate", 480001}, {"mode", "AM"}, {"gain", gain}});
        };
        auto result = [&](const char *expected) {
            wait([&] { return rx.status()["configurationResult"] == expected; }, expected);
            check(!rx.status()["configurationMessage"].toString().isEmpty(), "Missing outcome");
        };
        start(100.0001, 16);
        result("applied");
        wait([&] { return rx.status()["samples"].toULongLong() > 0; }, "First read");
        const auto initial = rx.receiverSnapshot();
        check(rx.status()["centerHz"].toDouble() == 100000000 && rx.status()["rate"] == 240000 &&
                  rx.status()["gain"] == 16, "Readback");
        start(101, 41);
        result("unsupported");
        check(rx.status()["running"].toBool() && !rx.status()["error"].toString().isEmpty() &&
                  rx.receiverSnapshot().audio_generation == initial.audio_generation,
              "Rejected gain changed RX");
        start(101, 20);
        result("restart");
        check(rx.status()["centerHz"].toDouble() == 101000000 && rx.status()["gain"] == 20 &&
                  rx.status()["error"].toString().isEmpty() &&
                  rx.receiverSnapshot().audio_generation != initial.audio_generation, "Restart");
        rx.record(output.path(), true, false);
        wait([&] { return rx.status()["recordingQueuePeak"].toInt() > 0; }, "Recording");
        start(102, 20);
        result("failed");
        check(rx.status()["recording"].toBool() && rx.status()["running"].toBool(),
              "Rejected reconfiguration interrupted recording");
        rx.stopRecording();
        wait([&] { return !rx.status()["recording"].toBool(); }, "Recording stopped");
        start(123.456789, 16);
        wait([&] { return rx.status()["state"] == "Faulted"; }, "Injected open error");
        result("failed");
        check(!rx.status()["running"].toBool() && !rx.status()["error"].toString().isEmpty(),
              "Open failure hidden");
        start(100, 16);
        result("applied");
        check(rx.status()["running"].toBool() && rx.status()["error"].toString().isEmpty(),
              "Recovery");
        rx.stop();
        wait([&] { return rx.status()["state"] == "Ready"; }, "Stop");
        check(!blocked && probes == 4, "Missing GUI acknowledgement");
        std::cout << "Controller outcomes, recovery and four queued acknowledgements passed\n";
        return 0;
    } catch (const std::exception &e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
