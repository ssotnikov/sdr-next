#include <algorithm>
#include <array>
#include <cmath>
#include <iostream>
#include <numbers>
#include <sdr/dsp.hpp>
#include <span>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
constexpr double pi = std::numbers::pi;
constexpr double tone_hz = 1000;
constexpr double offset_hz = 12000;
constexpr unsigned expected_audio_rate = 48000;
void check(bool value, const char *message) {
    if (!value)
        throw std::runtime_error(message);
}
std::vector<sdr::IQ> signal(double rate, const std::string &mode) {
    // Closed-form modulation, independent of Source's recursive FM generator.
    std::vector<sdr::IQ> result(static_cast<std::size_t>(rate * 2));
    for (std::size_t i = 0; i < result.size(); ++i) {
        const double t = static_cast<double>(i) / rate;
        double amplitude = 0.5, phase = 2 * pi * offset_hz * t;
        if (mode == "AM")
            amplitude *= 1 + 0.5 * std::sin(2 * pi * tone_hz * t);
        else
            phase -= (mode == "WFM" ? 50000 : 2500) / tone_hz * std::cos(2 * pi * tone_hz * t);
        result[i] = {static_cast<float>(amplitude * std::cos(phase)),
                     static_cast<float>(amplitude * std::sin(phase))};
    }
    return result;
}
double tone_fit(std::span<const float> audio, double hz) {
    double energy = 0, ss = 0, cc = 0, sc = 0, xs = 0, xc = 0;
    // The accepted 50 ms transition exclusion; stride 8 remains above Nyquist
    // for the 1 kHz frequency search and keeps the independent fit inexpensive.
    for (std::size_t i = 2400; i < audio.size(); i += 8) {
        const double p = 2 * pi * hz * i / expected_audio_rate;
        const double s = std::sin(p), c = std::cos(p), x = audio[i];
        energy += x * x;
        ss += s * s;
        cc += c * c;
        sc += s * c;
        xs += x * s;
        xc += x * c;
    }
    const double det = ss * cc - sc * sc;
    check(det > 0 && energy > 0, "Nonempty tone fit");
    const double a = (xs * cc - xc * sc) / det, b = (xc * ss - xs * sc) / det;
    return std::sqrt(std::clamp((a * xs + b * xc) / energy, 0.0, 1.0));
}
struct Result {
    std::array<std::size_t, 4> frames{};
    double fit = 0;
    int frequency = 0;
};
Result run(const std::vector<sdr::IQ> &iq, double rate, const std::string &mode, unsigned layout) {
    sdr::Config config;
    config.sample_rate = rate;
    config.mode = mode;
    config.offset_hz = offset_hz;
    sdr::Demodulator demod;
    demod.configure(config);
    std::vector<float> audio, part;
    const std::array<std::size_t, 5> irregular{1, 127, 4093, 16384, 65521};
    std::size_t cursor = 0, index = 0;
    Result result;
    for (std::size_t checkpoint = 0; checkpoint < result.frames.size(); ++checkpoint) {
        const auto end = static_cast<std::size_t>(rate * (checkpoint + 1) / 2);
        while (cursor < end) {
            const auto requested = layout == 0   ? std::size_t(16384)
                                   : layout == 1 ? std::size_t(4096)
                                                 : irregular[index++ % irregular.size()];
            const auto count = std::min(end - cursor, requested);
            demod.process(std::span<const sdr::IQ>(iq).subspan(cursor, count), part);
            audio.insert(audio.end(), part.begin(), part.end());
            cursor += count;
        }
        result.frames[checkpoint] = audio.size();
        // Independent nominal time -> frame count, not the implementation's
        // decimator/phase algorithm. One terminal frame covers finite-grid
        // truncation and floating point boundary rounding, not a latency SLO.
        const auto ideal = static_cast<long double>(end) * expected_audio_rate / rate;
        const auto lower = static_cast<std::size_t>(std::floor(ideal));
        const auto upper = static_cast<std::size_t>(std::ceil(ideal));
        check(audio.size() <= upper && audio.size() + 1 >= lower,
              "Frame count stays on the nominal time grid at every checkpoint");
        demod.process({}, part);
        check(part.empty(), "Empty IQ does not repeat previous audio");
    }
    result.fit = tone_fit(audio, tone_hz);
    check(result.fit >= 0.95, "Accepted tone correlation across fractional rates");
    double best = -1;
    for (int hz = 980; hz <= 1020; ++hz) {
        const double fit = tone_fit(audio, hz);
        if (fit > best) {
            best = fit;
            result.frequency = hz;
        }
    }
    check(std::abs(result.frequency - tone_hz) <= tone_hz * 0.01,
          "Accepted tone frequency across fractional rates");
    return result;
}
} // namespace
int main() {
    try {
        check(sdr::audio_rate == expected_audio_rate, "Documented audio contract is 48 kHz");
        for (const double rate : {240000.0, 240001.0, 1000000.0, 2048000.0, 2400000.0}) {
            for (const std::string mode : {"AM", "NFM", "WFM"}) {
                const auto iq = signal(rate, mode);
                std::array<std::size_t, 4> reference{};
                for (unsigned layout = 0; layout < 3; ++layout) {
                    const auto result = run(iq, rate, mode, layout);
                    if (layout == 0)
                        reference = result.frames;
                    else
                        check(result.frames == reference,
                              "IQ block partition does not change cumulative audio counts");
                    std::cout << mode << " input_rate=" << rate << " layout=" << layout
                              << " frames=";
                    for (auto count : result.frames)
                        std::cout << count << ',';
                    std::cout << " tone_correlation=" << result.fit
                              << " frequency_hz=" << result.frequency << '\n';
                }
            }
        }
        return 0;
    } catch (const std::exception &error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
