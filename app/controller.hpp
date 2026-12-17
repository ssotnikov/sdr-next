#pragma once
#include "engine.hpp"
#include <QAudioDevice>
#include <QMediaDevices>
#include <QImage>
#include <QObject>
#include <QTimer>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>
#include <memory>

class AudioOutput;

class Controller final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap status READ status NOTIFY changed)
    Q_PROPERTY(QVariantList devices READ devices NOTIFY devicesChanged)
    Q_PROPERTY(QStringList demods READ demods NOTIFY devicesChanged)
    Q_PROPERTY(QStringList audioOutputs READ audioOutputs NOTIFY audioOutputsChanged)
    Q_PROPERTY(int audioOutputIndex READ audioOutputIndex NOTIFY audioOutputsChanged)
    Q_PROPERTY(QVariantMap settings READ settings CONSTANT)
  public:
    enum class AudioOutputMode { enabled, disabled };
    explicit Controller(QObject *parent = nullptr, bool trace_audio = false,
                        bool adaptive_audio = true,
                        AudioOutputMode audio_output = AudioOutputMode::enabled);
    ~Controller() override;
    QVariantMap status() const { return status_; }
    QVariantList devices() const { return devices_; }
    QStringList demods() const { return demods_; }
    QStringList audioOutputs() const;
    int audioOutputIndex() const;
    QVariantMap settings() const { return settings_; }
    Q_INVOKABLE void scan();
    Q_INVOKABLE void start(int, const QVariantMap &);
    Q_INVOKABLE void stop();
    Q_INVOKABLE void record(const QString &, bool, bool);
    Q_INVOKABLE void stopRecording();
    Q_INVOKABLE void loadPlugin(const QString &);
    Q_INVOKABLE void unloadPlugins();
    Q_INVOKABLE void setAudio(int, double);
    Q_INVOKABLE void setAudioVolume(double);
    Q_INVOKABLE bool saveSettings(const QVariantMap &);
    Q_INVOKABLE QVariantMap readTouchstone(const QUrl &) const;
    Q_INVOKABLE QVariantMap readCollection(const QString &kind) const;
    Q_INVOKABLE QString writeCollection(const QString &kind, const QString &json) const;
    Q_INVOKABLE QVariantMap inspectRecording(const QUrl &) const;
    Q_INVOKABLE QVariantMap inspectIq(const QUrl &) const;
    Q_INVOKABLE QByteArray iqWindow(const QUrl &, const QString &, qint64, qint64) const;
    Q_INVOKABLE QString exportIq(const QUrl &, const QString &, qint64, qint64, const QUrl &, const QString &) const;
    Q_INVOKABLE QVariantMap decoderAudio(const QUrl &, double seconds) const;
    Q_INVOKABLE QString saveRobotImage(const QUrl &, const QString &hex) const;
    Q_INVOKABLE QVariantMap audioWindow(const QUrl &, double seconds) const;
    Q_INVOKABLE QString saveWaterfall(const QUrl &, const QImage &) const;
    Q_INVOKABLE qint64 recordingSpace(const QUrl &) const;
    Q_INVOKABLE QVariantMap readActivity(const QUrl &) const;
    Q_INVOKABLE QString writeActivity(const QUrl &, const QString &, bool csv) const;
    Q_INVOKABLE QVariantMap readFrequencies(const QUrl &) const;
    Q_INVOKABLE QString writeFrequencies(const QUrl &, const QString &) const;
    Q_INVOKABLE QVariantList appearanceFiles() const;
    Q_INVOKABLE QVariantMap readAppearance(const QUrl &) const;
    Q_INVOKABLE QString writeAppearance(const QVariantMap &, const QUrl &, bool replace) const;
    Q_INVOKABLE void exportDiagnostics(const QString &);
    void reportGraphicsError(const QString &message) { if (ui_error_.isEmpty()) ui_error_ = message; }
    void reportTestFailure(const QString &message) { ui_error_ = message; }
    AudioTrace *audioTrace() const { return audio_.trace(); }
    ReceiverSnapshot receiverSnapshot() { return engine_.snapshot(); }
  signals:
    void changed();
    void devicesChanged();
    void audioOutputsChanged();
    void spectrumReady(const QList<float> &frame, qint64 frameId, qint64 readyUs);

  private:
    AudioBuffer audio_;
    Engine engine_;
    QMediaDevices media_devices_;
    QList<QAudioDevice> audio_outputs_;
    std::optional<QByteArray> audio_output_id_{QByteArray{}};
    std::unique_ptr<AudioOutput> audio_output_;
    QTimer poll_;
    QVariantMap status_, settings_;
    QVariantList devices_;
    QStringList demods_;
    ReceiverSnapshot last_;
    QString settings_path_, ui_error_;
    double volume_ = 0.5;
    bool settings_invalid_ = false;
    void poll();
    QAudioDevice selectedAudioOutput() const;
    void refreshAudioOutputs();
    void startAudio(std::uint64_t generation, bool discard);
    void resetAudio();
    void dispatch(std::function<void()>);
};
