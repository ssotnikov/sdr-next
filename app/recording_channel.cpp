#include "recording_channel.hpp"
#include <QCoreApplication>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <stdexcept>
#ifdef Q_OS_WIN
#include <fcntl.h>
#include <io.h>
#endif

namespace {
using namespace std::chrono_literals;
constexpr auto option = "--sdr-recording-worker";
constexpr unsigned maxPath = 128 * 1024;
std::atomic<bool> unreaped{false};

// Private pipe protocol, identical executable and native sample representation at both ends.
struct Request {
    enum Kind : unsigned { Open, Data, Close } kind;
    unsigned pathBytes = 0, iq = 0, frames = 0, flags = 0;
    double rate = 0, center = 0;
};
constexpr unsigned wavFlag = 1, rawFlag = 2, gapFlag = 4, completeFlag = 8;
void receive(void *target, size_t size) {
    if (size && std::fread(target, 1, size, stdin) != size)
        throw std::runtime_error("Recorder input interrupted");
}
bool reply(bool success, const QString &message = {}) {
    auto bytes = message.toUtf8().toBase64();
    bytes.prepend(success ? '+' : '-');
    bytes.append('\n');
    return std::fwrite(bytes.constData(), 1, bytes.size(), stdout) == size_t(bytes.size()) &&
           std::fflush(stdout) == 0;
}
} // namespace

bool recorderRequested(int argc, char **argv) {
    return argc == 2 && std::strcmp(argv[1], option) == 0;
}

int runRecorder(sdr::RecordingOutputFactory outputs) {
#ifdef Q_OS_WIN
    if (_setmode(_fileno(stdin), _O_BINARY) == -1 || _setmode(_fileno(stdout), _O_BINARY) == -1)
        return 2;
#endif
    RecordingSession session(std::move(outputs));
    try {
        Request request{};
        receive(&request, sizeof(request));
        if (request.kind != Request::Open || !request.pathBytes || request.pathBytes > maxPath)
            throw std::runtime_error("Invalid recording request");
        QByteArray path(request.pathBytes, Qt::Uninitialized);
        receive(path.data(), path.size());
        sdr::Config config;
        config.sample_rate = request.rate;
        config.center_hz = request.center;
        const auto stem = session.start(QString::fromUtf8(path), request.flags & wavFlag,
                                        request.flags & rawFlag, config);
        if (!reply(true, stem))
            return 2;
        sdr::Block block;
        std::vector<float> audio;
        for (;;) {
            receive(&request, sizeof(request));
            if (request.kind == Request::Close) {
                const auto error = session.finish(request.flags & completeFlag);
                return reply(error.isEmpty(), error) && error.isEmpty() ? 0 : 2;
            }
            if (request.kind != Request::Data || request.iq > sdr::block_size ||
                request.frames > sdr::block_size)
                throw std::runtime_error("Invalid recording block");
            block.samples.resize(request.iq);
            block.discontinuity = request.flags & gapFlag;
            audio.resize(request.frames);
            receive(block.samples.data(), block.samples.size() * sizeof(sdr::IQ));
            receive(audio.data(), audio.size() * sizeof(float));
            session.write(block, audio);
            if (!reply(true))
                return 2;
        }
    } catch (const std::exception &error) {
        session.finish(false);
        reply(false, QString::fromUtf8(error.what()));
        return 2;
    }
}

RecordingChannel::RecordingChannel(sdr::RecordingOutputFactory outputs, const Deadline &deadline)
    : deadline_(deadline) {
    if (outputs)
        local_ = std::make_unique<RecordingSession>(std::move(outputs));
}

RecordingChannel::~RecordingChannel() {
    if (!child_ || child_->state() == QProcess::NotRunning)
        return;
    if (!acknowledged_ || !child_->waitForFinished(100)) {
        child_->kill();
        if (!child_->waitForFinished(300) && child_->state() != QProcess::NotRunning) {
            // QProcess destruction waits forever in this case. Quarantine at most one handle.
            unreaped = true;
            (void)child_.release();
        }
    }
}

QString RecordingChannel::exchange() {
    const auto limit =
        std::min(Clock::now() + 2s, Clock::time_point(Clock::duration(deadline_.load())));
    if (Clock::now() >= limit || child_->write(packet_) != packet_.size())
        throw std::runtime_error("Recorder deadline exceeded or pipe closed");
    while (!child_->canReadLine()) {
        auto left = std::chrono::ceil<std::chrono::milliseconds>(limit - Clock::now()).count();
        if (left <= 0 || !child_->waitForReadyRead(int(left))) {
            if (child_->canReadLine())
                break;
            throw std::runtime_error(child_->state() == QProcess::NotRunning
                                         ? "Recorder exited without acknowledgement"
                                         : "Recorder I/O timeout");
        }
    }
    const auto line = child_->readLine();
    const auto message = QString::fromUtf8(QByteArray::fromBase64(line.mid(1)));
    if (!line.startsWith('+'))
        throw std::runtime_error(message.toStdString());
    return message;
}

QString RecordingChannel::start(const QString &dir, bool wav, bool raw, const sdr::Config &config) {
    if (local_)
        return local_->start(dir, wav, raw, config);
    if (unreaped)
        throw std::runtime_error("Previous recorder still pending, restart application");
    const auto path = dir.toUtf8();
    if (path.size() > maxPath)
        throw std::runtime_error("Recording directory too long");
    wav_ = wav;
    raw_ = raw;
    child_ = std::make_unique<QProcess>();
    child_->setProcessChannelMode(QProcess::ForwardedErrorChannel);
    child_->start(QCoreApplication::applicationFilePath(), {QString::fromLatin1(option)});
    if (!child_->waitForStarted(2000))
        throw std::runtime_error("Could not start recorder");
    Request request{Request::Open};
    request.flags = (wav ? wavFlag : 0u) | (raw ? rawFlag : 0u);
    request.pathBytes = unsigned(path.size());
    request.rate = config.sample_rate;
    request.center = config.center_hz;
    packet_.append(reinterpret_cast<const char *>(&request), sizeof(request)).append(path);
    auto stem = exchange();
    active_ = true;
    return stem;
}

void RecordingChannel::write(const sdr::Block &block, std::span<const float> audio) {
    if (local_)
        return local_->write(block, audio);
    if (block.samples.size() > sdr::block_size || audio.size() > sdr::block_size)
        throw std::runtime_error("Oversized recorder payload");
    Request request{Request::Data};
    request.flags = block.discontinuity ? gapFlag : 0u;
    request.iq = raw_ ? unsigned(block.samples.size()) : 0;
    request.frames = wav_ ? unsigned(audio.size()) : 0;
    packet_.resize(0);
    packet_.append(reinterpret_cast<const char *>(&request), sizeof(request));
    if (request.iq)
        packet_.append(reinterpret_cast<const char *>(block.samples.data()),
                       request.iq * sizeof(sdr::IQ));
    if (request.frames)
        packet_.append(reinterpret_cast<const char *>(audio.data()), audio.size_bytes());
    active_ = false;
    exchange();
    active_ = true;
}

QString RecordingChannel::finish(bool complete) {
    if (local_)
        return local_->finish(complete);
    if (!active_)
        return {};
    Request request{Request::Close};
    request.flags = complete ? completeFlag : 0u;
    packet_.resize(0);
    packet_.append(reinterpret_cast<const char *>(&request), sizeof(request));
    try {
        exchange();
        active_ = false;
        acknowledged_ = true;
        return {};
    } catch (const std::exception &e) {
        return QString::fromUtf8(e.what());
    }
}
