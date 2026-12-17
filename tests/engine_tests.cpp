#include "engine.hpp"
#include "render_timing.hpp"
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <algorithm>
#include <barrier>
#include <cmath>
#include <iostream>
#include <limits>
#include <sdr/source.hpp>
#include <stdexcept>

namespace {
void check(bool condition, const char *message) {
    if (!condition)
        throw std::runtime_error(message);
}
template <class F> void wait(F condition, const char *message) {
    for (int i = 0; i < 2000; ++i) {
        if (condition())
            return;
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
    throw std::runtime_error(message);
}
void check_startup_pull_burst() {
    const auto replay = [](const char *name, bool prepare, bool adaptive) {
        AudioBuffer audio(false, adaptive);
        QFile file(QString::fromUtf8(SDR_TEST_DATA_DIR) + "/" + name);
        check(file.open(QIODevice::ReadOnly), "Open recorded startup operations");
        std::uint64_t operations = 0;
        while (!file.atEnd()) {
            const auto line = file.readLine().trimmed();
            if (line.isEmpty() || line.startsWith('#'))
                continue;
            const auto fields = line.split(',');
            check(fields.size() == 3, "Recorded operation has three fields");
            const auto count = fields[2].toULongLong();
            if (fields[1] == "clear") {
                const auto generation = audio.clear(true, true);
                if (prepare)
                    audio.preparePlayback(2400, generation);
            } else if (fields[1] == "push") {
                audio.push(std::vector<float>(count, 0.25f));
            } else {
                check(fields[1] == "read", "Known recorded operation");
                std::vector<float> output(count);
                audio.read(reinterpret_cast<char *>(output.data()), output.size() * sizeof(float));
            }
            ++operations;
        }
        const auto stats = audio.metrics();
        check(operations > 300 && audio.drops() == 0 &&
                  stats.accepted == stats.consumed + stats.queued + stats.discarded,
              "Replay preserves source accounting and the bounded FIFO");
        return audio.underruns();
    };
    check(replay("audio-startup-cable.csv", false, true) == 2,
          "The captured pull burst reproduces both underruns with the old startup policy");
    check(replay("audio-startup-cable.csv", false, false) > 0,
          "Startup deficit also exists without adaptive clock correction");
    check(replay("audio-startup-cable.csv", true, true) == 0,
          "Prepared output preserves startup reserve through the captured pull burst");
    check(replay("audio-startup-control.csv", true, true) == 0,
          "Prepared output preserves the clean control");

    AudioBuffer session(false, false);
    const auto previous = session.clear(true, true);
    session.preparePlayback(std::numeric_limits<std::size_t>::max(), previous);
    std::vector<float> output(4320);
    session.push(std::vector<float>(6000, 0.25f));
    session.read(reinterpret_cast<char *>(output.data()), 2400 * sizeof(float));
    check(output.front() == 0 && session.metrics().queued == 6000 && session.underruns() == 0,
          "Oversized output preparation waits without consuming or counting startup underrun");
    session.push(std::vector<float>(6000, 0.25f));
    session.read(reinterpret_cast<char *>(output.data()), 2400 * sizeof(float));
    check(output.front() == 0.25f && session.metrics().queued == 9600,
          "Prepared threshold stays capped independently of overflow headroom");
    const auto current = session.clear(true, true);
    session.preparePlayback(std::numeric_limits<std::size_t>::max(), previous);
    session.push(std::vector<float>(4800, -0.25f));
    session.read(reinterpret_cast<char *>(output.data()), 480 * sizeof(float), current);
    check(output.front() == -0.25f && session.metrics().queued == 4320,
          "Clear resets the threshold and retired output cannot prepare the new session");
    session.preparePlayback(std::numeric_limits<std::size_t>::max(), current);
    session.read(reinterpret_cast<char *>(output.data()), 4320 * sizeof(float), current);
    session.read(reinterpret_cast<char *>(output.data()), 480 * sizeof(float), current);
    check(output.front() == 0 && session.underruns() == 1,
          "Late preparation cannot hide a real producer pause after playback starts");
}
void check_render_timing() {
    RenderTiming visibility;
    visibility.exposure(true, 5);
    visibility.take();
    visibility.exposure(false, 10);
    visibility.exposure(true, 20);
    visibility.exposure(true, 21);
    visibility.publish(1, 19, 22);
    visibility.sync(23);
    visibility.swap(24);
    const auto transition = visibility.take();
    check(transition.exposure_changes == 2 && transition.awaiting_fresh_frame &&
              transition.restore_us == -1, "Cached FFT cannot end restore measurement");
    visibility.publish(2, 25, 26);
    visibility.sync(27);
    visibility.swap(30);
    const auto restored = visibility.take();
    check(restored.exposed && restored.exposure_changes == 0 && !restored.awaiting_fresh_frame &&
              restored.restore_us == 10 && visibility.take().restore_us == -1,
          "Fresh FFT ends restore measurement across interval boundary");
    RenderTiming probe;
    probe.swap(5);
    probe.publish(1, 10, 12);
    probe.sync(15);
    probe.publish(3, 16, 18);
    probe.swap(20);
    probe.swap(25);
    auto row = probe.take();
    check(row.presented == 1 && row.swaps == 3 && row.peak.gap == -1 && row.peak.age == 10 &&
              row.peak.publish == 2 && row.peak.sync == 3 && row.peak.swap == 5,
          "New GUI data cannot change a synchronized frame or inflate fresh FPS");
    probe.publish(4, 26, 28);
    probe.sync(30);
    probe.publish(5, 31, 32);
    probe.sync(34);
    probe.swap(50);
    row = probe.take();
    check(row.skipped_gui == 1 && row.skipped_sync == 1 && row.skipped_swap == 1 &&
              row.peak.gap == 30 && row.peak.age == 19 && row.presented == 2,
          "Skipped stages and fresh gaps survive interval boundaries");
    check(probe.take().peak.age == -1, "An empty interval has no frame age");
}
void check_delayed_pulls() {
    AudioBuffer audio;
    audio.push(std::vector<float>(7560, 0.25f));
    QFile file(QString::fromUtf8(SDR_TEST_DATA_DIR) + "/audio-burst-0453.csv");
    check(file.open(QIODevice::ReadOnly), "Open delayed playback operations");
    int operations = 0;
    std::size_t peak = 0;
    while (!file.atEnd()) {
        const auto line = file.readLine().trimmed();
        if (line.startsWith('#'))
            continue;
        for (const auto &field : line.split(',')) {
            const int count = field.toInt();
            check(count != 0 && count >= -2400 && count <= 480, "Valid playback operation");
            if (count > 0) {
                audio.push(std::vector<float>(count, 0.25f));
            } else {
                std::vector<float> output(-count);
                audio.read(reinterpret_cast<char *>(output.data()), output.size() * sizeof(float));
            }
            peak = std::max(peak, audio.metrics().queued);
            ++operations;
        }
    }
    const auto stats = audio.metrics();
    std::cout << "04:53 replay peak=" << peak << " drops=" << audio.drops()
              << " rejected=" << stats.input - stats.accepted << std::endl;
    check(operations == 710 && !audio.drops() && !audio.underruns() &&
              stats.input == stats.consumed + stats.queued && stats.delivered == stats.requested,
          "Delayed pulls preserve the complete stream");
}
void check_playback_pauses() {
    // burst60, seconds 772 and 813. Preserve offsets from the settled target,
    // including the split Qt reads and the exact sizes of all 24 DSP pushes.
    unsigned failures = 0;
    for (int scenario : {0, 1, 2}) {
        AudioBuffer audio;
        auto generation = audio.clear(true, true);
        audio.preparePlayback(2400, generation);
        std::vector<float> out(2400);
        auto push = [&](int n) { audio.push(std::vector<float>(n, 0.25f)); };
        auto read = [&](int n) { audio.read(reinterpret_cast<char *>(out.data()), n * sizeof(float)); };
        push(9600);
        read(2400);
        for (int i = 0; i < 25000; ++i) {
            push(480);
            read(480);
        }
        const auto settled = audio.metrics().queued;
        check(settled >= 7100 && settled <= 7300, "Prepared playback converges to 150 ms");
        if (scenario == 2) {
            // jitter900 at 241 s, 188.27 ms between consecutive pushes.
            push(790);
            for (int n : {642, 1758, 642, 1278, 1122, 318, 480, 480, 480, 480})
                read(n);
        } else if (scenario == 0) {
            push(982);
            for (int n : {162, 318, 480, 480, 960, 162, 318, 480, 480, 480, 480, 162, 318, 480, 480})
                read(n);
        } else {
            push(569);
            for (int n : {328,327,328,328,327,328,328,327,328,328,327,328,
                          328,328,327,328,328,327,328,328,327,328,328,327})
                push(n);
        }
        const auto stats = audio.metrics();
        std::cout << (scenario == 2 ? "jitter900" : "burst60") << " reserve=" << settled << " underrun=" << audio.underruns()
                  << " drop=" << audio.drops() << '\n';
        failures += audio.underruns() || audio.drops() || stats.input != stats.accepted ||
                    stats.requested != stats.delivered || stats.accepted != stats.consumed + stats.queued;
    }
    check(!failures, "Captured source and output pauses must preserve audio");
}

void check_burst_budget() {
    sdr::BoundedQueue<int> queue(Engine::iq_capacity);
    constexpr int full = Engine::iq_capacity;
    for (int i = 0; i < full; ++i)
        check(queue.push(i), "Initial IQ burst");
    std::barrier ready(2);
    std::jthread consumer([&] {
        ready.arrive_and_wait();
        std::this_thread::sleep_for(std::chrono::milliseconds(35));
        queue.pop();
    });
    ready.arrive_and_wait();
    check(queue.push_for(full, Engine::iq_wait, {}), "Next IQ block rejected during brief DSP pause");
    consumer.join();
    for (int i = 1; i <= full; ++i)
        check(queue.pop() == i, "IQ burst reordered");

    AudioTrace trace;
    for (unsigned i = 0; i < 15000; ++i)
        trace.add({AudioTrace::Kind::iq_read, i});
    std::vector<AudioTrace::Event> batch;
    trace.take(batch);
    check(!trace.lost() && batch.size() == 15000, "Two trace intervals at 20 MSPS");
}

void check_concurrent_trace() {
    AudioTrace trace;
    constexpr int producers = 4;
    constexpr int per_thread = 768;
    constexpr int rounds = 12;
    std::barrier start(producers + 1);
    std::vector<std::jthread> writers;
    for (int id = 0; id < producers; ++id) {
        writers.emplace_back([&, id] {
            for (int round = 0; round < rounds; ++round) {
                start.arrive_and_wait();
                for (int i = 0; i < per_thread; ++i)
                    trace.add({AudioTrace::Kind::dsp, std::uint64_t(round * per_thread + i),
                               std::size_t(id)});
                start.arrive_and_wait();
            }
        });
    }
    std::vector<AudioTrace::Event> batch;
    std::vector<std::uint64_t> next(producers);
    bool ordered = true;
    const auto drain = [&] {
        trace.take(batch);
        for (const auto &event : batch)
            if (event.kind != AudioTrace::Kind::dsp || event.frames >= next.size() ||
                event.block != next[event.frames]++)
                ordered = false;
    };
    for (int i = 0; i < rounds; ++i) {
        start.arrive_and_wait();
        for (int j = 0; j < 8; ++j)
            drain();
        start.arrive_and_wait();
        drain();
    }
    std::cout << "Concurrent trace lost=" << trace.lost() << '\n';
    check(trace.lost() == 0 && ordered &&
              std::all_of(next.begin(), next.end(), [](auto n) { return n == rounds * per_thread; }),
          "Concurrent publication preserves complete ordered events across wraparound");
}

void check_full_iq_trace() {
    using Kind = AudioTrace::Kind;
    constexpr auto full = Engine::iq_trace_threshold;
    TraceWindow window;
    std::vector<std::uint64_t> saved;
    auto collect = [&](AudioTrace::Event event) {
        std::vector<AudioTrace::Event> batch{event};
        check(window.collect(batch, event.iqDepth() >= full, [&](const auto &events) {
                  for (const auto &e : events)
                      saved.push_back(e.block);
                  return true;
              }),
              "Trace writer failed");
    };
    collect({Kind::clear, 0});
    collect({Kind::push, 1, 480, 480, 0, 480});
    collect({Kind::iq_enqueue, 2, 1, 1, full - 2, full - 1});
    check(saved.size() == 1, "Audio depth and a partial IQ queue must not trigger");
    collect({Kind::iq_enqueue, 3, 1, 1, full - 1, full});
    check(saved == std::vector<std::uint64_t>{0, 2, 3}, "Successful fill retains prior batch");
    collect({Kind::iq_dequeue, 4, 1, 1, full, full - 1});
    collect({Kind::dsp, 5});
    collect({Kind::dsp, 6});
    check(saved == std::vector<std::uint64_t>{0, 2, 3, 4, 5},
          "Dequeue extends capture without duplicating overlapping batches");
}

void check_audio_diagnostics() {
    AudioBuffer session(false, false);
    const auto previous = session.clear(true, true);
    session.push(std::vector<float>(4800, 0.25f));
    session.clear(false, true);
    const auto next = session.clear(true, true);
    session.push(std::vector<float>(4800, -0.25f));
    session.discard(previous);
    std::vector<float> frames(4800);
    session.read(reinterpret_cast<char *>(frames.data()), frames.size() * sizeof(float), previous);
    check(frames.front() == 0 && frames.back() == 0 && session.metrics().queued == frames.size() &&
              session.metrics().requested == 0 && session.underruns() == 0,
          "A retired audio device cannot read or discard new-session audio");
    session.read(reinterpret_cast<char *>(frames.data()), frames.size() * sizeof(float), next);
    check(frames.front() == -0.25f && frames.back() == -0.25f,
          "The active audio device receives only its own session's samples");

    AudioBuffer traced(true, false);
    std::vector<float> output(4801);
    const std::vector<float> block(4800, 0.25f);
    const auto read = [&](AudioBuffer &audio, std::size_t frames) {
        audio.read(reinterpret_cast<char *>(output.data()),
                   static_cast<qint64>(frames * sizeof(float)));
    };
    read(traced, 4800); // Startup silence before the first push.
    traced.push(block, 41);
    read(traced, 4800);
    check(output[0] == 0.25f, "Audio samples delivered before a producer pause");
    read(traced, 4800);
    check(output[0] == 0 && traced.underruns() == 1, "Producer pause causes post-start silence");
    traced.push(block, 42);
    traced.push(block, 43);
    traced.push(block, 44);
    traced.push(block, 45);
    traced.push(block, 46);
    traced.push(block, 47);
    check(traced.drops() == 1, "Catch-up burst can exceed the bounded queue");
    std::vector<AudioTrace::Event> events;
    traced.trace()->take(events);
    using Kind = AudioTrace::Kind;
    check(events.size() == 10 && events.front().kind == Kind::prefill &&
              events[1].block == 41 && events[3].kind == Kind::underrun &&
              events[3].actual == 0 && events[3].frames == 4800 &&
              events.back().kind == Kind::drop && events.back().before == AudioBuffer::capacity_frames &&
              events.back().after == AudioBuffer::capacity_frames,
          "Trace distinguishes startup, starvation and rejected blocks");
    for (std::size_t i = 0; i <= AudioTrace::capacity; ++i)
        traced.trace()->add({Kind::clear});
    traced.trace()->take(events);
    const auto losses = traced.trace()->losses();
    check(events.size() == AudioTrace::capacity && losses.full == 1 && losses.contention == 0 &&
              traced.trace()->lost() == 1,
          "A stalled collector bounds memory and exposes trace loss");

    // 100 ms per iteration. One extra request every seven iterations is about 30 ppm.
    for (bool drift : {false, true}) {
        AudioBuffer audio(false, false);
        audio.push(std::vector<float>(500, 0.25f));
        for (int step = 1; step <= 3514; ++step) {
            audio.push(block);
            read(audio, drift && step % 7 == 0 ? 4801 : 4800);
        }
        check(audio.drops() == 0 && audio.underruns() == (drift ? 2 : 0),
              "Virtual-time audio consumption distinguishes matched clocks and sustained deficit");
    }
}
void check_playback_clock() {
    const std::vector<float> input(4800, 0.25f);
    std::vector<float> output(4801);
    for (const int skew : {-1, 1}) {
        AudioBuffer audio;
        audio.push(std::vector<float>(skew > 0 ? 500 : 6700, 0.25f));
        for (int step = 1; step <= 3514; ++step) {
            audio.push(input);
            const auto requested = 4800 + (step % 7 == 0 ? skew : 0);
            audio.read(reinterpret_cast<char *>(output.data()), requested * sizeof(float));
        }
        check(audio.underruns() == 0 && audio.drops() == 0,
              "Playback holds audio reserve with a 30 ppm mismatch in either direction");
        check(output.front() == 0.25f, "Clock compensation preserves a constant signal");
        const auto stats = audio.metrics();
        check(stats.queued >= 6900 && stats.queued <= 7500 &&
                  skew * stats.correction_ppm < 0 && std::abs(stats.correction_ppm) <= 1000,
              "Playback reserve converges with bounded correction in the expected direction");
        check(stats.accepted == stats.consumed + stats.queued &&
                  stats.requested == stats.delivered && stats.delivered != stats.consumed,
              "Interpolated output and source consumption are accounted separately");
        audio.read(reinterpret_cast<char *>(output.data()), 4800 * sizeof(float));
        audio.read(reinterpret_cast<char *>(output.data()), 4800 * sizeof(float));
        check(audio.underruns() == 1 && output[4799] == 0,
              "A real producer pause still reports underrun and pads the missing output");
        audio.clear(false);
        check(audio.metrics().correction_ppm == 0 && audio.metrics().queued == 0,
              "Reset clears the playback controller and FIFO");
        audio.push(std::vector<float>(4800, -0.25f));
        audio.read(reinterpret_cast<char *>(output.data()), 4800 * sizeof(float));
        check(output.front() == -0.25f && output[4799] == -0.25f,
              "Restart does not interpolate across the old stream");
    }
}
void renamed_capture() {
    QTemporaryDir directory;
    check(directory.isValid(), "Renamed capture directory");
    sdr::Config original;
    original.sample_rate = 240000;
    original.center_hz = 98700000;
    original.mode = "AM";
    // Exactly -Fs/4 with four distinct, exactly representable CF32 samples.
    const sdr::IQ cycle[] = {{.5f, 0}, {0, -.5f}, {-.5f, 0}, {0, .5f}};
    sdr::Block block;
    block.samples.resize(sdr::block_size);
    for (std::size_t i = 0; i < block.samples.size(); ++i)
        block.samples[i] = cycle[i % 4];
    RecordingSession capture({});
    const auto stem = capture.start(directory.path(), false, true, original);
    for (int i = 0; i < 5; ++i)
        capture.write(block, {});
    check(capture.finish(true).isEmpty(), "Capture finalized");
    const auto renamed = directory.filePath("144MHz-1000000sps.cf32");
    check(QFile::rename(stem + ".cf32", renamed) &&
              QFile::rename(stem + ".cf32.json", renamed + ".json"),
          "Rename data and matching sidecar");
    QFile sidecar(renamed + ".json");
    check(sidecar.open(QIODevice::ReadOnly), "Read renamed metadata");
    const auto meta = QJsonDocument::fromJson(sidecar.readAll()).object();
    const auto total = 5 * block.samples.size();
    check(meta["complete"].toBool() && meta["sample_rate"].toDouble() == original.sample_rate &&
              meta["center_hz"].toDouble() == original.center_hz &&
              meta["samples"].toInteger() == static_cast<qint64>(total),
          "Actual recording metadata");
    auto request = original;
    request.file = renamed.toUtf8().toStdString();
    request.sample_rate = 2400000;
    request.center_hz = 101000000;
    request.offset_hz = -60000;
    auto file = sdr::open_source("file", request);
    sdr::Block replay;
    std::size_t count = 0;
    while (file->read(replay)) {
        check(replay.sample_index == count, "Contiguous replay");
        for (auto sample : replay.samples)
            check(sample == cycle[count++ % 4], "Exact CF32 I/Q order and value");
    }
    check(count == total, "No missing or additional samples");
    AudioBuffer audio;
    Engine engine(audio);
    engine.post([&] {
        auto clipped = request;
        clipped.offset_hz = -115000; // Fits the requested rate, clips at the recorded rate.
        engine.start("file", clipped);
    });
    wait([&] { return engine.snapshot().error.contains("Channel extends beyond IQ bandwidth"); },
         "Reject partial AM channel at actual file rate");
    check(!engine.snapshot().running, "Invalid replay stopped");
    engine.post([&] { engine.start("file", request); });
    wait([&] { return engine.snapshot().iq_samples == total && !engine.snapshot().running; },
         "Replay reached EOF");
    const auto rx = engine.snapshot();
    check(rx.state == "Ready" && rx.error.isEmpty() && rx.sample_rate == original.sample_rate &&
              rx.center_hz == original.center_hz && rx.spectrum.size() == 2048,
          "Sidecar overrides current settings and misleading filename");
    const auto bin = std::max_element(rx.spectrum.begin(), rx.spectrum.end()) - rx.spectrum.begin();
    const double rf = rx.center_hz + (bin - 1024) * rx.sample_rate / 2048;
    check(rf == 98640000, "Negative signed RF offset after replay");
    std::cout << "Renamed CF32 samples=" << count << " peak_bin=" << bin << " rf_hz=" << rf << '\n';
}
} // namespace
#include "recording_channel.hpp"

int main(int argc, char **argv) {
    if (recorderRequested(argc, argv)) {
        QCoreApplication recorder(argc, argv);
        return runRecorder();
    }
    QCoreApplication app(argc, argv);
    QCoreApplication::setApplicationName("sdr-app-engine-tests");
    QStandardPaths::setTestModeEnabled(true);
    try {
        check_render_timing();
        check_delayed_pulls();
        check_playback_pauses();
        check_burst_budget();
        renamed_capture();
        check_startup_pull_burst();
        check_playback_clock();
        check_concurrent_trace();
        check_full_iq_trace();
        check_audio_diagnostics();
        QTemporaryDir folder;
        check(folder.isValid(), "Temporary directory");
        AudioBuffer audio;
        audio.push(std::vector<float>(7600, 0.25f));
        char probe[400 * sizeof(float)];
        audio.read(probe, sizeof(probe));
        auto counts = audio.metrics();
        check(counts.input == 7600 && counts.accepted == 7600 && counts.requested == 400 &&
                  counts.delivered == 400 && counts.consumed == 400 &&
                  counts.queued == 7200 && counts.discarded == 0,
              "Audio frame accounting at actual push/read seam");
        audio.clear(false);
        counts = audio.metrics();
        check(counts.discarded == 7200 && counts.queued == 0 &&
                  counts.accepted == counts.consumed + counts.discarded,
              "Cleared audio is accounted without losing session metrics");
        audio.clear();
        check(audio.metrics().input == 0 && audio.metrics().discarded == 0,
              "New session resets audio accounting");
        audio.push(std::vector<float>(AudioBuffer::capacity_frames + 1));
        check(audio.drops() == 1, "Audio overflow counted");
        audio.clear(false);
        check(audio.drops() == 1, "Stop preserves diagnostic counters");
        audio.clear();
        check(audio.drops() == 0, "New session resets diagnostic counters");
        {
            AudioBuffer idle_audio;
            Engine idle(idle_audio, folder.filePath("no-device-modules"));
            wait([&] { return idle.snapshot().devices.size() == 2; },
                 "Idle software sources ready");
            const auto before = idle.snapshot().idle_waits;
            std::this_thread::sleep_for(std::chrono::milliseconds(200));
            check(idle.snapshot().idle_waits <= before + 2,
                  "Idle worker must not poll periodically without commands or IQ");
            std::atomic<bool> command_ran = false;
            check(idle.post([&] { command_ran = true; }), "Idle command accepted");
            wait([&] { return command_ran.load(); }, "Command wakes idle worker");
        }
        Engine engine(audio);
        wait([&] { return engine.snapshot().devices.size() >= 2; }, "Source enumeration");
        sdr::Config config;
        config.sample_rate = 240000;
        config.mode = "AM";
        check(engine.post([&] { engine.start("synthetic", config); }), "Start command accepted");
        wait(
            [&] {
                const auto s = engine.snapshot();
                return s.running && s.iq_samples > 0;
            },
            "Synthetic receiver started");
        check(engine.post([&] { engine.record(folder.path(), true, true); }),
              "Record command accepted");
        wait([&] { return engine.snapshot().recording; }, "Recording started");
        const auto begin = engine.snapshot().iq_samples;
        wait([&] { return engine.snapshot().iq_samples > begin + 48000; },
             "Recording received samples");
        engine.post([&] { engine.start("synthetic", config); });
        wait([&] { return !engine.snapshot().error.isEmpty(); },
             "Reconfigure during recording rejected");
        check(engine.snapshot().running && engine.snapshot().recording,
              "Failed command preserves active capture");
        engine.post([&] { engine.stop_record(); });
        wait([&] { return !engine.snapshot().recording; }, "Recording stopped");
        engine.post([&] { engine.stop(); });
        wait([&] { return !engine.snapshot().running; }, "Receiver stopped");
        const auto recordings = QDir(folder.path()).entryList({"*.cf32"}, QDir::Files);
        check(recordings.size() == 1, "Single IQ recording");
        const auto raw = QDir(folder.path()).filePath(recordings.front());
        QFile metadata(raw + ".json");
        check(metadata.open(QIODevice::ReadOnly), "Metadata readable");
        const auto json = QJsonDocument::fromJson(metadata.readAll()).object();
        check(json["complete"].toBool(), "Metadata complete");
        check(json["samples"].toDouble() * 8 == QFileInfo(raw).size(), "Metadata sample count");
        check(QDir(folder.path()).entryList({"*.wav"}, QDir::Files).size() == 1,
              "WAV recording present");
        metadata.close();
        config.file = raw.toUtf8().toStdString();
        const auto replace_metadata = [&](const QByteArray &bytes) {
            check(metadata.open(QIODevice::WriteOnly | QIODevice::Truncate), "Open test metadata");
            check(metadata.write(bytes) == bytes.size(), "Write test metadata");
            metadata.close();
        };
        replace_metadata("{");
        engine.post([&] { engine.start("file", config); });
        wait(
            [&] {
                const auto failed = engine.snapshot();
                return !failed.running && failed.state == "Faulted" &&
                       failed.configuration_result == "failed" &&
                       failed.error == "Invalid IQ metadata JSON";
            },
            "Malformed IQ metadata rejects playback");
        replace_metadata(QJsonDocument(json).toJson());
        engine.post([&] { engine.start("file", config); });
        wait([&] { return engine.snapshot().running; }, "File source started");
        wait([&] { return !engine.snapshot().running; }, "File source reaches EOF");
        check(engine.snapshot().state == "Ready", "EOF releases receiver");
        // A paced source must resume at real-time speed after the worker was delayed.
        config.sample_rate = 2400000;
        engine.post([&] { engine.start("synthetic", config); });
        wait([&] { return engine.snapshot().frame >= 4; }, "Spectrum frames published");
        const auto before = engine.snapshot().iq_samples;
        std::this_thread::sleep_for(std::chrono::milliseconds(1000));
        check(engine.snapshot().running, "Paced source remains active");
        check(engine.snapshot().iq_samples - before >= 1900000,
              "DSP worker must not sleep between ready IQ blocks");
        engine.post([&] { engine.stop(); });
        wait([&] { return !engine.snapshot().running; }, "Paced source stopped");
        if (argc > 1) {
            check(argc >= 3, "Both example manifests are required");
            const QString manifest = QString::fromLocal8Bit(argv[1]);
            const QString demodManifest = QString::fromLocal8Bit(argv[2]);
            engine.post([&] { engine.load_plugin(manifest); });
            wait([&] { return engine.snapshot().plugins.size() == 1; }, "Manifest installed");
            QFile original(manifest);
            check(original.open(QIODevice::ReadOnly), "Source manifest readable");
            const auto good = QJsonDocument::fromJson(original.readAll()).object();
            for (const QString field : {QString("kind"), QString("platform")}) {
                engine.post([&] { engine.start("synthetic", config); });
                wait([&] { return engine.snapshot().running && engine.snapshot().error.isEmpty(); },
                     "Clear earlier command error");
                engine.post([&] { engine.stop(); });
                wait([&] { return !engine.snapshot().running; }, "Stop before manifest validation");
                auto invalid = good;
                invalid[field] = "unsupported";
                const auto invalidPath = folder.filePath(field + ".json");
                {
                    QFile file(invalidPath);
                    check(file.open(QIODevice::WriteOnly), "Fixture writable");
                    file.write(QJsonDocument(invalid).toJson());
                }
                engine.post([&, invalidPath] { engine.load_plugin(invalidPath); });
                wait([&] { return engine.snapshot().error.contains("Incompatible"); },
                     "Invalid manifest rejected");
                check(engine.snapshot().plugins.size() == 1, "Invalid manifest is not registered");
            }
            engine.post([&] { engine.load_plugin(manifest); });
            wait([&] { return engine.snapshot().error.contains("Duplicate"); },
                 "Duplicate manifest rejected");
            for (int i = 3; i < argc; ++i) {
                const auto binary = QString::fromLocal8Bit(argv[i]);
                const auto name = QFileInfo(binary).fileName();
                check(QFile::copy(binary, folder.filePath(name)), "Init-error library copied");
                auto invalid = good;
                invalid["id"] = "org.sdr.example.bad";
                invalid["library"] = name;
                const auto invalidPath = folder.filePath(name + ".json");
                {
                    QFile file(invalidPath);
                    check(file.open(QIODevice::WriteOnly), "Init fixture writable");
                    file.write(QJsonDocument(invalid).toJson());
                }
                engine.post([&] { engine.load_plugin(manifest); });
                wait([&] { return engine.snapshot().error.contains("Duplicate"); },
                     "Reset previous validation error");
                engine.post([&, invalidPath] { engine.load_plugin(invalidPath); });
                wait([&] { return engine.snapshot().error.contains("Plugin rejected"); },
                     "Init failure reported");
                check(engine.snapshot().plugins.size() == 1,
                      "Init failure rolls back registration");
            }
            engine.post([&] { engine.load_plugin(demodManifest); });
            wait([&] { return engine.snapshot().plugins.size() == 2; }, "Demod manifest installed");
            engine.post([&] {
                engine.demod_plugin_id = "org.sdr.example.demod";
                config.offset_hz = 0;
                engine.start("plugin:org.sdr.example.source", config);
            });
            wait([&] { return engine.snapshot().running && audio.metrics().queued >= 4800; },
                 "Source IQ passed through the demodulator to the audio buffer");
            std::vector<float> pluginAudio(256);
            audio.read(reinterpret_cast<char *>(pluginAudio.data()),
                       pluginAudio.size() * sizeof(float), engine.snapshot().audio_generation);
            check(std::any_of(pluginAudio.begin(), pluginAudio.end(),
                              [](float sample) { return std::abs(sample) > 0.01f; }),
                  "Demodulator produced nonzero audio");
            engine.post([&] { engine.unload_plugins(); });
            wait([&] { return engine.snapshot().error.contains("Stop RX before unloading"); },
                 "Busy unload rejected");
            check(engine.snapshot().running && engine.snapshot().plugins.size() == 2,
                  "Both busy modules retained");
            engine.post([&] { engine.stop(); });
            wait([&] { return !engine.snapshot().running; }, "Plugin RX stopped");
            engine.post([&] { engine.unload_plugins(); });
            wait([&] {
                const auto state = engine.snapshot();
                return state.plugins.empty() && !state.demods.contains("org.sdr.example.demod");
            }, "Both plugins disabled");
            engine.post([&] {
                engine.load_plugin(manifest);
                engine.load_plugin(demodManifest);
            });
            wait([&] { return engine.snapshot().plugins.size() == 2; }, "Both plugins reloaded");
            engine.post([&] { engine.unload_plugins(); });
            wait([&] { return engine.snapshot().plugins.empty(); }, "Reloaded plugins disabled");
            std::cout << "Plugin RX, audio, incompatible ABI rejection and disable/reload passed\n";
        }
        config.sample_rate = 2400000;
        AudioBuffer traced(true);
        Engine stalled_engine(traced, folder.filePath("no-device-modules"));
        stalled_engine.post([&] { stalled_engine.start("synthetic", config); });
        wait([&] {
            return stalled_engine.snapshot().running && stalled_engine.snapshot().iq_samples > 50000;
        },
             "RX active before deliberate worker stall");
        static_assert(RecordingWorker::capacity >= Engine::iq_capacity + 40);
        QTemporaryDir capture;
        check(capture.isValid(), "Isolated stall recording directory");
        stalled_engine.post([&] { stalled_engine.record(capture.path(), true, false); });
        wait([&] { return stalled_engine.snapshot().recording; }, "WAV before DSP pause");
        const auto before_pause = stalled_engine.snapshot();
        stalled_engine.post([] { std::this_thread::sleep_for(std::chrono::milliseconds(1436)); });
        wait([&] {
            const auto s = stalled_engine.snapshot();
            return !s.running || (s.max_worker_gap_ms >= 1400 && s.queue_depth <= 2 &&
                                  s.iq_samples >= before_pause.iq_samples + 200 * sdr::block_size);
        }, "DSP must drain the captured pause");
        const auto resumed = stalled_engine.snapshot();
        check(resumed.running && !resumed.overflows && !resumed.gaps &&
                  resumed.audio_generation == before_pause.audio_generation,
              "1436 ms DSP pause caused IQ queue overflow or RX restart");
        stalled_engine.post([&] { stalled_engine.stop_record(); });
        wait([&] { return !stalled_engine.snapshot().recording; }, "Drain WAV after DSP pause");
        const auto recorded = stalled_engine.snapshot();
        check(recorded.error.isEmpty() && !recorded.recording_queue.overflows &&
                  QDir(capture.path()).entryList({"*.wav"}, QDir::Files).size() == 1,
              "Recovered IQ must not overflow the recording queue");
        std::vector<AudioTrace::Event> recovery;
        traced.trace()->take(recovery);
        std::uint64_t dequeued = 0, last = 0;
        std::size_t peak = 0;
        for (const auto &event : recovery) {
            if (event.kind != AudioTrace::Kind::iq_dequeue)
                continue;
            check(!dequeued || event.block == last + 1, "IQ order changed during recovery");
            ++dequeued;
            last = event.block;
            peak = std::max(peak, event.before);
        }
        std::cout << "1436 ms recovery: IQ peak=" << peak << " blocks=" << dequeued
                  << " recording peak=" << recorded.recording_queue.peak << '\n';
        check(dequeued >= 200 && peak > Engine::iq_trace_threshold && !traced.trace()->lost(),
              "Expected an observable IQ backlog and contiguous recovery");
        stalled_engine.post([] { std::this_thread::sleep_for(std::chrono::milliseconds(2300)); });
        wait([&] { return stalled_engine.snapshot().error.contains("IQ queue overflow"); },
             "Bounded IQ queue reports deliberate worker stall");
        const auto stalled = stalled_engine.snapshot();
        check(!stalled.running && stalled.overflows == 1 && stalled.max_enqueue_wait_ms >= 15,
              "Overflow and queue wait metrics survive fault teardown");
        check(stalled.max_worker_gap_ms >= 2200,
              "Worker pause must remain visible when overflow is detected before next block");
        std::vector<AudioTrace::Event> events;
        traced.trace()->take(events);
        events.insert(events.begin(), recovery.begin(), recovery.end());
        using Kind = AudioTrace::Kind;
        check(std::any_of(events.begin(), events.end(), [](const auto &event) {
                  return event.kind == Kind::iq_enqueue && event.frames == sdr::block_size &&
                         event.actual == 0 && event.before == Engine::iq_capacity &&
                         event.after == Engine::iq_capacity;
              }),
              "Fault trace reports the full IQ queue at rejection");
        check(std::any_of(events.begin(), events.end(), [](const auto &event) {
                  return event.kind == Kind::iq_dequeue && event.actual == sdr::block_size &&
                         event.before == event.after + 1 && event.duration_us >= 0;
              }),
              "IQ dequeue traces the block age and queue depth");
        for (const auto kind : {Kind::spectrum, Kind::worker_gap}) {
            const auto stage = std::find_if(events.begin(), events.end(), [kind](const auto &e) {
                return e.kind == kind && (kind == Kind::spectrum ? e.actual == 2048
                                                                 : e.duration_us >= 2200000);
            });
            check(stage != events.end(), "Missing spectrum or terminal worker interval");
#ifdef Q_OS_WIN
            check(stage->thread_id != 0, "Missing Windows worker TID");
#endif
            check(std::any_of(events.begin(), events.end(), [&](const auto &e) {
                      if (e.kind != Kind::iq_dequeue || e.block != stage->block ||
                          (kind == Kind::worker_gap && e.thread_id != stage->thread_id))
                          return false;
#ifdef Q_OS_WIN
                      if (kind == Kind::spectrum && e.thread_id == stage->thread_id)
                          return false;
#endif
                      if (kind == Kind::spectrum && stage->thread_cpu_us < 0)
                          return false;
                      const auto delta = stage->time_us - stage->duration_us - e.time_us;
                      return kind == Kind::worker_gap ? std::abs(delta) <= 1 : delta >= 0;
                  }),
                  "Worker interval must refer to the correct block start");
        }
        std::cout << "Engine integration tests passed\n";
        return 0;
    } catch (const std::exception &e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
