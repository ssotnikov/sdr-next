#include "recording_worker.hpp"
#include <algorithm>
#include <stdexcept>
#include <utility>

RecordingWorker::RecordingWorker(const QString &dir, bool wav, bool raw, const sdr::Config &config,
                                 sdr::RecordingOutputFactory outputs, Measure measure, Log log,
                                 std::function<void()> wake)
    : raw_(raw),
      audio_(wav ? std::make_unique_for_overwrite<float[]>(capacity * sdr::block_size) : nullptr) {
    thread_ =
        std::jthread([this, dir, wav, raw, config, outputs = std::move(outputs),
                      measure = std::move(measure), log = std::move(log), wake = std::move(wake)] {
            auto session = std::make_unique<RecordingChannel>(outputs, deadline_);
            try {
                const auto stem = session->start(dir, wav, raw, config);
                log("record.start", stem);
                drain(*session, measure);
            } catch (const std::exception &e) {
                std::lock_guard lock(mutex_);
                stopping_ = true;
                complete_ = false;
                error_ = QString::fromUtf8(e.what());
            }
            bool complete;
            {
                std::lock_guard lock(mutex_);
                complete = complete_;
            }
            const auto close_error = session->finish(complete);
            // Reap the child before publishing done. Otherwise DSP joins a still-blocking destructor.
            session.reset();
            if (!close_error.isEmpty() && error_.isEmpty())
                error_ = close_error;
            if (!error_.isEmpty()) {
                error_.prepend("Recording incomplete: ");
                log("record.incomplete", error_);
            } else {
                log("record.stop", complete ? "complete" : "incomplete");
            }
            done_ = true;
            wake();
        });
}

RecordingWorker::~RecordingWorker() {
    stop(false);
    if (thread_.joinable())
        thread_.join();
}

RecordingWorker::Metrics RecordingWorker::metrics() const {
    std::lock_guard lock(mutex_);
    return {count_, peak_, overflows_};
}

void RecordingWorker::beginStop(bool complete) {
    deadline_ = (Clock::now() + std::chrono::seconds(3)).time_since_epoch().count();
    stopping_ = true;
    complete_ = complete;
}

void RecordingWorker::stop(bool complete) {
    {
        std::lock_guard lock(mutex_);
        if (stopping_)
            return;
        beginStop(complete);
    }
    ready_.notify_one();
}

QString RecordingWorker::join() {
    thread_.join();
    return error_;
}

QString RecordingWorker::submit(const std::shared_ptr<const sdr::Block> &block,
                                std::span<const float> audio) {
    QString failure;
    {
        std::lock_guard lock(mutex_);
        if (stopping_)
            return {};
        if (count_ == capacity || (audio_ && audio.size() > sdr::block_size)) {
            beginStop(false);
            if (count_ == capacity)
                ++overflows_;
            error_ = count_ == capacity ? "recording queue full" : "oversized audio block";
            failure = "Recording incomplete: " + error_;
        } else {
            const auto index = (first_ + count_) % capacity;
            auto &item = slots_[index];
            if (raw_)
                item.iq = block;
            item.sequence = block->sequence;
            item.frames = audio.size();
            if (audio_)
                std::copy(audio.begin(), audio.end(), audio_.get() + index * sdr::block_size);
            ++count_;
            peak_ = std::max(peak_, count_);
        }
    }
    ready_.notify_one();
    return failure;
}

void RecordingWorker::drain(RecordingChannel &session, const Measure &measure) {
    const sdr::Block unused;
    for (;;) {
        std::unique_lock lock(mutex_);
        ready_.wait(lock, [this] { return count_ || stopping_; });
        if (!count_)
            return;
        // The current slot stays counted until all file operations have finished.
        auto &item = slots_[first_];
        const auto index = first_;
        lock.unlock();
        std::span<const float> audio;
        if (audio_)
            audio = {audio_.get() + index * sdr::block_size, item.frames};
        const auto begin = Clock::now();
        session.write(item.iq ? *item.iq : unused, audio);
        measure(item.sequence, item.frames, begin, Clock::now());
        item.iq.reset();
        lock.lock();
        first_ = (first_ + 1) % capacity;
        --count_;
    }
}
