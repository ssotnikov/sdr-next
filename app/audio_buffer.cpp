#include "audio_buffer.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <sdr/types.hpp>

namespace {
void trackGap(AudioTrace::Clock::time_point &last, AudioTrace::Clock::time_point now,
              double &maximum) {
    if (last != AudioTrace::Clock::time_point{})
        maximum = std::max(maximum, std::chrono::duration<double, std::milli>(now - last).count());
    last = now;
}
} // namespace

void AudioBuffer::preparePlayback(std::size_t device_frames, std::uint64_t generation) {
    std::lock_guard lock(mutex_);
    if (generation != generation_ || started_)
        return;
    // Leave the normal playback reserve after the output's initial buffer request.
    const auto device_budget =
        std::min(device_frames, maximum_startup_frames - playback_reserve_frames);
    startup_frames_ = std::max(minimum_startup_frames, device_budget + playback_reserve_frames);
}
void AudioBuffer::push(std::span<const float> samples, std::uint64_t block) {
    std::lock_guard lock(mutex_);
    const auto now = std::chrono::steady_clock::now();
    trackGap(last_push_, now, metrics_.max_push_gap_ms);
    metrics_.input += samples.size();
    if (samples.size() > data_.size() - size_) {
        ++drops_;
        if (trace_)
            trace_->add({AudioTrace::Kind::drop, block, samples.size(), 0, size_, size_}, now);
        return;
    }
    metrics_.accepted += samples.size();
    for (float x : samples) {
        data_[(read_ + size_) % data_.size()] = x;
        ++size_;
    }
    if (trace_)
        trace_->add({AudioTrace::Kind::push, block, samples.size(), samples.size(),
                     size_ - samples.size(), size_},
                    now);
}
double AudioBuffer::playback_step_locked(std::size_t count) {
    double step = 1;
    if (adaptive_ && started_) {
        constexpr double target_reserve = playback_reserve_frames;
        constexpr double gain_ppm_per_frame = 0.5;
        constexpr double limit_ppm = 1000;
        // Use requested frames as the time base, independent of callback jitter.
        const auto reserve = static_cast<double>(size_) - static_cast<double>(count);
        const auto weight = -std::expm1(-static_cast<double>(count) / (2.0 * sdr::audio_rate));
        filtered_reserve_ += weight * (reserve - filtered_reserve_);
        metrics_.correction_ppm = std::clamp(
            (filtered_reserve_ - target_reserve) * gain_ppm_per_frame, -limit_ppm, limit_ppm);
        step += metrics_.correction_ppm * 1e-6;
    }
    return step;
}

float AudioBuffer::sample_locked() const {
    const auto current = data_[read_];
    auto value = current;
    if (phase_ != 0 && size_ > 1) {
        const auto previous = previous_sample_.value_or(current);
        const auto next = data_[(read_ + 1) % data_.size()];
        const auto following = size_ > 2 ? data_[(read_ + 2) % data_.size()] : next;
        // Catmull–Rom interpolation at a continuous fractional source position.
        value = static_cast<float>(
            current + 0.5 * phase_ *
                          (next - previous +
                           phase_ * (2 * previous - 5 * current + 4 * next - following +
                                     phase_ * (3 * (current - next) + following - previous))));
    }
    return value;
}

void AudioBuffer::advance_locked(double step) {
    phase_ += step;
    const auto advance = static_cast<std::size_t>(phase_);
    phase_ -= static_cast<double>(advance);
    const auto consumed = std::min(advance, size_);
    if (consumed != 0) {
        previous_sample_ = data_[(read_ + consumed - 1) % data_.size()];
        read_ = (read_ + consumed) % data_.size();
        size_ -= consumed;
    }
    if (advance > consumed)
        phase_ = 0;
}

qint64 AudioBuffer::read(char *destination, qint64 bytes, std::optional<std::uint64_t> generation) {
    std::lock_guard lock(mutex_);
    if (generation && *generation != generation_) {
        std::memset(destination, 0, static_cast<std::size_t>(bytes));
        return bytes;
    }
    const auto now = std::chrono::steady_clock::now();
    trackGap(last_read_, now, metrics_.max_read_gap_ms);
    const auto count = static_cast<std::size_t>(bytes) / sizeof(float);
    if (size_ >= std::max(startup_frames_, std::min(count, data_.size())))
        started_ = true;
    const auto before = size_;
    const auto step = playback_step_locked(count);
    metrics_.requested += count;
    std::size_t available = 0;
    while (started_ && available < count && size_ > 0) {
        const auto value = sample_locked();
        std::memcpy(destination + available * sizeof(float), &value, sizeof(float));
        ++available;
        advance_locked(step);
    }
    metrics_.delivered += available;
    metrics_.consumed += before - size_;
    std::memset(destination + available * sizeof(float), 0,
                static_cast<std::size_t>(bytes) - available * sizeof(float));
    if (started_ && available < count) {
        ++underruns_;
        phase_ = 0;
        previous_sample_.reset();
    }
    if (trace_) {
        const auto kind = !started_           ? AudioTrace::Kind::prefill
                          : available < count ? AudioTrace::Kind::underrun
                                              : AudioTrace::Kind::read;
        trace_->add({kind, 0, count, available, before, size_}, now);
    }
    return bytes;
}
std::uint64_t AudioBuffer::clear(bool reset_metrics, bool advance_generation) {
    std::lock_guard lock(mutex_);
    if (advance_generation)
        ++generation_;
    clear_locked(reset_metrics);
    return generation_;
}
void AudioBuffer::discard(std::uint64_t generation) {
    std::lock_guard lock(mutex_);
    if (generation == generation_)
        clear_locked(false);
}
void AudioBuffer::clear_locked(bool reset_metrics) {
    if (trace_)
        trace_->add({AudioTrace::Kind::clear, 0, 0, 0, size_, 0});
    if (!reset_metrics)
        metrics_.discarded += size_;
    read_ = size_ = 0;
    started_ = false;
    startup_frames_ = minimum_startup_frames;
    filtered_reserve_ = playback_reserve_frames;
    phase_ = 0;
    previous_sample_.reset();
    metrics_.correction_ppm = 0;
    if (reset_metrics) {
        underruns_ = drops_ = 0;
        metrics_ = {};
        last_read_ = last_push_ = {};
    }
}
AudioBuffer::Metrics AudioBuffer::metrics() {
    std::lock_guard lock(mutex_);
    auto value = metrics_;
    value.queued = size_;
    return value;
}
