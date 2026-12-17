#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <sdr/device_plugin.h>
#include <thread>
namespace {
std::atomic<uint32_t> active{0}, created{0}, destroyed{0}, overlap{0};
thread_local const char *error = "";
using Probe = void(SDR_CALL *)(const char *);
Probe probe = nullptr;
int32_t SDR_CALL enumerate(uint32_t index, sdr_device_info *out) {
    if (index)
        return SDR_EOF;
    if (!out || out->struct_size < sizeof(*out))
        return SDR_ERROR;
    if (probe)
        probe("enumerate");
    *out = {};
    out->struct_size = sizeof(*out);
    out->capabilities = SDR_DEVICE_GAIN;
    std::strcpy(out->key, "unit:0");
    std::strcpy(out->label, "Session test source");
    out->rate_count = 1;
    out->rates[0] = 240000;
    out->min_hz = 100000;
    out->max_hz = 6000000000;
    out->min_gain = 0;
    out->max_gain = 40;
    return SDR_OK;
}
void *SDR_CALL create(const char *, const sdr_device_config *requested, sdr_device_config *actual) {
    if (!requested || !actual)
        return nullptr;
    if (probe)
        probe("create");
    if (requested->bias_t || requested->ppm || requested->direct_sampling) {
        error = "Unsupported control requested";
        return nullptr;
    }
    if (requested->center_hz == 123456789) {
        error = "Injected source open failure";
        return nullptr;
    }
    if (active.fetch_add(1) != 0) {
        --active;
        ++overlap;
        error = "A second source was created before the first was destroyed";
        return nullptr;
    }
    try {
        auto *instance = new int(0);
        ++created;
        *actual = *requested;
        actual->sample_rate = 240000;
        actual->center_hz = std::floor(actual->center_hz / 1000) * 1000;
        return instance;
    } catch (...) {
        --active;
        error = "Allocation failed";
        return nullptr;
    }
}
void SDR_CALL destroy(void *instance) {
    if (instance) {
        if (probe)
            probe("destroy");
        delete static_cast<int *>(instance);
        --active;
        ++destroyed;
    }
}
int32_t SDR_CALL read(void *, sdr_iq *out, uint32_t capacity, uint32_t *count, uint32_t *flags) {
    if (!out || !count || !flags)
        return SDR_ERROR;
    if (probe)
        probe("read");
    std::this_thread::sleep_for(std::chrono::milliseconds(10));
    *count = std::min(capacity, uint32_t(2400));
    *flags = 0;
    for (uint32_t i = 0; i < *count; ++i)
        out[i] = {0.5f, 0};
    return SDR_OK;
}
const char *SDR_CALL last_error() { return error; }
} // namespace
extern "C" SDR_EXPORT void SDR_CALL sdr_test_set_probe(Probe callback) {
    probe = callback;
}
extern "C" SDR_EXPORT uint32_t SDR_CALL sdr_test_session_stat(uint32_t key) {
    switch (key) {
    case 0:
        return active;
    case 1:
        return created;
    case 2:
        return destroyed;
    default:
        return overlap;
    }
}
extern "C" SDR_EXPORT int32_t SDR_CALL sdr_device_plugin_init(uint32_t major, uint32_t minor,
                                                              sdr_device_api *out) {
    if (!out || major != SDR_DEVICE_ABI_MAJOR || minor > SDR_DEVICE_ABI_MINOR)
        return SDR_ERROR;
    *out = {sizeof(*out),
            SDR_DEVICE_ABI_MAJOR,
            SDR_DEVICE_ABI_MINOR,
            "org.sdr.test.session",
            enumerate,
            create,
            destroy,
            read,
            last_error};
    return SDR_OK;
}
