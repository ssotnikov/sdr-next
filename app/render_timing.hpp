#pragma once
#include <QtGlobal>
#include <algorithm>
#include <chrono>
#include <mutex>

// Latest-only handoff. The GUI may publish again while the render thread swaps.
class RenderTiming {
  public:
    struct Peak {
        qint64 gap = -1, age = -1, publish = -1, sync = -1, swap = -1;
    };
    struct Snapshot {
        qint64 published = 0, synchronized = 0, presented = 0, swaps = 0;
        qint64 skipped_gui = 0, skipped_sync = 0, skipped_swap = 0;
        Peak peak;
        bool exposed = false;
        int exposure_changes = 0;
        qint64 restore_us = -1;
        bool awaiting_fresh_frame = false;
    };
    static qint64 now() {
        return std::chrono::duration_cast<std::chrono::microseconds>(
                   std::chrono::steady_clock::now().time_since_epoch()).count();
    }
    void exposure(bool exposed, qint64 time = now()) {
        std::lock_guard lock(mutex_);
        if (stats_.exposed == exposed)
            return;
        stats_.exposed = exposed;
        ++stats_.exposure_changes;
        stats_.awaiting_fresh_frame = exposed;
        restored_at_ = time;
    }
    void publish(qint64 frame, qint64 ready, qint64 time = now()) {
        std::lock_guard lock(mutex_);
        if (latest_.id && frame > latest_.id)
            stats_.skipped_gui += frame - latest_.id - 1;
        if (latest_.id != synced_.id)
            ++stats_.skipped_sync;
        latest_ = {frame, ready, time, 0};
        ++stats_.published;
        stats_.peak.publish = std::max(stats_.peak.publish, time - ready);
    }
    void sync(qint64 time = now()) {
        std::lock_guard lock(mutex_);
        if (latest_.id == synced_.id)
            return;
        if (synced_.id != shown_)
            ++stats_.skipped_swap;
        synced_ = latest_;
        synced_.sync = time;
        ++stats_.synchronized;
        stats_.peak.sync = std::max(stats_.peak.sync, time - synced_.published);
    }
    void swap(qint64 time = now()) {
        std::lock_guard lock(mutex_);
        ++stats_.swaps;
        if (synced_.id == shown_)
            return;
        auto &peak = stats_.peak;
        if (shown_)
            peak.gap = std::max(peak.gap, time - last_swap_);
        peak.age = std::max(peak.age, time - synced_.ready);
        peak.swap = std::max(peak.swap, time - synced_.sync);
        last_swap_ = time;
        shown_ = synced_.id;
        ++stats_.presented;
        // A swap of a cached FFT does not prove that live updates resumed.
        if (stats_.awaiting_fresh_frame && synced_.ready >= restored_at_) {
            stats_.restore_us = std::max(stats_.restore_us, time - restored_at_);
            stats_.awaiting_fresh_frame = false;
        }
    }
    Snapshot take() {
        std::lock_guard lock(mutex_);
        const auto result = stats_;
        stats_.peak = {};
        stats_.exposure_changes = 0;
        stats_.restore_us = -1;
        return result;
    }

  private:
    struct Frame {
        qint64 id = 0, ready = 0, published = 0, sync = 0;
    };
    std::mutex mutex_;
    Frame latest_, synced_;
    qint64 shown_ = 0, last_swap_ = 0, restored_at_ = 0;
    Snapshot stats_;
};
