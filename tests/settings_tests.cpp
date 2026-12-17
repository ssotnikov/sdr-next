#include "controller.hpp"
#include "receiver_status.hpp"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QStandardPaths>
#include <QUuid>
#include <iostream>
#include <stdexcept>

int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    QStandardPaths::setTestModeEnabled(true);
    QCoreApplication::setApplicationName("sdr-settings-test-" +
                                         QUuid::createUuid().toString(QUuid::Id128));
    const auto directory = QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation);
    const auto path = directory + "/settings.json";
    const auto require = [](bool condition) {
        if (!condition)
            throw std::runtime_error("Settings regression");
    };
    try {
        ReceiverSnapshot rx;
        rx.error = "rx";
        rx.iq_samples = 1ULL << 34;
        rx.max_source_read_ms = 3.25;
        rx.recording_queue = {3, 18, 1};
        AudioOutput::Snapshot sink;
        sink.backend_underruns = 7;
        sink.processed_us = 987654;
        AudioBuffer::Metrics metrics;
        metrics.queued = 29;
        const auto status = receiver_status(rx, metrics, sink, 2, 5, {});
        const QStringList expected_keys = {"audioBackendUnderruns",
                                           "audioDeviceBufferFrames",
                                           "audioDrops",
                                           "audioFramesAccepted",
                                           "audioFramesConsumed",
                                           "audioFramesDelivered",
                                           "audioFramesDiscarded",
                                           "audioFramesInput",
                                           "audioFramesRequested",
                                           "audioQueuedFrames",
                                           "audioRateCorrectionPpm",
                                           "audioSinkBytesFree",
                                           "audioSinkElapsedUs",
                                           "audioSinkProcessedUs",
                                           "audioSinkState",
                                           "audioUnderruns",
                                           "biasT",
                                           "centerHz",
                                           "configurationMessage",
                                           "configurationResult",
                                           "cutoffHz",
                                           "deviceModuleErrors",
                                           "deviceModules",
                                           "directSampling",
                                           "error",
                                           "frames",
                                           "gain",
                                           "gaps",
                                           "halfWidthHz",
                                           "idleWaitEntries",
                                           "maxAudioPushGapMs",
                                           "maxAudioPushMs",
                                           "maxAudioReadGapMs",
                                           "maxBlockMs",
                                           "maxDspMs",
                                           "maxIqEnqueueWaitMs",
                                           "maxRecordWriteMs",
                                           "maxSnapshotPublishMs",
                                           "maxSourceReadMs",
                                           "maxSpectrumMs",
                                           "maxWorkerBlockGapMs",
                                           "offsetHz",
                                           "overflows",
                                           "plugins",
                                           "powerDb",
                                           "ppm",
                                           "processingMs",
                                           "queueCapacity",
                                           "queueDepth",
                                           "rate",
                                           "recording",
                                           "recordingQueueCapacity",
                                           "recordingQueueDepth",
                                           "recordingQueueOverflows",
                                           "recordingQueuePeak",
                                           "running",
                                           "samples",
                                           "state"};
        require(status.keys() == expected_keys);
        require(status["queueCapacity"].toULongLong() == Engine::iq_capacity);
        require(status["recordingQueueDepth"].toULongLong() == 3 &&
                status["recordingQueuePeak"].toULongLong() == 18 &&
                status["recordingQueueCapacity"].toULongLong() == RecordingWorker::capacity &&
                status["recordingQueueOverflows"].toULongLong() == 1);
        require(status["error"] == "rx" && status["samples"].toULongLong() == rx.iq_samples);
        require(status["audioDrops"].typeId() == QMetaType::ULongLong);
        require(status["audioDrops"].toULongLong() == 5 &&
                status["audioUnderruns"].toULongLong() == 9);
        require(status["audioBackendUnderruns"].toULongLong() == 7);
        require(status["audioQueuedFrames"].toULongLong() == 29);
        require(status["maxSourceReadMs"].toDouble() == 3.25 &&
                status["audioSinkProcessedUs"].toLongLong() == 987654);
        sink.error = "audio";
        require(receiver_status(rx, metrics, sink, 0, 0, {})["error"] == "audio");
        require(receiver_status(rx, metrics, sink, 0, 0, "ui")["error"] == "ui");
        {
            Controller controller;
            controller.saveSettings({{"gain", 0}, {"theme", 0}, {"sourceId", "file"}});
        }
        {
            Controller controller;
            require(controller.settings()["gain"].toInt() == 0);
            require(controller.settings()["sourceId"] == "file");
        }
        for (const QByteArray data :
             {QByteArray("{broken"), QByteArray("{\"schema_version\":99}")}) {
            {
                QFile file(path);
                require(file.open(QIODevice::WriteOnly));
                require(file.write(data) == data.size());
            }
            {
                Controller controller;
                require(controller.status()["error"].toString().contains("preserved"));
                controller.stop();
                controller.saveSettings({{"gain", 10}});
            }
            QFile file(path);
            require(file.open(QIODevice::ReadOnly));
            require(file.readAll() == data);
        }
        // Only the unique test-owned settings file and empty directory are removed.
        require(QFile::remove(path));
        QDir().rmdir(directory);
        std::cout << "Settings persistence and corrupt-file preservation passed\n";
        return 0;
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
