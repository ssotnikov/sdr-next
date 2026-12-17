#include <algorithm>
#include <bit>
#include <cmath>
#include <fstream>
#include <utility>
#include <sdr/recording.hpp>
#include <stdexcept>

namespace sdr {
namespace {
class FileRecordingOutput final : public RecordingOutput {
    std::ofstream file_;

  public:
    explicit FileRecordingOutput(const std::filesystem::path &path)
        : file_(path, std::ios::binary | std::ios::trunc) {
        if (!file_)
            throw std::runtime_error("Cannot create recording file (permission denied or unavailable)");
    }
    std::ostream &stream() override { return file_; }
    void close() override {
        file_.close();
        if (file_.fail())
            throw std::runtime_error("Recording close failed");
    }
};
void u16(std::ostream &out, std::uint16_t value) {
    const char b[] = {static_cast<char>(value), static_cast<char>(value >> 8)};
    out.write(b, 2);
}
void u32(std::ostream &out, std::uint32_t value) {
    const char b[] = {static_cast<char>(value), static_cast<char>(value >> 8),
                      static_cast<char>(value >> 16), static_cast<char>(value >> 24)};
    out.write(b, 4);
}
constexpr bool fits_wav(std::uint64_t written, std::uint64_t incoming) {
    // RIFF size includes 36 bytes before the mono PCM16 payload.
    constexpr auto max_samples = (UINT32_MAX - 36u) / 2u;
    return written <= max_samples && incoming <= max_samples - written;
}
static_assert(fits_wav(2'147'483'628, 1));
static_assert(!fits_wav(2'147'483'628, 2));
static_assert(!fits_wav(2'147'483'629, 1));
static_assert(!fits_wav(1, UINT64_MAX));

void header(std::ostream &s, std::uint32_t bytes) {
    s.write("RIFF", 4);
    u32(s, 36 + bytes);
    s.write("WAVEfmt ", 8);
    u32(s, 16);
    u16(s, 1);
    u16(s, 1);
    u32(s, audio_rate);
    u32(s, audio_rate * 2);
    u16(s, 2);
    u16(s, 16);
    s.write("data", 4);
    u32(s, bytes);
}
} // namespace
std::unique_ptr<RecordingOutput> open_recording_output(const std::filesystem::path &path) {
    return std::make_unique<FileRecordingOutput>(path);
}
WavWriter::WavWriter(RecordingOutputFactory factory) : factory_(std::move(factory)) {
    if (!factory_)
        factory_ = open_recording_output;
}
IqWriter::IqWriter(RecordingOutputFactory factory) : factory_(std::move(factory)) {
    if (!factory_)
        factory_ = open_recording_output;
}
WavWriter::~WavWriter() {
    try {
        close();
    } catch (...) {
    }
}
void WavWriter::open(const std::filesystem::path &path) {
    close();
    samples_ = 0;
    output_ = factory_(path);
    if (!output_)
        throw std::runtime_error("Cannot create WAV output");
    auto &stream = output_->stream();
    pcm_.reserve(block_size);
    header(stream, 0);
    if (!stream)
        throw std::runtime_error("Cannot write WAV header");
}
void WavWriter::write(std::span<const float> data) {
    if (!output_)
        throw std::logic_error("WAV recorder is closed");
    auto &stream = output_->stream();
    if (!fits_wav(samples_, data.size()))
        throw std::runtime_error("WAV size limit reached (4 GiB)");
    auto &bytes = pcm_;
    bytes.clear();
    for (const float x : data) {
        const auto v = static_cast<std::int16_t>(
            std::lround(std::clamp(std::isfinite(x) ? x : 0.f, -1.f, 1.f) * 32767));
        auto word = static_cast<std::uint16_t>(v);
        if constexpr (std::endian::native == std::endian::big)
            word = static_cast<std::uint16_t>((word >> 8) | (word << 8));
        bytes.push_back(word);
    }
    stream.write(reinterpret_cast<const char *>(bytes.data()),
                  static_cast<std::streamsize>(bytes.size() * 2));
    if (!stream)
        throw std::runtime_error("WAV write failed (disk full or unavailable)");
    samples_ += data.size();
}
void WavWriter::close() {
    if (!output_)
        return;
    auto output = std::move(output_);
    auto &stream = output->stream();
    bool failed = !stream;
    try {
        if (!failed) {
            stream.seekp(0);
            header(stream, static_cast<std::uint32_t>(samples_ * 2));
            stream.flush();
            failed = !stream;
        }
    } catch (...) {
        failed = true;
    }
    try {
        output->close();
    } catch (...) {
        failed = true;
    }
    if (failed || stream.fail())
        throw std::runtime_error("WAV recording is incomplete");
}
void IqWriter::open(const std::filesystem::path &path) {
    close();
    samples_ = 0;
    output_ = factory_(path);
    if (!output_ || !output_->stream())
        throw std::runtime_error("Cannot create IQ file");
}
void IqWriter::write(std::span<const IQ> data) {
    if (!output_)
        throw std::logic_error("IQ recorder is closed");
    auto &stream = output_->stream();
    if constexpr (std::endian::native == std::endian::little) {
        static_assert(sizeof(IQ) == 8);
        stream.write(reinterpret_cast<const char *>(data.data()),
                      static_cast<std::streamsize>(data.size_bytes()));
    } else
        for (const auto x : data) {
            u32(stream, std::bit_cast<std::uint32_t>(x.real()));
            u32(stream, std::bit_cast<std::uint32_t>(x.imag()));
        }
    if (!stream)
        throw std::runtime_error("IQ write failed (disk full or unavailable)");
    samples_ += data.size();
}
void IqWriter::close() {
    if (!output_)
        return;
    auto output = std::move(output_);
    auto &stream = output->stream();
    bool failed = !stream;
    try {
        stream.flush();
        failed = failed || !stream;
    } catch (...) {
        failed = true;
    }
    try {
        output->close();
    } catch (...) {
        failed = true;
    }
    if (failed || stream.fail())
        throw std::runtime_error("IQ recording is incomplete");
}
} // namespace sdr
