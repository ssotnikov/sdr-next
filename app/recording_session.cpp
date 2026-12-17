#include "recording_session.hpp"
#include <QDateTime>
#include <QDir>
#include <QJsonDocument>
#include <QSaveFile>
#include <QUuid>
#include <sdr/path.hpp>
#include <stdexcept>
#include <utility>

RecordingSession::RecordingSession(sdr::RecordingOutputFactory outputs)
    : wav_(outputs), raw_(std::move(outputs)) {}

void RecordingSession::write(const sdr::Block &block, std::span<const float> audio) {
    if (raw_on_) {
        if (block.discontinuity)
            recording_gaps_.append(static_cast<qint64>(raw_.samples()));
        raw_.write(block.samples);
    }
    if (wav_on_)
        wav_.write(audio);
}

void RecordingSession::metadata(bool complete) {
    if (!raw_on_ || metadata_path_.isEmpty())
        return;
    metadata_["complete"] = complete;
    metadata_["samples"] = static_cast<qint64>(raw_.samples());
    metadata_["discontinuities"] = recording_gaps_;
    const auto bytes = QJsonDocument(metadata_).toJson();
    QSaveFile file(metadata_path_);
    if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit())
        throw std::runtime_error("IQ metadata could not be committed");
}
QString RecordingSession::start(const QString &directory, bool wav, bool raw,
                                const sdr::Config &config) {
    if (active() || (!wav && !raw))
        throw std::runtime_error("Recording needs active RX and at least one format");
    if (!QDir(directory).exists())
        throw std::runtime_error("Recording folder does not exist");
    const QString stem = QDir(directory).filePath(
        "sdr-" + QDateTime::currentDateTimeUtc().toString("yyyyMMdd-HHmmss-zzz") + "-" +
        QUuid::createUuid().toString(QUuid::WithoutBraces).left(8));
    wav_on_ = wav;
    raw_on_ = raw;
    recording_gaps_ = {};
    metadata_path_ = stem + ".cf32.json";
    try {
        if (wav)
            wav_.open(sdr::path_from_utf8((stem + ".wav").toUtf8().toStdString()));
        metadata_ = {{"version", 1},
                     {"datatype", "cf32_le"},
                     {"sample_rate", config.sample_rate},
                     {"center_hz", config.center_hz},
                     {"started_utc", QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs)},
                     {"time_domain", "file_sample_index"},
                     {"complete", false},
                     {"capture_point", "normalized_source_before_ddc"}};
        metadata(false);
        if (raw)
            raw_.open(sdr::path_from_utf8((stem + ".cf32").toUtf8().toStdString()));
        return stem;
    } catch (...) {
        try {
            wav_.close();
        } catch (...) {
        }
        try {
            raw_.close();
        } catch (...) {
        }
        wav_on_ = raw_on_ = false;
        throw;
    }
}
QString RecordingSession::finish(bool complete) {
    if (!active())
        return {};
    QString error;
    try {
        wav_.close();
    } catch (const std::exception &e) {
        error = QString::fromUtf8(e.what());
        complete = false;
    }
    try {
        raw_.close();
    } catch (const std::exception &e) {
        error = QString::fromUtf8(e.what());
        complete = false;
    }
    try {
        metadata(complete);
    } catch (const std::exception &e) {
        error = QString::fromUtf8(e.what());
    }
    wav_on_ = raw_on_ = false;
    return error;
}
