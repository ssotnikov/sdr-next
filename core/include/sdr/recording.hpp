#pragma once
#include "types.hpp"
#include <filesystem>
#include <functional>
#include <memory>
#include <ostream>
#include <span>
#include <vector>

namespace sdr {
class RecordingOutput {
  public:
    virtual ~RecordingOutput() = default;
    virtual std::ostream &stream() = 0;
    virtual void close() = 0;
};
using RecordingOutputFactory =
    std::function<std::unique_ptr<RecordingOutput>(const std::filesystem::path &)>;
std::unique_ptr<RecordingOutput> open_recording_output(const std::filesystem::path &);

class WavWriter {
  public:
    explicit WavWriter(RecordingOutputFactory = {});
    ~WavWriter();
    void open(const std::filesystem::path &);
    void write(std::span<const float>);
    void close();
    std::uint64_t samples() const { return samples_; }

  private:
    RecordingOutputFactory factory_;
    std::unique_ptr<RecordingOutput> output_;
    std::uint64_t samples_ = 0;
    std::vector<std::uint16_t> pcm_;
};
class IqWriter {
  public:
    explicit IqWriter(RecordingOutputFactory = {});
    void open(const std::filesystem::path &);
    void write(std::span<const IQ>);
    void close();
    std::uint64_t samples() const { return samples_; }

  private:
    RecordingOutputFactory factory_;
    std::unique_ptr<RecordingOutput> output_;
    std::uint64_t samples_ = 0;
};
} // namespace sdr
