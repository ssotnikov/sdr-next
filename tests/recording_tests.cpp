#include "engine.hpp"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QtEndian>
#include <algorithm>
#include <cerrno>
#include <cmath>
#include <fstream>
#include <iostream>
#include <limits>
#include <sstream>
#include <stdexcept>
#include <sdr/path.hpp>

namespace {
void check(bool value, const char *message) {
    if (!value)
        throw std::runtime_error(message);
}
template <class F> void wait(F condition, const char *message) {
    for (int i = 0; i < 1000; ++i) {
        if (condition())
            return;
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    throw std::runtime_error(message);
}
template <class F> void fails(F operation, const char *message) {
    bool failed = false;
    try { operation(); } catch (const std::exception &) { failed = true; }
    check(failed, message);
}
struct Fault {
    std::size_t remaining = std::numeric_limits<std::size_t>::max();
    bool deny = false, flush = false, close = false;
    int delay_ms = 0;
    bool gate_close = false, crash = false;
    std::atomic<bool> in_close{false};
    std::atomic<bool> in_write{false};
    std::atomic<bool> release{false};
    unsigned closes = 0;
};
class FaultBuffer final : public std::streambuf {
    std::streambuf *file_;
    std::shared_ptr<Fault> fault_;
    bool delayed_ = false;
  public:
    FaultBuffer(std::streambuf *file, std::shared_ptr<Fault> fault)
        : file_(file), fault_(std::move(fault)) {}
    std::streamsize xsputn(const char *data, std::streamsize count) override {
        if (!delayed_ && fault_->delay_ms && count > 44) {
            delayed_ = true;
            fault_->in_write = true;
            if (fault_->delay_ms < 0)
                wait([&] { return fault_->release.load(); }, "Writer gate timed out");
            else
                std::this_thread::sleep_for(std::chrono::milliseconds(fault_->delay_ms));
            fault_->in_write = false;
        }
        const auto permitted = std::min<std::size_t>(static_cast<std::size_t>(count), fault_->remaining);
        const auto written = file_->sputn(data, static_cast<std::streamsize>(permitted));
        fault_->remaining -= static_cast<std::size_t>(written);
        if (written != count)
            errno = ENOSPC;
        return written;
    }
    int_type overflow(int_type value) override {
        if (traits_type::eq_int_type(value, traits_type::eof()))
            return traits_type::not_eof(value);
        const auto c = traits_type::to_char_type(value);
        return xsputn(&c, 1) == 1 ? value : traits_type::eof();
    }
    pos_type seekpos(pos_type pos, std::ios_base::openmode which) override {
        return file_->pubseekpos(pos, which);
    }
    pos_type seekoff(off_type offset, std::ios_base::seekdir direction,
                     std::ios_base::openmode which) override {
        return file_->pubseekoff(offset, direction, which);
    }
    int sync() override { return fault_->flush ? -1 : file_->pubsync(); }
};
class FaultOutput final : public sdr::RecordingOutput {
    std::unique_ptr<sdr::RecordingOutput> file_;
    std::shared_ptr<Fault> fault_;
    FaultBuffer buffer_;
    std::ostream stream_;
  public:
    FaultOutput(const std::filesystem::path &path, std::shared_ptr<Fault> fault)
        : file_(sdr::open_recording_output(path)), fault_(std::move(fault)),
          buffer_(file_->stream().rdbuf(), fault_), stream_(&buffer_) {}
    std::ostream &stream() override { return stream_; }
    void close() override {
        if (fault_->crash)
            std::_Exit(42);
        if (fault_->gate_close) {
            fault_->in_close = true;
            wait([&] { return fault_->release.load(); }, "Close gate timed out");
            fault_->in_close = false;
        }
        ++fault_->closes;
        file_->close();
        if (fault_->close)
            throw std::runtime_error("Injected close failure");
    }
};
sdr::RecordingOutputFactory factory(std::shared_ptr<Fault> fault, bool raw_only = false) {
    return [fault = std::move(fault), raw_only](const std::filesystem::path &path)
               -> std::unique_ptr<sdr::RecordingOutput> {
        if (raw_only && path.extension() != ".cf32")
            return sdr::open_recording_output(path);
        if (fault->deny)
            throw std::runtime_error("Injected permission denied");
        return std::make_unique<FaultOutput>(path, fault);
    };
}
void writer_faults(const std::filesystem::path &root) {
    for (bool wav : {false, true}) {
        auto fault = std::make_shared<Fault>();
        fault->remaining = 60;
        if (wav) {
            sdr::WavWriter writer(factory(fault));
            writer.open(root / "partial.wav");
            fails([&] { writer.write(std::vector<float>(128, .25f)); }, "WAV short write rejected");
            check(writer.samples() == 0, "Failed WAV block does not advance samples");
            fails([&] { writer.close(); }, "WAV short write stays incomplete");
        } else {
            sdr::IqWriter writer(factory(fault));
            writer.open(root / "partial.cf32");
            fails([&] { writer.write(std::vector<sdr::IQ>(128)); }, "IQ short write rejected");
            check(writer.samples() == 0, "Failed IQ block does not advance samples");
            fails([&] { writer.close(); }, "IQ short write stays incomplete");
        }
        check(fault->closes == 1, "Failed output is still explicitly closed");
    }
    for (bool close : {false, true}) {
        auto fault = std::make_shared<Fault>();
        fault->close = close;
        fault->flush = !close;
        sdr::WavWriter writer(factory(fault));
        writer.open(root / "finalize.wav");
        writer.write(std::vector<float>(128, .25f));
        fails([&] { writer.close(); }, "Flush/close failure cannot finalize WAV successfully");
        check(fault->closes == 1, "Finalization always attempts close");
    }
    const auto denied = root / "denied.cf32";
    { std::ofstream file(denied); file << "preserved"; }
    std::filesystem::permissions(denied, std::filesystem::perms::owner_read,
                                std::filesystem::perm_options::replace);
    bool denied_open = false;
    try { sdr::IqWriter writer; writer.open(denied); }
    catch (const std::exception &) { denied_open = true; }
    std::filesystem::permissions(denied, std::filesystem::perms::owner_all,
                                std::filesystem::perm_options::replace);
    check(denied_open, "Real read-only file denies recording open");
    std::ifstream preserved(denied);
    std::string text;
    preserved >> text;
    check(text == "preserved", "Denied recording preserves the existing file");
#ifdef __linux__
    sdr::IqWriter full;
    full.open("/dev/full");
    fails([&] { full.write(std::vector<sdr::IQ>(sdr::block_size)); }, "Real /dev/full rejects IQ");
    check(full.samples() == 0, "Real ENOSPC keeps sample count unchanged");
    fails([&] { full.close(); }, "Real ENOSPC stays incomplete");
#endif
}
void check_open_cleanup(const QString &root) {
    QTemporaryDir directory(root + "/cleanup-XXXXXX");
    check(directory.isValid(), "Cleanup recording folder");
    auto wav = std::make_shared<Fault>();
    wav->close = true;
    auto raw = std::make_shared<Fault>();
    sdr::RecordingOutputFactory outputs = [=](const std::filesystem::path &path) {
        const bool iq = path.extension() == ".cf32";
        auto output = std::make_unique<FaultOutput>(path, iq ? raw : wav);
        if (iq)
            output->stream().setstate(std::ios::badbit);
        return output;
    };
    AudioBuffer audio;
    Engine engine(audio, {}, outputs);
    engine.post([&] { engine.start("synthetic", {}); });
    wait([&] { return engine.snapshot().running; }, "RX starts for cleanup test");
    engine.post([&] { engine.record(directory.path(), true, true); });
    wait([&] { return !engine.snapshot().error.isEmpty(); }, "Open failure observed");
    check(wav->closes == 1 && raw->closes == 1,
          "Failed WAV cleanup must not skip closing the failed IQ output");
    check(engine.snapshot().running && !engine.snapshot().recording,
          "Open cleanup failure preserves RX and disables recording");
}
void engine_fault(const QString &root, int mode) {
    QTemporaryDir directory(root + "/case-XXXXXX");
    check(directory.isValid(), "Isolated engine recording folder");
    auto fault = std::make_shared<Fault>();
    fault->deny = mode == 0;
    if (mode == 1) fault->remaining = 60;
    fault->flush = mode == 2;
    fault->close = mode == 3;
    if (mode == 4) fault->delay_ms = -1;
    AudioBuffer audio(true);
    Engine engine(audio, {}, factory(fault, mode != 0));
    check(engine.post([&] { sdr::Config c; engine.start("synthetic", c); }), "Start accepted");
    wait([&] { return engine.snapshot().running; }, "RX starts without a physical device");
    engine.post([&] { engine.record(directory.path(), true, true); });
    if (mode == 4) {
        wait([&] { return fault->in_write.load(); }, "First IQ write blocked");
        const auto initial = engine.snapshot().iq_samples;
        wait([&] {
            return engine.snapshot().iq_samples >=
                   initial + (RecordingWorker::capacity + 2) * sdr::block_size;
        }, "RX advances beyond full recording FIFO");
        check(engine.snapshot().error.contains("recording queue full"),
              "Overload is visible before a blocked writer returns");
        const auto queue = engine.snapshot().recording_queue;
        check(queue.depth == RecordingWorker::capacity && queue.peak == queue.depth &&
                  queue.overflows == 1, "Full queue includes in-flight write and rejects once");
        fault->release = true;
    }
    if (mode == 2 || mode == 3) {
        wait([&] { return engine.snapshot().recording; }, "Recording starts before finalization failure");
        engine.post([&] { engine.stop_record(); });
    }
    wait([&] { return !engine.snapshot().error.isEmpty() && !engine.snapshot().recording; },
         "Recording failure becomes visible");
    const auto snapshot = engine.snapshot();
    check(snapshot.running && snapshot.state == "Streaming" && snapshot.overflows == 0 &&
              snapshot.error.contains("incomplete"),
          "Recording failure preserves healthy RX and reports incomplete");
    if (mode == 4)
        check(snapshot.error.contains("recording queue full"), "Writer overload is distinct from IQ loss");
    if (mode != 0) {
        const auto files = QDir(directory.path()).entryList({"*.cf32.json"}, QDir::Files);
        check(files.size() == 1, "Raw metadata exists");
        QFile file(QDir(directory.path()).filePath(files.front()));
        check(file.open(QIODevice::ReadOnly), "Read failure sidecar");
        const auto metadata = QJsonDocument::fromJson(file.readAll()).object();
        check(!metadata["complete"].toBool(true), "Failed recording cannot become complete");
        if (mode == 4)
            check(metadata["samples"].toInteger() == RecordingWorker::capacity * sdr::block_size,
                  "Only the bounded, accepted prefix reaches storage");
    }
    check(snapshot.recording_queue.depth == 0 &&
              snapshot.recording_queue.overflows == (mode == 4 ? 1u : 0u),
          "Final status retains queue rejection only for overflow");
    if (mode == 4) {
        engine.post([&] { engine.record(directory.path(), true, false); });
        wait([&] { return engine.snapshot().recording; }, "Restart recording after overload");
        const auto restarted = engine.snapshot();
        check(restarted.recording_queue.overflows == 0 &&
                  restarted.recording_queue.peak < RecordingWorker::capacity && restarted.error.isEmpty(),
              "New recording resets prior peak and failure");
    }
    engine.post([&] { engine.stop(); });
    wait([&] { return !engine.snapshot().running; }, "RX stops after failure handling");
}
void delayed_close(const QString &root, bool stop_rx) {
    QTemporaryDir directory(root + "/closing-XXXXXX");
    check(directory.isValid(), "Isolated close folder");
    auto fault = std::make_shared<Fault>();
    fault->gate_close = true;
    AudioBuffer audio(true);
    Engine engine(audio, {}, factory(fault, true));
    engine.post([&] { engine.start("synthetic", {}); });
    wait([&] { return engine.snapshot().running; }, "RX before close");
    engine.post([&] { engine.record(directory.path(), true, true); });
    wait([&] { return engine.snapshot().recording_queue.peak > 0; }, "Payload before close");
    engine.post([&] {
        if (stop_rx)
            engine.stop();
        else
            engine.stop_record();
    });
    wait([&] { return fault->in_close.load(); }, "CF32 close entered");
    const auto initial = engine.snapshot();
    check(initial.recording, "Do not announce completion before close");
    if (stop_rx)
        check(initial.state == "Stopping", "RX stop remains pending while closing");
    else
        wait([&] { return engine.snapshot().iq_samples >= initial.iq_samples + 8 * sdr::block_size; },
             "RX keeps processing during blocked close");
    const auto files = QDir(directory.path()).entryList({"*.cf32.json"}, QDir::Files);
    check(files.size() == 1, "One sidecar during close");
    auto complete = [&] {
        QFile file(directory.filePath(files.front()));
        check(file.open(QIODevice::ReadOnly), "Read close sidecar");
        const auto value = QJsonDocument::fromJson(file.readAll()).object()["complete"];
        check(value.isBool(), "Sidecar contains completion status");
        return value.toBool();
    };
    check(!complete(), "No premature success during close");
    fault->release = true;
    wait([&] { return !engine.snapshot().recording; }, "Close returned and writer joined");
    const auto final = engine.snapshot();
    check(complete() && final.running == !stop_rx && final.error.isEmpty() &&
              !final.gaps && !final.overflows && !final.recording_queue.depth &&
              final.recording_queue.peak && !final.recording_queue.overflows && fault->closes == 1,
          "Clean finalization after close released");
}
void isolated_failure(const QString &root, const QByteArray &mode) {
    QTemporaryDir directory(root + "/isolated-XXXXXX");
    AudioBuffer audio(true);
    Engine engine(audio);
    engine.post([&] { engine.start("synthetic", {}); });
    wait([&] { return engine.snapshot().running; }, "Start for process fault");
    qputenv("SDR_TEST_RECORDER_FAULT", mode);
    engine.post([&] { engine.record(directory.path(), true, true); });
    const auto files = [&] { return QDir(directory.path()).entryList({"*.cf32"}); };
    wait([&] { return files().size() == 1 && engine.snapshot().recording_queue.peak > 0; },
         "Recorder opened IQ before interruption");
    qunsetenv("SDR_TEST_RECORDER_FAULT");
    const auto initial = engine.snapshot().iq_samples;
    const auto start = std::chrono::steady_clock::now();
    engine.post([&] {
        if (mode == "close")
            engine.stop();
        else
            engine.stop_record();
    });
    wait([&] { return !engine.snapshot().recording; }, "Interrupted writer never returned");
    const auto rx = engine.snapshot();
    std::cerr << "Isolated " << mode.constData() << " result " << rx.error.toStdString() << std::endl;
    check(std::chrono::steady_clock::now() - start < std::chrono::seconds(4) &&
              rx.error.contains("Recording incomplete") &&
              (mode == "crash" ? rx.error.contains("exited") : rx.error.contains("timeout")),
          "Process fault reported before storage returns");
    if (mode != "close") {
        check(rx.running, "Storage failure preserves RX");
        wait([&] { return engine.snapshot().iq_samples > initial; }, "RX still advances");
        engine.post([&] { engine.stop(); });
        wait([&] { return !engine.snapshot().running; }, "Stop after interrupted recording");
    } else {
        check(!rx.running, "RX stopped during stalled close");
    }
    sdr::Config config;
    config.file = directory.filePath(files().front()).toStdString();
    QFile json(QString::fromStdString(config.file) + ".json");
    check(json.open(QIODevice::ReadOnly) &&
              QJsonDocument::fromJson(json.readAll()).object()["complete"] == QJsonValue(false),
          "Crash retains incomplete sidecar");
    engine.post([&] { engine.start("file", config); });
    wait([&] { return engine.snapshot().error.contains("Incomplete recording"); },
         "No automatic playback of interrupted capture");
    engine.post([&] { engine.start("synthetic", {}); });
    wait([&] { return engine.snapshot().running; }, "Restart after process fault");
    engine.post([&] { engine.record(directory.path(), true, true); });
    wait([&] { return files().size() == 2; }, "Fresh recorder process");
    engine.post([&] { engine.stop(); });
    wait([&] { return !engine.snapshot().running; }, "Clean stop after process fault");
    check(engine.snapshot().error.isEmpty(), "New recorder finalized");
}

void paired_payload(const QString &root, bool remote) {
    QTemporaryDir directory(root + "/paired-XXXXXX");
    check(directory.isValid(), "Paired directory");
    auto fault = std::make_shared<Fault>();
    fault->delay_ms = -1;
    RecordingWorker writer(directory.path(), true, true, {}, remote ? sdr::RecordingOutputFactory{} : factory(fault, true),
                           [](auto...) {}, [](const auto &, const auto &) {}, [] {});
    std::vector<float> audio(5);
    for (unsigned i = 0; i < 32; ++i) {
        auto block = std::make_shared<sdr::Block>();
        block->sequence = i;
        block->samples.assign(16, sdr::IQ(float(i), -float(i)));
        block->discontinuity = i == 7;
        std::fill(audio.begin(), audio.end(), float(i) / 32);
        check(writer.submit(block, audio).isEmpty(), "Paired enqueue");
        if (!i && !remote)
            wait([&] { return fault->in_write.load(); }, "Gated writer");
    }
    std::fill(audio.begin(), audio.end(), -1.f);
    writer.stop(true);
    fault->release = true;
    check(writer.join().isEmpty(), "Paired drain");
    const auto files = QDir(directory.path()).entryList({"*.wav"}, QDir::Files);
    check(files.size() == 1, "Paired WAV");
    const auto stem = directory.filePath(files.front().chopped(4));
    QFile wav(stem + ".wav"), raw(stem + ".cf32"), sidecar(stem + ".cf32.json");
    check(wav.open(QIODevice::ReadOnly) && raw.open(QIODevice::ReadOnly) &&
              sidecar.open(QIODevice::ReadOnly) && wav.seek(44),
          "Paired capture readable");
    for (int i = 0; i < 32; ++i) {
        for (int j = 0; j < 5; ++j) {
            const auto sample = wav.read(2);
            check(sample.size() == 2 && qFromLittleEndian<qint16>(sample.constData()) ==
                                            std::lround(float(i) / 32 * 32767),
                  "PCM copy survives reuse of the DSP buffer");
        }
        for (int j = 0; j < 16; ++j) {
            sdr::IQ sample;
            check(raw.read(reinterpret_cast<char *>(&sample), sizeof(sample)) == sizeof(sample) &&
                      sample == sdr::IQ(float(i), -float(i)), "IQ order and lifetime");
        }
    }
    const auto meta = QJsonDocument::fromJson(sidecar.readAll()).object();
    check(wav.atEnd() && raw.atEnd() && meta["complete"].toBool() &&
              meta["discontinuities"].toArray() == QJsonArray{112},
          "Paired files end together and keep discontinuity index");
}
void slow_write(const QString &root, int delay, bool raw) {
    QTemporaryDir directory(root + "/slow-XXXXXX");
    check(directory.isValid(), "Slow recording folder");
    auto fault = std::make_shared<Fault>();
    fault->delay_ms = delay;
    AudioBuffer audio(true);
    Engine engine(audio, {}, factory(fault, raw));
    engine.post([&] { engine.start("synthetic", {}); });
    wait([&] { return engine.snapshot().running; }, "Slow-write RX start");
    engine.post([&] { engine.record(directory.path(), true, raw); });
    wait([&] { return fault->in_write.load(); }, "Payload write delayed after header");
    const auto initial = engine.snapshot().iq_samples;
    wait([&] { return engine.snapshot().iq_samples >= initial + 3 * sdr::block_size; },
         "DSP continues while writer sleeps");
    check(fault->in_write, "RX progressed during the delay");
    if (delay == 500) {
        const auto before_stop = engine.snapshot().iq_samples;
        engine.post([&] { engine.stop_record(); });
        wait([&] { return engine.snapshot().iq_samples >= before_stop + 4 * sdr::block_size; },
             "Stopping recording must not wait on storage in DSP");
        check(fault->in_write && engine.snapshot().recording,
              "Closing session remains protected while writer drains");
    } else {
        wait([&] { return !fault->in_write.load(); }, "Storage resumes");
        engine.post([&] { engine.stop_record(); });
    }
    wait([&] { return !engine.snapshot().recording; }, "Stop drains accepted blocks");
    const auto rx = engine.snapshot();
    check(rx.running && rx.overflows == 0 && rx.gaps == 0 && rx.error.isEmpty() &&
              rx.max_record_write_ms >= delay - 2 && rx.iq_samples > initial,
          "Writer delay isolated from RX");
    engine.post([&] { engine.stop(); });
    wait([&] { return !engine.snapshot().running; }, "Stop after slow recording");
    std::vector<AudioTrace::Event> events;
    audio.trace()->take(events);
    std::uint64_t next = 0, blocks = 0, frames = 0;
    std::uint32_t dsp_tid = 0, writer_tid = 0;
    for (const auto &event : events) {
        if (event.kind == AudioTrace::Kind::dsp)
            dsp_tid = event.thread_id;
        if (event.kind != AudioTrace::Kind::record)
            continue;
        check(!blocks || event.block == next, "FIFO order without gaps or duplicates");
        next = event.block + 1;
        ++blocks;
        frames += event.frames;
        writer_tid = event.thread_id;
    }
#ifdef Q_OS_WIN
    check(dsp_tid && writer_tid && dsp_tid != writer_tid, "Dedicated Windows writer TID");
#else
    (void)dsp_tid;
    (void)writer_tid;
#endif
    check(blocks >= 3 && frames && audio.trace()->lost() == 0, "Complete recording trace");
    QDir dir(directory.path());
    const auto files = dir.entryList({"*.wav"}, QDir::Files);
    check(files.size() == 1, "One WAV file");
    QFile wav(dir.filePath(files.front()));
    check(wav.open(QIODevice::ReadOnly) && wav.size() == qint64(44 + 2 * frames),
          "WAV contains all accepted frames");
    const auto header = wav.read(44);
    check(header.startsWith("RIFF") && header.mid(36, 4) == "data" &&
              qFromLittleEndian<quint32>(header.constData() + 40) == 2 * frames,
          "RIFF data size finalized after drain");
    if (raw) {
        const auto stem = dir.filePath(files.front().chopped(4));
        QFile json(stem + ".cf32.json");
        check(json.open(QIODevice::ReadOnly), "Read finalized sidecar");
        const auto meta = QJsonDocument::fromJson(json.readAll()).object();
        check(meta["complete"].toBool() &&
                  meta["samples"].toInteger() == qint64(blocks * sdr::block_size) &&
                  QFileInfo(stem + ".cf32").size() == qint64(blocks * sdr::block_size * 8),
              "CF32 length and sidecar agree with every WAV block");
    }
    std::cout << (raw ? "CF32+WAV" : "WAV") << " injected_ms=" << delay
              << " write_ms=" << rx.max_record_write_ms << " worker_gap_ms="
              << rx.max_worker_gap_ms << " blocks=" << blocks << '\n';
}
} // namespace
int main(int argc, char **argv) {
    QCoreApplication app(argc, argv);
    if (recorderRequested(argc, argv)) {
        const auto mode = qgetenv("SDR_TEST_RECORDER_FAULT");
        if (mode.isEmpty())
            return runRecorder();
        auto fault = std::make_shared<Fault>();
        fault->gate_close = mode == "close";
        fault->crash = mode == "crash";
        fault->delay_ms = mode == "write" ? -1 : 0;
        return runRecorder(factory(fault, true));
    }
    QStandardPaths::setTestModeEnabled(true);
    QTemporaryDir directory;
    try {
        check(directory.isValid(), "Temporary output folder");
        writer_faults(sdr::path_from_utf8(directory.path().toUtf8().toStdString()));
        check_open_cleanup(directory.path());
        for (auto mode : {"write", "close", "crash"})
            isolated_failure(directory.path(), mode);
        paired_payload(directory.path(), true);
        paired_payload(directory.path(), false);
        delayed_close(directory.path(), false);
        delayed_close(directory.path(), true);
        for (const bool raw : {false, true})
            for (const int delay : {100, 200, 500, 566, 1000})
                slow_write(directory.path(), delay, raw);
        for (int mode = 0; mode <= 4; ++mode)
            engine_fault(directory.path(), mode);
        std::cout << "Recording faults: short write, flush, close, permission, isolated slow storage passed\n";
        return 0;
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
