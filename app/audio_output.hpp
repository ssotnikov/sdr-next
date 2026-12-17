#pragma once
#include <QByteArray>
#include <QString>
#include <QThread>
#include <cstdint>
#include <memory>

class AudioBuffer;
class QAudioDevice;

// QAudioSink's QIODevice refill must keep running while the GUI event loop stalls.
// Every sink/device operation, including destruction and inspection, runs on this owner.
class AudioOutput {
  public:
    struct Snapshot {
        bool present = false;
        int state = -1;
        qint64 processed_us = 0, elapsed_us = 0;
        qsizetype bytes_free = 0, buffer_frames = 0;
        std::uint64_t backend_underruns = 0;
        QByteArray output_id;
        QString error;
    };

    explicit AudioOutput(AudioBuffer &audio);
    ~AudioOutput();
    AudioOutput(const AudioOutput &) = delete;
    AudioOutput &operator=(const AudioOutput &) = delete;
    void start(const QAudioDevice &output, std::uint64_t generation, bool discard, float volume);
    void reset();
    void clearError();
    void setVolume(float volume);
    Snapshot snapshot();

  private:
    struct State;
    QThread thread_;
    QObject *context_ = nullptr;
    std::unique_ptr<State> state_;
    template <class F> void invoke(F &&function);
};
