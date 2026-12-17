#include "engine.hpp"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QLibrary>
#include <QStandardPaths>
#include <QSysInfo>
#include <QTemporaryDir>
#include <iostream>
#include <sdr/device_plugin.h>
#include <stdexcept>
namespace {
void check(bool value, const char *message) {
    if (!value)
        throw std::runtime_error(message);
}
template <class F> void wait(F condition, const char *message) {
    for (int i = 0; i < 1000; ++i) {
        if (condition())
            return;
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    throw std::runtime_error(message);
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
    try {
        check(argc == 2, "Session provider fixture argument");
        QTemporaryDir directory;
        check(directory.isValid(), "Session module folder");
        const auto library = QFileInfo(QString::fromLocal8Bit(argv[1])).fileName();
        const auto installed = directory.filePath(library);
        check(QFile::copy(QString::fromLocal8Bit(argv[1]), installed), "Install session provider");
        QJsonObject manifest{{"id", "org.sdr.test.session"},
                             {"version", "0.1.0"},
                             {"api_major", 1},
                             {"api_minor", 0},
                             {"kind", "device"},
#ifdef Q_OS_WIN
                             {"platform", "Windows"},
#else
                             {"platform", "Linux"},
#endif
                             {"arch", QSysInfo::currentCpuArchitecture()},
                             {"license", "MIT"},
                             {"library", library}};
        {
            QFile file(directory.filePath("session.json"));
            check(file.open(QIODevice::WriteOnly), "Manifest open");
            file.write(QJsonDocument(manifest).toJson());
        }
        QLibrary probe(installed);
        check(probe.load(), "Load instance counters");
        using Stat = uint32_t(SDR_CALL *)(uint32_t);
        const auto stat = reinterpret_cast<Stat>(probe.resolve("sdr_test_session_stat"));
        check(stat != nullptr, "Instance counter export");
        AudioBuffer audio;
        Engine engine(audio, directory.path());
        wait([&] { return engine.snapshot().devices.size() == 3; }, "Session provider discovered");
        const std::string id = "device:org.sdr.test.session:unit:0";
        sdr::Config config;
        config.sample_rate = 240001;
        config.center_hz = 100000001;
        config.gain = 16;
        engine.post([&] { engine.start(id, config); });
        wait([&] { return engine.snapshot().running && engine.snapshot().iq_samples > 0; },
             "Initial source opens");
        check(engine.snapshot().configuration_result == "applied" &&
                  engine.snapshot().sample_rate == 240000 &&
                  engine.snapshot().center_hz == 100000000,
              "Initial applied result publishes actual rounded parameters");
        const auto generation = engine.snapshot().audio_generation;
        auto unsupported = config;
        unsupported.bias_t = true;
        engine.post([&] { engine.start(id, unsupported); });
        wait([&] { return !engine.snapshot().error.isEmpty(); }, "Unsupported error observed");
        check(engine.snapshot().running && engine.snapshot().audio_generation == generation &&
                  stat(0) == 1 && stat(1) == 1 && stat(2) == 0,
              "Unsupported settings must preserve the active receiver and generation");
        check(engine.snapshot().configuration_result == "unsupported" &&
                  !engine.snapshot().configuration_message.isEmpty(),
              "Unsupported result is explicit");
        for (int control = 0; control < 4; ++control) {
            auto invalid = config;
            if (control == 0)
                invalid.ppm = 1;
            if (control == 1)
                invalid.direct_sampling = 1;
            if (control == 2)
                invalid.gain = 41;
            if (control == 3)
                invalid.center_hz = 1;
            engine.post([&, invalid] { engine.start(id, invalid); });
            const QString expected[] = {"PPM correction is unsupported by this source",
                                        "Direct sampling is unsupported by this source",
                                        "Gain is outside the source range",
                                        "Frequency is outside the source range"};
            wait(
                [&] {
                    return engine.snapshot().configuration_result == "unsupported" &&
                           engine.snapshot().error == expected[control];
                },
                "Capability and range request rejected");
            check(engine.snapshot().running && engine.snapshot().audio_generation == generation &&
                      stat(1) == 1 && stat(2) == 0,
                  "Unsupported controls never reopen the source");
        }
        engine.post([&] {
            try {
                engine.start(id, unsupported);
            } catch (const std::exception &) {
            }
        });
        wait(
            [&] {
                return engine.snapshot().configuration_message ==
                       "Bias-T is unsupported by this source";
            },
            "Configuration outcome is completed even if a command handles its exception");
        check(engine.snapshot().running && engine.snapshot().audio_generation == generation,
              "Handled configuration rejection still preserves the active receiver");
        auto replacement = config;
        replacement.center_hz = 101000001;
        engine.post([&] { engine.start(id, replacement); });
        wait(
            [&] {
                return engine.snapshot().configuration_result == "restart" &&
                       engine.snapshot().running;
            },
            "Configuration restart completed");
        check(stat(0) == 1 && stat(1) == 2 && stat(2) == 1 && stat(3) == 0 &&
                  engine.snapshot().audio_generation != generation &&
                  engine.snapshot().center_hz == 101000000,
              "Only one source survives a restart");
        const auto active_generation = engine.snapshot().audio_generation;
        engine.post([&] { engine.record(directory.path(), true, false); });
        wait([&] { return engine.snapshot().recording; }, "Recording for command guard");
        engine.post([&] { engine.start(id, config); });
        wait([&] { return engine.snapshot().configuration_result == "failed"; },
             "Recording blocks reconfigure");
        check(engine.snapshot().running && engine.snapshot().recording && stat(1) == 2 &&
                  engine.snapshot().audio_generation == active_generation,
              "Rejected reconfigure preserves capture");
        engine.post([&] { engine.stop_record(); });
        wait([&] { return !engine.snapshot().recording; }, "Recording stopped");
        engine.post([&] { engine.scan(); });
        wait([&] { return engine.snapshot().error.contains("Stop RX before scanning"); },
             "Rescan rejected while active");
        check(stat(0) == 1 && stat(1) == 2, "Rescan never creates another instance");
        auto failing = config;
        failing.center_hz = 123456789;
        engine.post([&] { engine.start(id, failing); });
        wait(
            [&] {
                return engine.snapshot().state == "Faulted" &&
                       engine.snapshot().configuration_result == "failed";
            },
            "Runtime open failure is explicit");
        check(!engine.snapshot().running && stat(0) == 0 && stat(2) == 2 && stat(3) == 0,
              "Failed replacement releases the old source without fallback");
        engine.post([&] { engine.start(id, config); });
        wait(
            [&] {
                return engine.snapshot().running &&
                       engine.snapshot().configuration_result == "applied";
            },
            "Recovery after failed open");
        engine.post([&] { engine.stop(); });
        wait([&] { return !engine.snapshot().running && engine.snapshot().state == "Ready"; },
             "Stop restores Ready");
        check(stat(0) == 0 && stat(1) == 3 && stat(2) == 3 && stat(3) == 0,
              "Every created source was destroyed");
        engine.post([&] { engine.record(directory.path(), true, false); });
        wait([&] { return engine.snapshot().error.contains("Recording needs active RX"); },
             "Record while idle rejected");
        check(engine.snapshot().state == "Ready",
              "Invalid idle command preserves usable Ready state");
        // A 2:1 request/readback difference makes use of the wrong rate observable
        // in produced frames, even if the UI snapshot reports the correct rate.
        auto rounded = config;
        rounded.sample_rate = 480001;
        rounded.mode = "AM";
        engine.post([&] { engine.start(id, rounded); });
        wait([&] { return engine.snapshot().running && engine.snapshot().iq_samples >= 24000; },
             "Rounded-rate source supplies enough IQ");
        engine.post([&] { engine.stop(); });
        wait([&] { return !engine.snapshot().running && engine.snapshot().state == "Ready"; },
             "Rounded-rate capture stopped");
        const auto rounded_snapshot = engine.snapshot();
        const auto produced = audio.metrics().input;
        check(rounded_snapshot.sample_rate == 240000 && produced > 0 &&
                  produced * 5 == rounded_snapshot.iq_samples,
              "Actual readback rate drives the demodulator and audio frame count");
        check(stat(0) == 0 && stat(1) == 4 && stat(2) == 4 && stat(3) == 0,
              "Rounded-rate test also releases its sole source");
        std::cout << "Actual-rate capture: requested=480001 applied=240000 iq_samples="
                  << rounded_snapshot.iq_samples << " audio_frames=" << produced << '\n';
        std::cout
            << "Session applied/unsupported/restart/failed and single-instance lifecycle passed\n";
        return 0;
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
