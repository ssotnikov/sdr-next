#pragma once
#include <QJsonArray>
#include <QJsonObject>
#include <QString>
#include <sdr/recording.hpp>

class RecordingSession {
  public:
    explicit RecordingSession(sdr::RecordingOutputFactory);
    QString start(const QString &directory, bool wav, bool raw, const sdr::Config &config);
    void write(const sdr::Block &block, std::span<const float> audio);
    QString finish(bool complete);
    bool active() const { return wav_on_ || raw_on_; }

  private:
    void metadata(bool complete);
    sdr::WavWriter wav_;
    sdr::IqWriter raw_;
    bool wav_on_ = false, raw_on_ = false;
    QString metadata_path_;
    QJsonArray recording_gaps_;
    QJsonObject metadata_;
};
