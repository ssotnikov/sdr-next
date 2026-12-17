#include "controller.hpp"
#include "receiver_status.hpp"
#include <QAudio>
#include <QIODevice>
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QMediaDevices>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>
#include <algorithm>
#include <cmath>

namespace {
QString localPath(const QString &value) {
    const QUrl url(value);
    return url.isLocalFile() ? url.toLocalFile() : value;
}
} // namespace
Controller::Controller(QObject *parent, bool trace_audio, bool adaptive_audio,
                       AudioOutputMode audio_output)
    : QObject(parent), audio_(trace_audio, adaptive_audio), engine_(audio_) {
    if (audio_output == AudioOutputMode::enabled)
        audio_output_ = std::make_unique<AudioOutput>(audio_);
    const QString directory = QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation);
    settings_path_ = directory + "/settings.json";
    if (QFile::exists(QCoreApplication::applicationDirPath() + "/portable.txt"))
        settings_path_ = QCoreApplication::applicationDirPath() + "/sdr-settings.json";
    QFile file(settings_path_);
    if (file.exists()) {
        if (!file.open(QIODevice::ReadOnly) || file.size() > 65536)
            ui_error_ = "Cannot read settings; original file was preserved";
        else {
            QJsonParseError error;
            const auto doc = QJsonDocument::fromJson(file.readAll(), &error);
            if (error.error != QJsonParseError::NoError || !doc.isObject() ||
                doc.object()["schema_version"].toInt() != 1)
                ui_error_ = "Invalid or unsupported settings; original file was preserved";
            else
                settings_ = doc.object()["settings"].toObject().toVariantMap();
        }
    }
    settings_invalid_ = !ui_error_.isEmpty();
    audio_outputs_ = QMediaDevices::audioOutputs();
    connect(&media_devices_, &QMediaDevices::audioOutputsChanged, this,
            &Controller::refreshAudioOutputs);
    connect(&poll_, &QTimer::timeout, this, &Controller::poll);
    poll_.setTimerType(Qt::PreciseTimer);
    poll_.start(33);
    poll();
}
Controller::~Controller() {
    resetAudio();
}
QStringList Controller::audioOutputs() const {
    QStringList result{"System default"};
    for (const auto &d : audio_outputs_)
        result.push_back(d.description());
    return result;
}
int Controller::audioOutputIndex() const {
    if (!audio_output_id_)
        return -1;
    if (audio_output_id_->isEmpty())
        return 0;
    for (qsizetype i = 0; i < audio_outputs_.size(); ++i)
        if (audio_outputs_[i].id() == *audio_output_id_)
            return static_cast<int>(i + 1);
    return -1;
}
QAudioDevice Controller::selectedAudioOutput() const {
    const int index = audioOutputIndex();
    if (index < 0)
        return {};
    return index == 0 ? QMediaDevices::defaultAudioOutput() : audio_outputs_[index - 1];
}
void Controller::refreshAudioOutputs() {
    audio_outputs_ = QMediaDevices::audioOutputs();
    emit audioOutputsChanged();
    const auto output = audio_output_ ? audio_output_->snapshot() : AudioOutput::Snapshot{};
    if (last_.running && (!output.present || output.state == QtAudio::StoppedState ||
                          selectedAudioOutput().id() != output.output_id))
        startAudio(last_.audio_generation, true);
}
void Controller::dispatch(std::function<void()> command) {
    if (!engine_.post(std::move(command))) {
        ui_error_ = "Command queue is full; retry after current operation";
        emit changed();
    }
}
void Controller::scan() {
    dispatch([this] { engine_.scan(); });
}
void Controller::start(int index, const QVariantMap &values) {
    if (index < 0 || index >= static_cast<int>(last_.devices.size())) {
        ui_error_ = "Select an available source";
        emit changed();
        return;
    }
    ui_error_.clear();
    if (audio_output_)
        audio_output_->clearError();
    const auto &selected_device = last_.devices[static_cast<std::size_t>(index)];
    const auto id = selected_device.id;
    sdr::Config c;
    c.center_hz = values.value("centerMHz").toDouble() * 1e6;
    c.sample_rate = values.value("rate").toDouble();
    c.offset_hz = values.value("offsetKHz").toDouble() * 1000;
    c.gain = selected_device.gain
                 ? values.value("gain").toDouble() : 0;
    c.ppm = selected_device.ppm
                ? values.value("ppm").toDouble() : 0;
    c.bias_t = selected_device.bias_t &&
               values.value("biasT").toBool();
    c.direct_sampling = selected_device.direct_sampling
                            ? values.value("directSampling").toInt() : 0;
    c.squelch_db = values.value("squelch", -100).toDouble();
    c.file = localPath(values.value("file").toString()).toUtf8().toStdString();
    const auto mode = values.value("mode", "WFM").toString().toStdString();
    c.mode = (mode == "AM" || mode == "NFM" || mode == "WFM") ? mode : "AM";
    if (!std::isfinite(c.center_hz) || !std::isfinite(c.sample_rate) ||
        !std::isfinite(c.offset_hz) || !std::isfinite(c.squelch_db)) {
        ui_error_ = "Frequency and sample rate must be finite numbers";
        emit changed();
        return;
    }
    dispatch([this, id, c, mode] {
        engine_.demod_plugin_id = (mode == "AM" || mode == "NFM" || mode == "WFM") ? "" : mode;
        engine_.start(id, c);
    });
}
void Controller::stop() {
    dispatch([this] { engine_.stop(); });
}
void Controller::record(const QString &folder, bool wav, bool iq) {
    const auto dir = localPath(folder);
    dispatch([this, dir, wav, iq] { engine_.record(dir, wav, iq); });
}
void Controller::stopRecording() {
    dispatch([this] { engine_.stop_record(); });
}
void Controller::loadPlugin(const QString &manifest) {
    const auto file = localPath(manifest);
    dispatch([this, file] { engine_.load_plugin(file); });
}
void Controller::unloadPlugins() {
    dispatch([this] { engine_.unload_plugins(); });
}
void Controller::resetAudio() {
    if (audio_output_)
        audio_output_->reset();
}
void Controller::startAudio(std::uint64_t generation, bool discard) {
    if (audio_output_)
        audio_output_->start(selectedAudioOutput(), generation, discard,
                             static_cast<float>(volume_));
    else if (discard)
        audio_.discard(generation);
}
void Controller::setAudio(int index, double volume) {
    std::optional<QByteArray> id;
    if (index == 0)
        id = QByteArray{};
    else if (index > 0 && index <= audio_outputs_.size())
        id = audio_outputs_[index - 1].id();
    const bool changed = id != audio_output_id_;
    audio_output_id_ = std::move(id);
    setAudioVolume(volume);
    if (changed)
        emit audioOutputsChanged();
    const auto output = audio_output_ ? audio_output_->snapshot() : AudioOutput::Snapshot{};
    if (last_.running && (changed || !output.present || output.state == QtAudio::StoppedState))
        startAudio(last_.audio_generation, true);
}
void Controller::setAudioVolume(double volume) {
    volume_ = std::clamp(volume, 0.0, 1.0);
    if (audio_output_)
        audio_output_->setVolume(static_cast<float>(volume_));
}
bool Controller::saveSettings(const QVariantMap &values) {
    if (QCoreApplication::arguments().contains("--endurance-dir"))
        return false;
    // Preserve malformed/unknown files until the user explicitly removes or repairs them.
    if (settings_invalid_)
        return false;
    QDir().mkpath(QFileInfo(settings_path_).absolutePath());
    QSaveFile file(settings_path_);
    const auto data = QJsonDocument(QJsonObject{{"schema_version", 1},
                                                {"settings", QJsonObject::fromVariantMap(values)}})
                          .toJson();
    if (data.size() > 64 * 1024 || !file.open(QIODevice::WriteOnly) || file.write(data) != data.size() || !file.commit()) {
        ui_error_ = "Settings could not be saved";
        emit changed();
        return false;
    }
    return true;
}
void Controller::exportDiagnostics(const QString &destination) {
    const QString source = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation) +
                           "/diagnostics.jsonl";
    if (!QFile::copy(source, localPath(destination))) {
        ui_error_ = "Diagnostics could not be exported; destination must not already exist";
        emit changed();
    }
}
void Controller::poll() {
    const auto next = engine_.snapshot();
    if (next.running != last_.running)
        poll_.setInterval(next.running ? 16 : 33);
    QVariantList devices;
    for (const auto &d : next.devices) {
        QVariantList rates;
        for (double rate : d.rates)
            rates.push_back(rate);
        devices.push_back(QVariantMap{{"id", QString::fromStdString(d.id)},
                                      {"label", QString::fromStdString(d.label)},
                                      {"rates", rates},
                                      {"gain", d.gain},
                                      {"minGain", d.min_gain},
                                      {"maxGain", d.max_gain},
                                      {"minHz", d.min_hz},
                                      {"maxHz", d.max_hz},
                                      {"ppm", d.ppm},
                                      {"biasT", d.bias_t},
                                      {"directSampling", d.direct_sampling}});
    }
    if (devices != devices_ || next.demods != demods_) {
        devices_ = devices;
        demods_ = next.demods;
        emit devicesChanged();
    }
    if (next.running && (!last_.running || next.audio_generation != last_.audio_generation)) {
        startAudio(next.audio_generation, false);
    }
    if (!next.running && last_.running)
        resetAudio();
    const auto output = audio_output_ ? audio_output_->snapshot() : AudioOutput::Snapshot{};
    const auto audio_metrics = audio_.metrics();
    status_ = receiver_status(next, audio_metrics, output, audio_.underruns(), audio_.drops(),
                              ui_error_);
    if (next.frame != last_.frame && !next.spectrum.empty())
        emit spectrumReady(QList<float>(next.spectrum.begin(), next.spectrum.end()),
                           static_cast<qint64>(next.frame), next.spectrum_ready_us);
    last_ = next;
    emit changed();
}
