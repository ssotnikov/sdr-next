#include "controller.hpp"
#include "graphics_startup.hpp"
#include "recording_channel.hpp"
#include <QTemporaryDir>
#include <QDataStream>
#include <QFile>
#include <cmath>
#include <QDir>
#include "spectrum_item.hpp"
#include <QElapsedTimer>
#include <QThread>
#include <algorithm>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QStandardPaths>
#include <QtQuickTest/quicktest.h>

class Setup : public QObject {
    Q_OBJECT
    std::unique_ptr<Controller> controller_;
    QImage capture_;
    QTemporaryDir recording_dir_;
    QTemporaryDir decoder_dir_;
  public:
    Q_INVOKABLE QUrl amIqFixture() {
        if (!decoder_dir_.isValid())
            return {};
        QFile file(decoder_dir_.filePath("tone.cf32"));
        if (!file.open(QIODevice::WriteOnly))
            return {};
        // One millisecond of AM at 1 MSPS, repeated for three seconds.
        QByteArray period;
        QDataStream out(&period, QIODevice::WriteOnly);
        out.setByteOrder(QDataStream::LittleEndian);
        out.setFloatingPointPrecision(QDataStream::SinglePrecision);
        for (int i = 0; i < 1000; ++i)
            out << float(0.5 + 0.25 * std::sin(6.283185307179586 * i / 1000)) << 0.0f;
        const auto chunk = period.repeated(100);
        for (int i = 0; i < 30; ++i)
            if (file.write(chunk) != chunk.size())
                return {};
        return file.flush() ? QUrl::fromLocalFile(file.fileName()) : QUrl{};
    }
    Q_INVOKABLE QUrl decoderFixture(bool robot) {
        if (!decoder_dir_.isValid())
            return {};
        const auto path = decoder_dir_.filePath(robot ? "robot.wav" : "cw.wav");
        QByteArray pcm;
        double phase = 0;
        auto tone = [&](int hz, int samples) {
            for (int i = 0; i < samples; ++i) {
                phase += hz * 6.283185307179586 / 48000;
                const auto value = static_cast<qint16>(hz ? std::sin(phase) * 15000 : 0);
                pcm.append(static_cast<char>(value & 255));
                pcm.append(static_cast<char>((value >> 8) & 255));
            }
        };
        if (robot) {
            for (int y = 0; y < 240; ++y) {
                tone(1200, 432);
                tone(1500, 144);
                tone(1900, 4224);
                tone(y % 2 ? 2300 : 1500, 216);
                tone(1900, 72);
                tone(1900, 2112);
            }
        } else {
            for (int i = 0; i < 3; ++i) {
                tone(700, 2880);
                tone(0, 2880);
            }
        }
        QFile file(path);
        if (!file.open(QIODevice::WriteOnly))
            return {};
        QDataStream out(&file);
        out.setByteOrder(QDataStream::LittleEndian);
        out.writeRawData("RIFF", 4);
        out << quint32(36 + pcm.size());
        out.writeRawData("WAVEfmt ", 8);
        out << quint32(16) << quint16(1) << quint16(1) << quint32(48000) << quint32(96000)
            << quint16(2) << quint16(16);
        out.writeRawData("data", 4);
        out << quint32(pcm.size());
        if (file.write(pcm) != pcm.size() || !file.flush())
            return {};
        return QUrl::fromLocalFile(path);
    }
    Q_INVOKABLE QUrl decoderPng() const {
        return decoder_dir_.isValid() ? QUrl::fromLocalFile(decoder_dir_.filePath("frame.png")) : QUrl{};
    }
    Q_INVOKABLE bool validDecoderPng() const {
        QImage image(decoderPng().toLocalFile());
        return image.size() == QSize(320, 240) && qAbs(image.pixelColor(160, 120).red() - 128) < 6;
    }
    Q_INVOKABLE quint64 rxGeneration() const {
        return controller_->receiverSnapshot().audio_generation;
    }
    Q_INVOKABLE bool saveAppearance(QQuickWindow *window, int index) {
        const auto folder = qEnvironmentVariable("SDR_TEST_APPEARANCE_DIR");
        if (folder.isEmpty())
            return true;
        const auto path = QDir(folder).filePath(QString("appearance-%1.png").arg(index));
        QFile file(path);
        return file.open(QIODevice::WriteOnly | QIODevice::NewOnly) &&
               window->grabWindow().save(&file, "PNG");
    }
    Q_INVOKABLE QString graphicsFailure(bool automatic, bool displayed) {
        QQuickWindow window;
        QString result;
        watchGraphicsStartup(&window, automatic, [&](bool startup, bool retry, QString) {
            result += retry ? "retry" : startup ? "exit" : "stay";
        });
        if (displayed)
            emit window.frameSwapped();
        for (int i = 0; i < 2; ++i)
            emit window.sceneGraphError(QQuickWindow::ContextNotAvailable, "test");
        QCoreApplication::sendPostedEvents(&window, QEvent::MetaCall);
        return result;
    }
    Q_INVOKABLE quint64 receivedFrames(SpectrumItem *plot) const {
        return plot->receivedFrames();
    }
    Q_INVOKABLE QString recordingFolder() const { return recording_dir_.path(); }
    Q_INVOKABLE bool hasRecordedAudio() const {
        const auto files = QDir(recording_dir_.path()).entryInfoList({"*.wav"}, QDir::Files);
        return files.size() == 1 && files.front().size() > 44;
    }
    // Grab the whole test window in physical pixels, without a logical-size crop.
    Q_INVOKABLE QSize captureWindow(QQuickWindow *window) {
        capture_ = window->grabWindow();
        return capture_.size();
    }
    Q_INVOKABLE QColor capturedPixel(int x, int y) const {
        return capture_.pixelColor(x, y);
    }
    Q_INVOKABLE QObject *reopenWorkspace(QQmlComponent *component) {
        auto *context = new QQmlContext(component->engine()->rootContext(), this);
        auto *reopened = new Controller(context, false, true, Controller::AudioOutputMode::disabled);
        context->setContextProperty("receiver", reopened);
        auto *window = component->create(context);
        if (!window) {
            delete context;
            return nullptr;
        }
        context->setParent(window);
        QQmlEngine::setObjectOwnership(window, QQmlEngine::JavaScriptOwnership);
        return window;
    }
    Q_INVOKABLE QVariantMap freezeGuiAndMeasure(int milliseconds) {
        const auto before = controller_->receiverSnapshot();
        QElapsedTimer clock;
        clock.start();
        QThread::msleep(static_cast<unsigned long>(std::clamp(milliseconds, 0, 5000)));
        const auto after = controller_->receiverSnapshot();
        const auto peak = after.spectrum.empty() ? -1 : static_cast<int>(
            std::max_element(after.spectrum.begin(), after.spectrum.end()) - after.spectrum.begin());
        return {{"elapsedMs", clock.elapsed()}, {"rate", after.sample_rate},
                {"iqSamples", static_cast<qulonglong>(after.iq_samples - before.iq_samples)},
                {"latestFrame", static_cast<qulonglong>(after.frame)},
                {"fftFrames", static_cast<qulonglong>(after.frame - before.frame)},
                {"overflows", static_cast<qulonglong>(after.overflows)},
                {"queueCapacity", static_cast<qulonglong>(Engine::iq_capacity)},
                {"queueDepth", static_cast<qulonglong>(after.queue_depth)},
                {"sameGeneration", after.audio_generation == before.audio_generation},
                {"running", after.running}, {"peakBin", peak},
                {"fftBins", static_cast<int>(after.spectrum.size())}};
    }
  public slots:
    void applicationAvailable() {
#ifdef Q_OS_WIN
        qputenv("QT_MEDIA_BACKEND", "windows");
#endif
        QCoreApplication::setApplicationName("sdr-app-ui-tests");
        QStandardPaths::setTestModeEnabled(true);
        QQuickStyle::setStyle("Fusion");
        qmlRegisterType<SpectrumItem>("SDR.Native", 1, 0, "SpectrumView");
    }
    void qmlEngineAvailable(QQmlEngine *engine) {
        const bool audio_test = qEnvironmentVariableIntValue("SDR_TEST_AUDIO_OUTPUT") == 1;
        controller_ = std::make_unique<Controller>(nullptr, false, true,
            audio_test ? Controller::AudioOutputMode::enabled : Controller::AudioOutputMode::disabled);
        int audio_index = -1;
        QString audio_name;
        if (audio_test) {
#ifdef Q_OS_WIN
            const auto required = qEnvironmentVariable("SDR_TEST_AUDIO_OUTPUT_NAME",
                "CABLE Input (VB-Audio Virtual Cable)");
#else
            const auto required = qEnvironmentVariable("SDR_TEST_AUDIO_OUTPUT_NAME", "System default");
#endif
            audio_name = required;
            const auto outputs = controller_->audioOutputs();
            if (outputs.count(required) != 1)
                qFatal("Requested test audio output is absent or ambiguous");
            audio_index = outputs.indexOf(required);
            controller_->setAudio(audio_index, 0.02);
        }
        engine->rootContext()->setContextProperty("testAudioName", audio_name);
        engine->rootContext()->setContextProperty("testHooks", this);
        engine->rootContext()->setContextProperty("receiver", controller_.get());
        engine->rootContext()->setContextProperty(
            "testHackrf", qEnvironmentVariableIntValue("SDR_TEST_HACKRF") == 1);
        engine->rootContext()->setContextProperty(
            "testAudioOutput", qEnvironmentVariableIntValue("SDR_TEST_AUDIO_OUTPUT") == 1);
    }
};
int main(int argc, char **argv) {
    if (recorderRequested(argc, argv)) {
        QCoreApplication app(argc, argv);
        return runRecorder();
    }
    QTEST_SET_MAIN_SOURCE_PATH
    Setup setup;
    return quick_test_main_with_setup(argc, argv, "sdr_ui", QUICK_TEST_SOURCE_DIR, &setup);
}
#include "ui_setup.moc"
