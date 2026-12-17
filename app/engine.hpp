#pragma once
#include "audio_buffer.hpp"
#include "recording_worker.hpp"
#include <QStringList>
#include <atomic>
#include <condition_variable>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <sdr/bounded_queue.hpp>
#include <sdr/device.hpp>
#include <sdr/dsp.hpp>
#include <sdr/plugin.hpp>
#include <sdr/recording.hpp>
#include <thread>

struct ReceiverSnapshot {
    QString state = "Idle", error;
    QString configuration_result = "none", configuration_message;
    bool running = false, recording = false;
    std::vector<sdr::DeviceInfo> devices;
    QStringList demods{"AM", "NFM", "WFM"}, plugins;
    QStringList device_modules, device_module_errors;
    std::vector<float> spectrum;
    qint64 spectrum_ready_us = 0;
    std::uint64_t frame = 0, iq_samples = 0, gaps = 0, overflows = 0;
    std::uint64_t audio_generation = 0;
    double sample_rate = 2400000, center_hz = 100000000, power_db = -120, processing_ms = 0;
    double offset_hz = 0, cutoff_hz = 0, half_width_hz = 0;
    double gain = 0, ppm = 0;
    bool bias_t = false;
    int direct_sampling = 0;
    std::size_t queue_depth = 0;
    RecordingWorker::Metrics recording_queue;
    double max_source_read_ms = 0, max_enqueue_wait_ms = 0, max_dsp_ms = 0;
    double max_record_write_ms = 0, max_worker_gap_ms = 0, max_publish_ms = 0;
    double max_spectrum_ms = 0, max_audio_push_ms = 0, max_block_ms = 0;
    std::uint64_t idle_waits = 0;
};
class Engine {
  public:
    // ADR-060: 211 full blocks arrive during the observed 1436 ms stall at 2.4 MSPS.
    static constexpr std::size_t iq_capacity = 256;
    static constexpr std::size_t iq_trace_threshold = 8;
    static constexpr std::chrono::milliseconds iq_wait{60};
    explicit Engine(AudioBuffer &, const QString &device_directory = {},
                    sdr::RecordingOutputFactory recording_outputs = {});
    ~Engine();
    bool post(std::function<void()>);
    ReceiverSnapshot snapshot();
    void scan();
    void start(const std::string &, sdr::Config);
    void stop();
    void record(const QString &, bool, bool);
    void stop_record(bool complete = true);
    void load_plugin(const QString &);
    void unload_plugins();
    sdr::Config config;
    std::string demod_plugin_id;

  private:
    AudioBuffer &audio_;
    sdr::BoundedQueue<std::function<void()>> commands_{32};
    struct PendingIq {
        std::shared_ptr<const sdr::Block> block;
        AudioTrace::Clock::time_point read_finished;
    };
    sdr::BoundedQueue<PendingIq> iq_{iq_capacity};
    std::jthread worker_, acquisition_;
    std::mutex snapshot_mutex_, failure_mutex_;
    std::mutex wake_mutex_;
    std::condition_variable_any wake_;
    std::atomic<std::uint64_t> work_revision_{0};
    ReceiverSnapshot snapshot_, current_;
    QString acquisition_failure_;
    std::atomic<bool> acquisition_done_{false};
    std::atomic<std::uint64_t> gaps_{0}, overflows_{0};
    std::atomic<double> max_source_read_ms_{0}, max_enqueue_wait_ms_{0};
    std::vector<std::shared_ptr<sdr::PluginModule>> modules_;
    struct DeviceBinding {
        std::shared_ptr<sdr::DeviceModule> module;
        std::string key;
    };
    std::map<std::string, DeviceBinding> device_registry_;
    std::vector<std::shared_ptr<sdr::DeviceModule>> device_modules_;
    QString device_directory_;
    std::unique_ptr<sdr::PluginInstance> plugin_demod_;
    sdr::Demodulator demod_;
    std::vector<float> audio_block_;
    sdr::RecordingOutputFactory recording_outputs_;
    std::unique_ptr<RecordingWorker> recording_;
    std::atomic<double> max_record_write_ms_{0};
    void finish_record();
    QString session_id_;
    std::chrono::steady_clock::time_point next_spectrum_time_{};
    std::chrono::steady_clock::time_point last_block_time_{};
    std::uint64_t last_block_sequence_ = 0;
    void validate_start(const std::string &, const sdr::Config &);
    void start_receiver(const std::string &, sdr::Config);
    struct SpectrumResult {
        std::vector<float> bins;
        qint64 ready_us = 0;
        double peak_ms = 0;
    };
    std::mutex spectrum_mutex_;
    std::condition_variable_any spectrum_ready_;
    std::shared_ptr<const sdr::Block> spectrum_pending_;
    SpectrumResult spectrum_result_;
    std::jthread spectrum_worker_;
    void calculate_spectrum(std::stop_token);
    void take_spectrum();
    void read_iq(std::stop_token, sdr::Source &, sdr::DeviceSource *, double sample_rate);
    void stop_acquisition();
    void run(std::stop_token);
    void publish();
    void event(const QString &, const QString &);
    void notify_work();
};
