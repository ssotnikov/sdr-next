#pragma once
#include <filesystem>
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <dlfcn.h>
#endif

namespace sdr::detail {
class SharedLibrary {
  public:
    explicit SharedLibrary(const std::filesystem::path &path) {
        const auto absolute = std::filesystem::absolute(path);
#ifdef _WIN32
        handle_ =
            LoadLibraryExW(absolute.c_str(), nullptr,
                           LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
#else
        handle_ = dlopen(absolute.c_str(), RTLD_NOW | RTLD_LOCAL);
#endif
    }
    SharedLibrary(const SharedLibrary &) = delete;
    SharedLibrary &operator=(const SharedLibrary &) = delete;
    ~SharedLibrary() {
        if (!handle_)
            return;
#ifdef _WIN32
        FreeLibrary(handle_);
#else
        dlclose(handle_);
#endif
    }
    template <class Function> Function symbol(const char *name) const {
        if (!handle_)
            return nullptr;
#ifdef _WIN32
        return reinterpret_cast<Function>(GetProcAddress(handle_, name));
#else
        return reinterpret_cast<Function>(dlsym(handle_, name));
#endif
    }

  private:
#ifdef _WIN32
    HMODULE handle_ = nullptr;
#else
    void *handle_ = nullptr;
#endif
};
} // namespace sdr::detail
