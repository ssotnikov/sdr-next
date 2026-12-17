#include "engine.hpp"
#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>
#include <QSysInfo>
#include <QUuid>
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <future>
#include <sdr/path.hpp>
#ifdef Q_OS_WIN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <avrt.h>
#include <QScopeGuard>
#elif defined(Q_OS_LINUX)
#include <time.h>
#endif

namespace {
std::uint32_t traceThreadId() {
#ifdef Q_OS_WIN
    return GetCurrentThreadId();
#else
    return 0;
#endif
}

std::int64_t threadCpuMicros() {
#ifdef Q_OS_WIN
    FILETIME created{}, exited{}, kernel{}, user{};
    if (GetThreadTimes(GetCurrentThread(), &created, &exited, &kernel, &user)) {
        const auto ticks = [](FILETIME time) {
            return (static_cast<std::uint64_t>(time.dwHighDateTime) << 32) | time.dwLowDateTime;
        };
        return static_cast<std::int64_t>((ticks(kernel) + ticks(user)) / 10);
    }
#elif defined(Q_OS_LINUX)
    timespec time{};
    if (clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0)
        return static_cast<std::int64_t>(time.tv_sec) * 1000000 + time.tv_nsec / 1000;
#endif
    return -1;
}

double milliseconds(std::chrono::steady_clock::duration duration) {
    return std::chrono::duration<double, std::milli>(duration).count();
}
void maximum(std::atomic<double> &value, double sample) {
    auto old = value.load(std::memory_order_relaxed);
    while (old < sample && !value.compare_exchange_weak(old, sample, std::memory_order_relaxed)) {
    }
}
std::filesystem::path path(const QString &value) {
    return sdr::path_from_utf8(value.toUtf8().toStdString());
}
void apply_iq_metadata(sdr::Config &config) {
    const QString sidecar = QString::fromStdString(config.file) + ".json";
    QFile file(sidecar);
    if (file.exists()) {
        if (!file.open(QIODevice::ReadOnly))
            throw std::runtime_error("Cannot read IQ metadata");
        QJsonParseError error;
        const auto doc = QJsonDocument::fromJson(file.readAll(), &error);
        if (error.error != QJsonParseError::NoError || !doc.isObject())
            throw std::runtime_error("Invalid IQ metadata JSON");
        const auto meta = doc.object();
        if (meta["version"].toInt() != 1 || meta["datatype"].toString() != "cf32_le" ||
            meta["sample_rate"].toDouble() < 48000)
            throw std::runtime_error("Unsupported IQ metadata version, format or rate");
        if (!meta["complete"].toBool())
            throw std::runtime_error(
                "Incomplete recording: recovery must be explicitly reviewed before playback");
        if (!meta["discontinuities"].toArray().isEmpty())
            throw std::runtime_error(
                "Recording contains IQ gaps: continuous playback would hide them");
        config.sample_rate = meta["sample_rate"].toDouble();
        config.center_hz = meta["center_hz"].toDouble();
    }
}

class PluginSource final : public sdr::Source {
    sdr::PluginInstance instance_;

  public:
    PluginSource(std::shared_ptr<sdr::PluginModule> module, const sdr::Config &c)
        : instance_(std::move(module), c) {}
    bool read(sdr::Block &block) override { return instance_.read(block); }
};
} // namespace

Engine::Engine(AudioBuffer &audio, const QString &device_directory,
               sdr::RecordingOutputFactory recording_outputs)
    : audio_(audio), device_directory_(device_directory.isEmpty()
                                           ? QCoreApplication::applicationDirPath() + "/devices"
                                           : device_directory),
      recording_outputs_(std::move(recording_outputs)) {
    worker_ = std::jthread([this](std::stop_token token) { run(token); });
    post([this] { scan(); });
}
Engine::~Engine() {
    worker_.request_stop();
    if (worker_.joinable())
        worker_.join();
}
bool Engine::post(std::function<void()> command) {
    if (!commands_.push(std::move(command)))
        return false;
    notify_work();
    return true;
}
void Engine::notify_work() {
    {
        std::lock_guard lock(wake_mutex_);
        ++work_revision_;
    }
    wake_.notify_one();
}
ReceiverSnapshot Engine::snapshot() {
    std::lock_guard lock(snapshot_mutex_);
    return snapshot_;
}
void Engine::publish() {
    const auto began = std::chrono::steady_clock::now();
    std::lock_guard lock(snapshot_mutex_);
    current_.max_source_read_ms = max_source_read_ms_;
    current_.max_enqueue_wait_ms = max_enqueue_wait_ms_;
    snapshot_ = current_;
    snapshot_.recording = bool(recording_);
    if (recording_)
        snapshot_.recording_queue = recording_->metrics();
    snapshot_.max_record_write_ms = max_record_write_ms_.load();
    current_.max_publish_ms =
        std::max(current_.max_publish_ms, milliseconds(std::chrono::steady_clock::now() - began));
}
void Engine::event(const QString &code, const QString &message) {
    const QString directory =
        QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
    QDir().mkpath(directory);
    QFile file(directory + "/diagnostics.jsonl");
    if (file.size() > 4 * 1024 * 1024) {
        file.remove();
    }
    if (file.open(QIODevice::WriteOnly | QIODevice::Append)) {
        const QJsonObject object{
            {"time", QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs)},
            {"session", session_id_},
            {"code", code},
            {"message", message}};
        file.write(QJsonDocument(object).toJson(QJsonDocument::Compact) + "\n");
    }
}
void Engine::scan() {
    if (current_.running)
        throw std::runtime_error("Stop RX before scanning devices");
    current_.devices = sdr::enumerate_devices();
    device_registry_.clear();
    device_modules_.clear();
    current_.device_modules.clear();
    current_.device_module_errors.clear();
    const QDir directory(device_directory_);
    for (const auto &name : directory.entryList({"*.json"}, QDir::Files, QDir::Name)) {
        try {
            QFile file(directory.filePath(name));
            if (!file.open(QIODevice::ReadOnly) || file.size() > 65536)
                throw std::runtime_error("Cannot read device manifest");
            QJsonParseError error;
            const auto doc = QJsonDocument::fromJson(file.readAll(), &error);
            if (error.error != QJsonParseError::NoError || !doc.isObject())
                throw std::runtime_error("Invalid device manifest JSON");
            const auto m = doc.object();
            const auto id = m["id"].toString();
            const auto library = m["library"].toString();
            const QString platform =
#ifdef Q_OS_WIN
                "Windows";
#else
                "Linux";
#endif
            if (id.isEmpty() || id.size() > 128 || id.contains(':') ||
                m["version"].toString().isEmpty() || m["license"].toString().isEmpty() ||
                m["kind"].toString() != "device" || m["platform"].toString() != platform ||
                m["arch"].toString() != QSysInfo::currentCpuArchitecture() ||
                m["api_major"].toInt(-1) != SDR_DEVICE_ABI_MAJOR || m["api_minor"].toInt(-1) < 0 ||
                m["api_minor"].toInt() > SDR_DEVICE_ABI_MINOR || library.isEmpty() ||
                library == "." || library == ".." || library.contains('/') ||
                library.contains('\\') || library.contains(':') ||
                QFileInfo(library).fileName() != library)
                throw std::runtime_error("Incompatible device manifest or library path");
            if (current_.device_modules.contains(id))
                throw std::runtime_error("Duplicate device provider ID");
            auto module = std::make_shared<sdr::DeviceModule>(path(directory.filePath(library)),
                                                              id.toStdString());
            auto devices = module->devices();
            for (auto &device : devices) {
                const auto key = device.id;
                device.id = "device:" + id.toStdString() + ":" + key;
                if (device_registry_.contains(device.id))
                    throw std::runtime_error("Duplicate device ID");
                device_registry_.emplace(device.id, DeviceBinding{module, key});
                current_.devices.push_back(std::move(device));
            }
            device_modules_.push_back(std::move(module));
            current_.device_modules.push_back(id);
            event("device.module.loaded", id);
        } catch (const std::exception &e) {
            const auto message = name + ": " + QString::fromUtf8(e.what());
            current_.device_module_errors.push_back(message);
            event("device.module.unavailable", message);
        }
    }
    for (const auto &m : modules_)
        if (m->api().kind == SDR_SOURCE)
            current_.devices.push_back({std::string("plugin:") + m->api().id, m->api().id, {}});
    event("source.scan", QString::number(current_.devices.size()));
}
void Engine::start(const std::string &id, sdr::Config requested) {
    const bool restarting = current_.running;
    current_.configuration_result = "none";
    current_.configuration_message.clear();
    try {
        start_receiver(id, std::move(requested));
        current_.configuration_result = restarting ? "restart" : "applied";
        current_.configuration_message = restarting ? "Configuration applied after RX restart"
                                                   : "Configuration applied";
        event("configuration.result", current_.configuration_result);
        event("rx.start", QString::fromStdString(id));
    } catch (const std::exception &error) {
        if (current_.configuration_result != "unsupported")
            current_.configuration_result = "failed";
        current_.configuration_message = current_.error = QString::fromUtf8(error.what());
        if (current_.state == "Opening")
            current_.state = "Faulted";
        event("configuration.result", current_.configuration_result);
        throw;
    }
}
void Engine::validate_start(const std::string &id, const sdr::Config &requested) {
    if (recording_)
        throw std::runtime_error("Stop recording before changing the receiver configuration");
    if (!std::isfinite(requested.sample_rate) || requested.sample_rate <= 0 ||
        !std::isfinite(requested.center_hz) || !std::isfinite(requested.gain) ||
        !std::isfinite(requested.ppm) || !std::isfinite(requested.offset_hz) ||
        !std::isfinite(requested.squelch_db) || requested.direct_sampling < 0 ||
        requested.direct_sampling > 2)
        throw std::invalid_argument("Invalid receiver configuration");
    if (device_registry_.contains(id)) {
        const auto info = std::find_if(current_.devices.begin(), current_.devices.end(),
                                       [&](const auto &device) { return device.id == id; });
        const auto unsupported = [this](const char *message) {
            current_.configuration_result = "unsupported";
            throw std::invalid_argument(message);
        };
        if (info != current_.devices.end()) {
            if (requested.bias_t && !info->bias_t)
                unsupported("Bias-T is unsupported by this source");
            if (requested.ppm != 0 && !info->ppm)
                unsupported("PPM correction is unsupported by this source");
            if (requested.direct_sampling && !info->direct_sampling)
                unsupported("Direct sampling is unsupported by this source");
            if (requested.gain != 0 && !info->gain)
                unsupported("Gain control is unsupported by this source");
            if (info->gain && (requested.gain < info->min_gain || requested.gain > info->max_gain))
                unsupported("Gain is outside the source range");
            if (info->max_hz > 0 &&
                (requested.center_hz < info->min_hz || requested.center_hz > info->max_hz))
                unsupported("Frequency is outside the source range");
        }
    }
}

void Engine::start_receiver(const std::string &id, sdr::Config requested) {
    validate_start(id, requested);
    stop();
    current_.state = "Opening";
    current_.error.clear();
    publish();
    session_id_ = QUuid::createUuid().toString(QUuid::WithoutBraces);
    config = requested;
    if (id == "file")
        apply_iq_metadata(config);
    auto promise = std::make_shared<std::promise<sdr::Config>>();
    auto ready = promise->get_future();
    std::shared_ptr<sdr::PluginModule> module;
    std::shared_ptr<sdr::DeviceModule> device_module;
    std::string device_key;
    if (id.starts_with("device:")) {
        const auto found = device_registry_.find(id);
        if (found == device_registry_.end())
            throw std::runtime_error("Selected device module is unavailable");
        device_module = found->second.module;
        device_key = found->second.key;
    }
    if (id.starts_with("plugin:")) {
        for (const auto &m : modules_)
            if (id == std::string("plugin:") + m->api().id)
                module = m;
        if (!module)
            throw std::runtime_error("Selected source plugin is unavailable");
    }
    acquisition_done_ = false;
    gaps_ = 0;
    overflows_ = 0;
    max_source_read_ms_ = max_enqueue_wait_ms_ = 0;
    current_.max_source_read_ms = current_.max_enqueue_wait_ms = current_.max_dsp_ms = 0;
    max_record_write_ms_ = 0;
    current_.recording_queue = {};
    current_.max_worker_gap_ms = current_.max_publish_ms = 0;
    current_.max_spectrum_ms = current_.max_audio_push_ms = current_.max_block_ms = 0;
    last_block_time_ = {};
    next_spectrum_time_ = {};
    {
        std::lock_guard lock(failure_mutex_);
        acquisition_failure_.clear();
    }
    const auto initial = config;
    acquisition_ = std::jthread([this, promise, initial, id, module, device_module,
                                 device_key](std::stop_token token) {
        bool announced = false;
        try {
            auto actual = initial;
            std::unique_ptr<sdr::Source> source;
            sdr::DeviceSource *device_source = nullptr;
            if (device_module) {
                auto device = std::make_unique<sdr::DeviceSource>(device_module, device_key, actual);
                device_source = device.get();
                source = std::move(device);
            } else if (module)
                source = std::make_unique<PluginSource>(module, actual);
            else
                source = sdr::open_source(id, actual);
            promise->set_value(actual);
            announced = true;
#ifdef Q_OS_WIN
            HANDLE capture = nullptr;
            if (device_source && qEnvironmentVariableIntValue("SDR_IQ_MMCSS") == 1) {
                DWORD index = 0;
                capture = AvSetMmThreadCharacteristicsW(L"Capture", &index);
                if (capture)
                    qInfo("IQ MMCSS Capture active tid=%lu", GetCurrentThreadId());
                else
                    qWarning("IQ MMCSS Capture unavailable error=%lu", GetLastError());
            }
            const auto release = qScopeGuard([capture] {
                if (capture && !AvRevertMmThreadCharacteristics(capture))
                    qWarning("IQ MMCSS revert failed error=%lu", GetLastError());
            });
#endif
            read_iq(token, *source, device_source, actual.sample_rate);
        } catch (...) {
            if (!announced)
                promise->set_exception(std::current_exception());
            else {
                try {
                    throw;
                } catch (const std::exception &e) {
                    std::lock_guard lock(failure_mutex_);
                    acquisition_failure_ = QString::fromUtf8(e.what());
                }
            }
        }
        acquisition_done_ = true;
        notify_work();
    });
    try {
        config = ready.get();
        using Use = sdr::Demodulator::Use;
        demod_.configure(config, demod_plugin_id.empty() ? Use::demodulate : Use::monitor_for_plugin);
        plugin_demod_.reset();
        if (!demod_plugin_id.empty()) {
            for (const auto &m : modules_)
                if (demod_plugin_id == m->api().id && m->api().kind == SDR_DEMODULATOR)
                    plugin_demod_ = std::make_unique<sdr::PluginInstance>(m, config);
            if (!plugin_demod_)
                throw std::runtime_error("Selected demodulator plugin is unavailable");
        }
        spectrum_result_ = {};
        current_.spectrum.clear();
        spectrum_worker_ = std::jthread([this](std::stop_token token) {
            try {
                calculate_spectrum(token);
            } catch (const std::exception &error) {
                {
                    std::lock_guard lock(failure_mutex_);
                    if (acquisition_failure_.isEmpty())
                        acquisition_failure_ = "Spectrum: " + QString::fromUtf8(error.what());
                }
                notify_work();
            }
        });
    } catch (...) {
        stop_acquisition();
        throw;
    }
    current_.audio_generation = audio_.clear(true, true);
    current_.iq_samples = 0;
    current_.gaps = 0;
    current_.overflows = 0;
    current_.sample_rate = config.sample_rate;
    current_.center_hz = config.center_hz;
    current_.offset_hz = config.offset_hz;
    current_.half_width_hz = plugin_demod_ ? 0.0 : demod_.half_width_hz();
    current_.cutoff_hz = plugin_demod_ ? 0.0 : demod_.cutoff_hz();
    current_.gain = config.gain;
    current_.ppm = config.ppm;
    current_.bias_t = config.bias_t;
    current_.direct_sampling = config.direct_sampling;
    current_.running = true;
    current_.state = "Streaming";
}

void Engine::read_iq(std::stop_token token, sdr::Source &source, sdr::DeviceSource *device_source,
                     double sample_rate) {
    auto deadline = std::chrono::steady_clock::now();
    auto last_data = deadline;
    auto *trace = audio_.trace();
    const auto thread_id = trace ? traceThreadId() : 0;
    while (!token.stop_requested()) {
        auto block = std::make_shared<sdr::Block>();
        sdr::DeviceReadTrace read_trace;
        const auto read_began = std::chrono::steady_clock::now();
        const auto log_read = [&](AudioTrace::Clock::time_point end) {
            if (trace)
                trace->add({AudioTrace::Kind::iq_read, block->sequence, block->samples.size(), 0, 0,
                            0, 0, AudioTrace::micros(end - read_began), -1, thread_id,
                            read_trace.driver.driver_us, read_trace.conversion_us,
                            read_trace.driver.driver_result},
                           end);
        };
        bool has_data;
        try {
            has_data = trace && device_source ? device_source->read(*block, &read_trace)
                                              : source.read(*block);
        } catch (...) {
            log_read(AudioTrace::Clock::now());
            throw;
        }
        const auto read_finished = std::chrono::steady_clock::now();
        maximum(max_source_read_ms_, milliseconds(read_finished - read_began));
        const auto sequence = block->sequence;
        log_read(read_finished);
        if (!has_data)
            break;
        if (block->samples.empty()) {
            if (std::chrono::steady_clock::now() - last_data >= std::chrono::seconds(5))
                throw std::runtime_error("Source timeout: no IQ for 5 seconds");
            continue;
        }
        last_data = std::chrono::steady_clock::now();
        if (block->discontinuity)
            ++gaps_;
        const auto count = block->samples.size();
        const auto enqueue_began = std::chrono::steady_clock::now();
        std::size_t depth = 0;
        const bool enqueued =
            iq_.push_for({std::move(block), read_finished}, iq_wait, token,
                         trace ? &depth : nullptr);
        const auto enqueue_finished = std::chrono::steady_clock::now();
        maximum(max_enqueue_wait_ms_, milliseconds(enqueue_finished - enqueue_began));
        if (trace)
            trace->add({AudioTrace::Kind::iq_enqueue, sequence, count, enqueued ? count : 0,
                        depth - static_cast<std::size_t>(enqueued), depth, 0,
                        AudioTrace::micros(enqueue_finished - enqueue_began), -1, thread_id},
                       enqueue_finished);
        if (!enqueued) {
            if (token.stop_requested())
                break;
            ++overflows_;
            throw std::runtime_error(
                "IQ queue overflow: processing/storage cannot keep up; RX stopped");
        }
        notify_work();
        if (source.paced()) {
            // Allow ordinary timer jitter, but cap catch-up after a long scheduler stall.
            deadline = std::max(deadline,
                                std::chrono::steady_clock::now() - std::chrono::milliseconds(20));
            deadline += std::chrono::duration_cast<std::chrono::steady_clock::duration>(
                std::chrono::duration<double>(count / sample_rate));
            while (!token.stop_requested() && std::chrono::steady_clock::now() < deadline)
                std::this_thread::sleep_for(
                    std::min(std::chrono::milliseconds(2),
                             std::chrono::duration_cast<std::chrono::milliseconds>(
                                 deadline - std::chrono::steady_clock::now())));
        }
    }
}

void Engine::calculate_spectrum(std::stop_token token) {
    auto *trace = audio_.trace();
    for (;;) {
        std::unique_lock lock(spectrum_mutex_);
        if (!spectrum_ready_.wait(lock, token, [this] { return bool(spectrum_pending_); }))
            return;
        auto block = std::move(spectrum_pending_);
        lock.unlock();
        const auto start = AudioTrace::Clock::now();
        const auto cpu = trace ? threadCpuMicros() : -1;
        auto bins = sdr::spectrum(block->samples);
        const auto end = AudioTrace::Clock::now();
        if (trace) {
            const auto used = threadCpuMicros();
            trace->add({AudioTrace::Kind::spectrum, block->sequence, block->samples.size(),
                        bins.size(), 0, 0, 0, AudioTrace::micros(end - start),
                        cpu >= 0 && used >= cpu ? used - cpu : -1, traceThreadId()}, end);
        }
        lock.lock();
        spectrum_result_.bins = std::move(bins);
        spectrum_result_.ready_us = AudioTrace::micros(end.time_since_epoch());
        spectrum_result_.peak_ms = std::max(spectrum_result_.peak_ms, milliseconds(end - start));
        lock.unlock();
        notify_work();
    }
}

void Engine::take_spectrum() {
    std::lock_guard lock(spectrum_mutex_);
    if (!spectrum_result_.bins.empty()) {
        current_.spectrum.swap(spectrum_result_.bins);
        spectrum_result_.bins.clear();
        current_.max_spectrum_ms = spectrum_result_.peak_ms;
        current_.spectrum_ready_us = spectrum_result_.ready_us;
        ++current_.frame;
    }
}

void Engine::stop_acquisition() {
    acquisition_.request_stop();
    if (acquisition_.joinable())
        acquisition_.join();
    iq_.clear();
    if (spectrum_worker_.joinable()) {
        spectrum_worker_.request_stop();
        spectrum_worker_.join();
        take_spectrum();
    }
}

void Engine::stop() {
    if (current_.running) {
        current_.state = "Stopping";
        publish();
    }
    stop_acquisition();
    plugin_demod_.reset();
    current_.audio_generation = audio_.clear(false, true);
    stop_record();
    finish_record();
    current_.running = false;
    current_.queue_depth = 0;
    current_.gaps = gaps_;
    current_.overflows = overflows_;
    current_.state = "Ready";
    event("rx.stop", {});
}
void Engine::record(const QString &directory, bool wav, bool raw) {
    if (!current_.running || recording_ || (!wav && !raw))
        throw std::runtime_error("Recording needs active RX and at least one format");
    auto measure = [this](std::uint64_t sequence, std::size_t frames, auto begin, auto end) {
        maximum(max_record_write_ms_, milliseconds(end - begin));
        if (auto *trace = audio_.trace())
            trace->add({AudioTrace::Kind::record, sequence, frames, 0, 0, 0, 0,
                        AudioTrace::micros(end - begin), -1, traceThreadId()}, end);
    };
    recording_ = std::make_unique<RecordingWorker>(
        directory, wav, raw, config, recording_outputs_, measure,
        [this](const QString &code, const QString &message) { event(code, message); },
        [this] { notify_work(); });
    current_.error.clear();
}
void Engine::stop_record(bool complete) {
    if (recording_)
        recording_->stop(complete);
}
void Engine::finish_record() {
    if (!recording_)
        return;
    const auto error = recording_->join();
    current_.recording_queue = recording_->metrics();
    current_.recording_queue.depth = 0;
    recording_.reset();
    if (!error.isEmpty())
        current_.error = error;
}
void Engine::load_plugin(const QString &manifest) {
    if (current_.running)
        throw std::runtime_error("Stop RX before installing a trusted plugin");
    QFile file(manifest);
    if (!file.open(QIODevice::ReadOnly) || file.size() > 65536)
        throw std::runtime_error("Cannot read plugin manifest");
    QJsonParseError parse;
    const auto document = QJsonDocument::fromJson(file.readAll(), &parse);
    if (parse.error != QJsonParseError::NoError || !document.isObject())
        throw std::runtime_error("Invalid plugin manifest JSON");
    const auto m = document.object();
    const auto id = m["id"].toString();
    const auto kind = m["kind"].toString();
    const auto library = m["library"].toString();
    const QString platform =
#ifdef Q_OS_WIN
        "Windows";
#else
        "Linux";
#endif
    if (id.isEmpty() || m["version"].toString().isEmpty() || m["license"].toString().isEmpty() ||
        m["platform"].toString() != platform ||
        m["arch"].toString() != QSysInfo::currentCpuArchitecture() ||
        m["api_major"].toInt() != SDR_ABI_MAJOR || m["api_minor"].toInt(-1) < 0 ||
        m["api_minor"].toInt() > SDR_ABI_MINOR || (kind != "source" && kind != "demodulator") ||
        library.isEmpty() || QFileInfo(library).fileName() != library || library == "." ||
        library == "..")
        throw std::runtime_error("Incompatible plugin manifest or library path");
    for (const auto &module : modules_)
        if (id == QString::fromUtf8(module->api().id))
            throw std::runtime_error("Duplicate plugin identity");
    const auto full = QFileInfo(manifest).absoluteDir().filePath(library);
    auto module = std::make_shared<sdr::PluginModule>(
        path(full), id.toStdString(), kind == "source" ? SDR_SOURCE : SDR_DEMODULATOR);
    modules_.push_back(module);
    current_.plugins.push_back(id);
    if (kind == "demodulator")
        current_.demods.push_back(id);
    scan();
    event("plugin.load", id);
}
void Engine::unload_plugins() {
    if (current_.running)
        throw std::runtime_error("Stop RX before unloading source/demodulator plugins");
    plugin_demod_.reset();
    modules_.clear();
    current_.plugins.clear();
    current_.demods = {"AM", "NFM", "WFM"};
    demod_plugin_id.clear();
    scan();
    event("plugin.unload", {});
}
void Engine::run(std::stop_token token) {
#ifdef Q_OS_WIN
    const auto thread = GetCurrentThread();
    if (GetThreadPriority(thread) == THREAD_PRIORITY_NORMAL &&
        !SetThreadPriority(thread, THREAD_PRIORITY_ABOVE_NORMAL))
        qWarning("Cannot raise DSP thread priority");
#endif
    while (!token.stop_requested()) {
        const auto observed_revision = work_revision_.load();
        bool worked = false;
        try {
            if (recording_ && recording_->done())
                finish_record();
            while (auto command = commands_.pop()) {
                worked = true;
                try {
                    (*command)();
                } catch (const std::exception &e) {
                    current_.error = QString::fromUtf8(e.what());
                    event("command.error", current_.error);
                    if (current_.state == "Opening")
                        current_.state = "Faulted";
                }
            }
            if (current_.running) {
                take_spectrum();
                // Preserve a worker stall even if acquisition faults before another block is
                // popped.
                if (last_block_time_ != std::chrono::steady_clock::time_point{})
                    current_.max_worker_gap_ms =
                        std::max(current_.max_worker_gap_ms,
                                 milliseconds(std::chrono::steady_clock::now() - last_block_time_));
                QString failure;
                {
                    std::lock_guard lock(failure_mutex_);
                    failure = acquisition_failure_;
                }
                auto *trace = audio_.trace();
                const auto trace_gap = [&](auto end) {
                    if (!trace || last_block_time_ == AudioTrace::Clock::time_point{})
                        return;
                    const auto gap = AudioTrace::micros(end - last_block_time_);
                    if (gap >= AudioTrace::gap_trigger_us)
                        trace->add({AudioTrace::Kind::worker_gap, last_block_sequence_, 0, 0,
                                    0, 0, 0, gap, -1, traceThreadId()}, end);
                };
                if (!failure.isEmpty()) {
                    trace_gap(AudioTrace::Clock::now());
                    throw std::runtime_error(failure.toStdString());
                }
                std::size_t depth = 0;
                if (auto pending = iq_.pop(trace ? &depth : nullptr)) {
                    worked = true;
                    const auto began = std::chrono::steady_clock::now();
                    if (last_block_time_ != std::chrono::steady_clock::time_point{})
                        current_.max_worker_gap_ms = std::max(
                            current_.max_worker_gap_ms, milliseconds(began - last_block_time_));
                    trace_gap(began);
                    last_block_sequence_ = pending->block->sequence;
                    last_block_time_ = began;
                    const auto &b = *pending->block;
                    const auto thread_id = trace ? traceThreadId() : 0;
                    if (trace)
                        trace->add({AudioTrace::Kind::iq_dequeue, b.sequence, b.samples.size(),
                                    b.samples.size(), depth + 1, depth, 0,
                                    AudioTrace::micros(began - pending->read_finished), -1,
                                    thread_id},
                                   began);
                    if (b.discontinuity) {
                        if (plugin_demod_)
                            throw std::runtime_error("Plugin processing stopped after IQ "
                                                     "discontinuity; reset requires restart");
                        demod_.configure(config);
                    }
                    const auto cpu_began = trace ? threadCpuMicros() : -1;
                    const auto dsp_began = std::chrono::steady_clock::now();
                    demod_.process(b.samples, audio_block_);
                    if (plugin_demod_)
                        plugin_demod_->process(b.samples, audio_block_);
                    const auto dsp_finished = std::chrono::steady_clock::now();
                    current_.max_dsp_ms =
                        std::max(current_.max_dsp_ms,
                                 milliseconds(dsp_finished - dsp_began));
                    if (trace) {
                        const auto cpu_finished = threadCpuMicros();
                        trace->add({AudioTrace::Kind::dsp, b.sequence, b.samples.size(),
                                    audio_block_.size(), 0, 0, 0,
                                    AudioTrace::micros(dsp_finished - dsp_began),
                                    cpu_began >= 0 && cpu_finished >= cpu_began
                                        ? cpu_finished - cpu_began : -1, thread_id}, dsp_finished);
                    }
                    const auto push_began = std::chrono::steady_clock::now();
                    audio_.push(audio_block_, b.sequence);
                    current_.max_audio_push_ms =
                        std::max(current_.max_audio_push_ms,
                                 milliseconds(std::chrono::steady_clock::now() - push_began));
                    if (recording_) {
                        const auto record_error = recording_->submit(pending->block, audio_block_);
                        if (!record_error.isEmpty())
                            current_.error = record_error;
                    }
                    current_.iq_samples += b.samples.size();
                    current_.power_db = demod_.power_db();
                    if (began >= next_spectrum_time_) {
                        constexpr auto period = std::chrono::milliseconds(40);
                        if (next_spectrum_time_ == std::chrono::steady_clock::time_point{})
                            next_spectrum_time_ = began;
                        next_spectrum_time_ += period * (1 + (began - next_spectrum_time_) / period);
                        {
                            std::lock_guard lock(spectrum_mutex_);
                            spectrum_pending_ = pending->block;
                        }
                        spectrum_ready_.notify_one();
                    }
                    current_.processing_ms = std::chrono::duration<double, std::milli>(
                                                 std::chrono::steady_clock::now() - began)
                                                 .count();
                    current_.max_block_ms = std::max(current_.max_block_ms, current_.processing_ms);
                } else if (acquisition_done_) {
                    stop();
                    current_.state = "Ready";
                }
                current_.queue_depth = iq_.size();
                current_.gaps = gaps_;
                current_.overflows = overflows_;
            }
        } catch (const std::exception &e) {
            const auto message = QString::fromUtf8(e.what());
            try {
                stop_record(false);
                stop();
            } catch (...) {
            }
            current_.state = "Faulted";
            current_.running = false;
            current_.error = message;
            event("error", message);
        }
        if (!worked)
            ++current_.idle_waits;
        publish();
        if (!worked) {
            std::unique_lock lock(wake_mutex_);
            wake_.wait(lock, token, [this, observed_revision] {
                return work_revision_.load() != observed_revision;
            });
        }
    }
    try {
        stop();
    } catch (...) {
    }
}
