#pragma once

#include <atomic>
#include <chrono>
#include <cstdint>
#include <memory>
#include <vector>

class AudioTrace {
  public:
    using Clock = std::chrono::steady_clock;
    enum class Kind {
        iq_read, iq_enqueue, dsp, push, drop, read, prefill, underrun, clear, record, sink_state,
        iq_dequeue, spectrum, worker_gap
    };
    struct Event {
        Kind kind;
        std::uint64_t block = 0;
        std::size_t frames = 0, actual = 0, before = 0, after = 0;
        std::int64_t time_us = 0, duration_us = 0;
        std::int64_t thread_cpu_us = -1;
        std::uint32_t thread_id = 0;
        std::int64_t driver_us = -1, conversion_us = -1;
        std::int32_t driver_result = 0;

        std::size_t iqDepth() const {
            if (kind == Kind::iq_enqueue)
                return after;
            return kind == Kind::iq_dequeue ? before : 0;
        }
    };
    static constexpr std::int64_t gap_trigger_us = 100000;
    static constexpr std::size_t capacity = 32768;

    struct Losses {
        std::uint64_t full, contention;
        std::uint64_t total() const { return full + contention; }
    };

    // Multiple producers, one collector. Reserve first, publish only after the copy.
    void add(Event event, Clock::time_point end = Clock::now()) {
        event.time_us = offsetMicros(end);
        auto pos = reserved_.load(std::memory_order_relaxed);
        for (unsigned attempt = 0; attempt < 128; ++attempt) {
            const auto head = consumed_.load(std::memory_order_acquire);
            if (pos < head) {
                pos = reserved_.load(std::memory_order_relaxed);
                continue;
            }
            if (pos - head >= capacity) {
                full_.fetch_add(1, std::memory_order_relaxed);
                return;
            }
            if (reserved_.compare_exchange_strong(pos, pos + 1, std::memory_order_relaxed)) {
                auto &slot = slots_[pos % capacity];
                slot.event = event;
                slot.ready.store(true, std::memory_order_release);
                return;
            }
        }
        contention_.fetch_add(1, std::memory_order_relaxed);
    }

    void take(std::vector<Event> &batch) {
        batch.clear();
        batch.reserve(capacity);
        auto head = consumed_.load(std::memory_order_relaxed);
        const auto limit = reserved_.load(std::memory_order_relaxed);
        while (head != limit) {
            auto &slot = slots_[head % capacity];
            // Leave an unfinished reservation for the next poll, preserving order.
            if (!slot.ready.load(std::memory_order_acquire))
                break;
            batch.push_back(slot.event);
            slot.ready.store(false, std::memory_order_relaxed);
            consumed_.store(++head, std::memory_order_release);
        }
    }

    Losses losses() const {
        return {full_.load(std::memory_order_relaxed), contention_.load(std::memory_order_relaxed)};
    }
    std::uint64_t lost() const { return losses().total(); }
    std::int64_t offsetMicros(Clock::time_point time) const { return micros(time - origin_); }
    static std::int64_t micros(Clock::duration value) {
        return std::chrono::duration_cast<std::chrono::microseconds>(value).count();
    }

  private:
    const Clock::time_point origin_ = Clock::now();
    struct Slot {
        Event event{};
        std::atomic<bool> ready{false};
    };
    static_assert(std::atomic<std::uint64_t>::is_always_lock_free &&
                  std::atomic<bool>::is_always_lock_free);
    std::unique_ptr<Slot[]> slots_ = std::make_unique<Slot[]>(capacity);
    std::atomic<std::uint64_t> reserved_{0}, consumed_{0};
    std::atomic<std::uint64_t> full_{0}, contention_{0};
};

// Collector only. A written batch is never retained as the next pre-trigger batch.
class TraceWindow {
    std::vector<AudioTrace::Event> previous_;
    bool started_ = false, followup_ = false;

  public:
    template <class Write>
    bool collect(std::vector<AudioTrace::Event> &batch, bool trigger, Write write) {
        if (trigger || followup_ || (!started_ && !batch.empty())) {
            if (!write(previous_) || !write(batch))
                return false;
            previous_.clear();
            started_ = true;
        } else {
            previous_.swap(batch);
        }
        followup_ = trigger;
        return true;
    }
};
