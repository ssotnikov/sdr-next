#pragma once
#include "recording_session.hpp"
#include <QProcess>
#include <atomic>
#include <chrono>

// A child of the same executable owns actual files. Injected unit-test streams stay local.
class RecordingChannel {
  public:
    using Clock = std::chrono::steady_clock;
    using Deadline = std::atomic<Clock::duration::rep>;
    RecordingChannel(sdr::RecordingOutputFactory, const Deadline &);
    ~RecordingChannel();
    QString start(const QString &, bool, bool, const sdr::Config &);
    void write(const sdr::Block &, std::span<const float>);
    QString finish(bool);

  private:
    const Deadline &deadline_;
    std::unique_ptr<RecordingSession> local_;
    std::unique_ptr<QProcess> child_;
    QByteArray packet_;
    bool wav_ = false, raw_ = false, active_ = false, acknowledged_ = false;
    QString exchange();
};

bool recorderRequested(int argc, char **argv);
int runRecorder(sdr::RecordingOutputFactory outputs = {});
