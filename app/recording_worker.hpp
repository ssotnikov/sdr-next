#pragma once

#include "recording_channel.hpp"
#include <limits>
#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>

// One DSP producer, one file owner. Only queue state is protected by mutex_.
class RecordingWorker {
  public:
    static constexpr std::size_t capacity = 320; // One IQ catch-up burst plus 64 pending writes.
    struct Metrics {
        std::size_t depth = 0, peak = 0, overflows = 0;
    };
    Metrics metrics() const;
    using Clock = std::chrono::steady_clock;
    using Measure =
        std::function<void(std::uint64_t, std::size_t, Clock::time_point, Clock::time_point)>;
    using Log = std::function<void(const QString &, const QString &)>;

    RecordingWorker(const QString &, bool wav, bool raw, const sdr::Config &,
                    sdr::RecordingOutputFactory, Measure, Log, std::function<void()> wake);
    ~RecordingWorker();
    QString submit(const std::shared_ptr<const sdr::Block> &, std::span<const float>);
    void stop(bool complete);
    bool done() const { return done_.load(); }
    QString join();

  private:
    struct Item {
        std::shared_ptr<const sdr::Block> iq;
        std::uint64_t sequence = 0;
        std::size_t frames = 0;
    };
    void drain(RecordingChannel &, const Measure &);
    const bool raw_;
    std::unique_ptr<float[]> audio_;
    std::array<Item, capacity> slots_;
    mutable std::mutex mutex_;
    std::size_t peak_ = 0, overflows_ = 0;
    std::condition_variable ready_;
    std::size_t first_ = 0, count_ = 0;
    bool stopping_ = false, complete_ = true;
    QString error_;
    std::atomic<bool> done_{false};
    RecordingChannel::Deadline deadline_{std::numeric_limits<Clock::duration::rep>::max()};
    void beginStop(bool complete);
    std::jthread thread_;
};
