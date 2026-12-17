# SDR Next

A desktop SDR receiver built with C++20 and Qt Quick. The current v0.1 implementation is a preview build: full hardware validation and endurance acceptance testing are not yet complete.

Implemented features include separate dynamically loaded HackRF, RTL-SDR, and Airspy modules using a common Device Provider API; file and synthetic IQ sources; AM/NFM/WFM demodulation; spectrum and waterfall displays; audio output; WAV/Raw IQ recording; settings; and native Source/Demodulator plugins. The application also works without hardware modules. Hardware and endurance qualification are still in progress.

- [User guide](docs/USER_GUIDE.md)
- [Release builds, extensions and distribution checklist](docs/RELEASE.md)
- [License](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md)
- [Building and testing](docs/DEVELOPER_GUIDE.md)
- [Plugin SDK](docs/sdr/PLUGIN_SDK.md)
- [Device modules](docs/sdr/DEVICE_PLUGIN_API.md)

The project's own code is licensed under MIT. Qt, SoapySDR, and separately installed drivers have their own distribution terms. The application does not transmit telemetry automatically. TX, remote sources, and untrusted plugins are outside the scope of v0.1.

### Windows USB scheduling

MSVC x64 builds with Soapy device modules build a local libusb 1.0.30 DLL.
CMake fetches the pinned release on first configuration. For offline builds
pass `-DSDR_LIBUSB_ARCHIVE=<absolute path to libusb-1.0.30.tar.bz2>`.
See [the source kit](cmake/libusb/README.md). IOCP threads request Above Normal
by default. Set `SDR_IOCP_MODE=A` before launch to keep the Windows priority.
The external SoapySDR runtime and hardware drivers are still required.
