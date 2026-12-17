#pragma once
#include "audio_trace.hpp"
#include <QtGlobal>
#include <atomic>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <span>
#include <vector>

class AudioBuffer {
  public:
    static constexpr std::size_t capacity_frames = 24000; // Burst headroom, not prefill.
    explicit AudioBuffer(bool trace = false, bool adaptive = true)
        : trace_(trace ? std::make_unique<AudioTrace>() : nullptr), adaptive_(adaptive) {}
    AudioTrace *trace() const { return trace_.get(); }
    struct Metrics {
        std::uint64_t input = 0, accepted = 0, requested = 0, delivered = 0, consumed = 0,
                      discarded = 0;
        std::size_t queued = 0;
        double max_read_gap_ms = 0, max_push_gap_ms = 0;
        double correction_ppm = 0;
    };
    Metrics metrics();
    void preparePlayback(std::size_t device_frames, std::uint64_t generation);
    void push(std::span<const float>, std::uint64_t block = 0);
    qint64 read(char *, qint64, std::optional<std::uint64_t> generation = {});
    std::uint64_t clear(bool reset_metrics = true, bool advance_generation = false);
    void discard(std::uint64_t generation);
    std::uint64_t underruns() const { return underruns_; }
    std::uint64_t drops() const { return drops_; }

  private:
    const std::unique_ptr<AudioTrace> trace_;
    const bool adaptive_;
    std::mutex mutex_;
    std::vector<float> data_ = std::vector<float>(capacity_frames);
    std::size_t read_ = 0, size_ = 0;
    std::uint64_t generation_ = 0;
    bool started_ = false;
    static constexpr std::size_t playback_reserve_frames = 7200;
    static constexpr std::size_t maximum_startup_frames = 12000;
    static constexpr std::size_t minimum_startup_frames = 4800;
    std::size_t startup_frames_ = minimum_startup_frames;
    std::atomic<std::uint64_t> underruns_{0}, drops_{0};
    Metrics metrics_;
    double filtered_reserve_ = playback_reserve_frames, phase_ = 0;
    std::optional<float> previous_sample_;
    std::chrono::steady_clock::time_point last_read_{}, last_push_{};
    double playback_step_locked(std::size_t count);
    float sample_locked() const;
    void advance_locked(double step);
    void clear_locked(bool reset_metrics);
};
