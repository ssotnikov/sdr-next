#include "audio_output.hpp"
#include "audio_buffer.hpp"
#include <QAudioDevice>
#include <QAudioSink>
#include <QIODevice>
#include <QMetaObject>
#include <algorithm>
#include <sdr/types.hpp>
#include <utility>

namespace {
class AudioDevice final : public QIODevice {
    AudioBuffer &buffer_;
    const std::uint64_t generation_;

  public:
    AudioDevice(AudioBuffer &buffer, std::uint64_t generation)
        : buffer_(buffer), generation_(generation) {
        open(QIODevice::ReadOnly | QIODevice::Unbuffered);
    }
    bool isSequential() const override { return true; }
    qint64 bytesAvailable() const override { return 48000 + QIODevice::bytesAvailable(); }
    qint64 readData(char *data, qint64 count) override {
        return buffer_.read(data, count, generation_);
    }
    qint64 writeData(const char *, qint64) override { return -1; }
};
} // namespace

struct AudioOutput::State {
    AudioBuffer &audio;
    std::unique_ptr<AudioDevice> device;
    std::unique_ptr<QAudioSink> sink;
    QByteArray output_id;
    QString error;
    std::uint64_t generation = 0, backend_underruns = 0;
    explicit State(AudioBuffer &buffer) : audio(buffer) {}
    void reset() {
        if (sink) {
            sink->reset();
            sink.reset();
        }
        device.reset();
        output_id.clear();
    }
    void start(const QAudioDevice &output, std::uint64_t next_generation, bool discard,
               float volume) {
        reset();
        if (generation != next_generation) {
            generation = next_generation;
            backend_underruns = 0;
        }
        if (discard)
            audio.discard(generation);
        error.clear();
        if (output.isNull()) {
            error = "Audio output is unavailable; choose another device";
            return;
        }
        QAudioFormat format;
        format.setSampleRate(sdr::audio_rate);
        format.setChannelCount(1);
        format.setSampleFormat(QAudioFormat::Float);
        if (!output.isFormatSupported(format)) {
            error = "Audio output does not support mono float32 / 48 kHz; choose another device";
            return;
        }
        device = std::make_unique<AudioDevice>(audio, generation);
        output_id = output.id();
        sink = std::make_unique<QAudioSink>(output, format);
        constexpr qsizetype requested_frames = 2400;
        sink->setBufferSize(requested_frames * sizeof(float));
        const auto output_frames =
            std::max(requested_frames, sink->bufferSize() / static_cast<qsizetype>(sizeof(float)));
        audio.preparePlayback(static_cast<std::size_t>(output_frames), generation);
        sink->setVolume(volume);
        auto *current = sink.get();
        QObject::connect(
            current, &QAudioSink::stateChanged, current, [this, current](QtAudio::State next) {
                if (auto *trace = audio.trace())
                    trace->add({AudioTrace::Kind::sink_state, 0, static_cast<std::size_t>(next),
                                static_cast<std::size_t>(current->error())});
                if (next == QtAudio::IdleState && current->error() == QtAudio::UnderrunError)
                    ++backend_underruns;
                if (next == QtAudio::StoppedState && current->error() != QtAudio::NoError)
                    error = "Audio output was lost or could not be opened";
            });
        sink->start(device.get());
    }
    Snapshot snapshot() const {
        Snapshot result;
        result.output_id = output_id;
        result.error = error;
        result.backend_underruns = backend_underruns;
        if (sink) {
            result.present = true;
            result.state = static_cast<int>(sink->state());
            result.processed_us = sink->processedUSecs();
            result.elapsed_us = sink->elapsedUSecs();
            result.bytes_free = sink->bytesFree();
            result.buffer_frames = sink->bufferSize() / static_cast<qsizetype>(sizeof(float));
        }
        return result;
    }
};
template <class F> void AudioOutput::invoke(F &&function) {
    QMetaObject::invokeMethod(context_, std::forward<F>(function), Qt::BlockingQueuedConnection);
}

AudioOutput::AudioOutput(AudioBuffer &audio) : context_(new QObject) {
    thread_.setObjectName("SDR Audio Output");
    context_->moveToThread(&thread_);
    QObject::connect(&thread_, &QThread::finished, context_, &QObject::deleteLater);
#ifdef Q_OS_WIN
    thread_.start(QThread::HighPriority);
#else
    thread_.start();
#endif
    invoke([&] { state_ = std::make_unique<State>(audio); });
}

AudioOutput::~AudioOutput() {
    invoke([&] {
        state_->reset();
        state_.reset();
    });
    thread_.quit();
    thread_.wait();
}

void AudioOutput::start(const QAudioDevice &output, std::uint64_t generation, bool discard,
                        float volume) {
    invoke([&] { state_->start(output, generation, discard, volume); });
}

void AudioOutput::reset() {
    invoke([&] { state_->reset(); });
}

void AudioOutput::clearError() {
    invoke([&] { state_->error.clear(); });
}

void AudioOutput::setVolume(float volume) {
    invoke([&] {
        if (state_->sink)
            state_->sink->setVolume(volume);
    });
}

AudioOutput::Snapshot AudioOutput::snapshot() {
    Snapshot result;
    invoke([&] { result = state_->snapshot(); });
    return result;
}
