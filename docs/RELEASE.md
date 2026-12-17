# Release and extension builds

SDR Next 0.1 is a preview. Use a fresh checkout, build directory and staging
directory. Record the commit, toolchain, dependency versions and SHA-256 of
each artifact. A successful build alone does not qualify hardware or a release.

## Prerequisites

Use x86-64, C++20, CMake 3.22+, Ninja, Git, Python 3.10+ and shared Qt 6.10.0
(Core, Gui, Qml, Quick, QuickControls2 and Multimedia). Run commands from the
repository root. Use Node 24 for the offline JavaScript tests. See the
[developer guide](DEVELOPER_GUIDE.md) for SDK acquisition, Qt configuration,
container tests and system packages. [Dependency pins](../dependencies.lock.json)
and the vcpkg manifest cover source acquisition. Keep SDKs outside the checkout.

The optional SoapySDR 0.8 SDK enables the HackRF, RTL-SDR and Airspy providers.
Check bin/devices for the three library and JSON pairs. Missing headers can
silently produce a software-only build. Install the matching runtime and
vendor drivers separately. Use SDR_ENABLE_SOAPY=OFF for a software-only CMake
build. Do not copy native test fixtures into production packages.

## Windows x64

Use PowerShell 7, VS 2026 Desktop development with C++, Windows SDK and the
Qt msvc2022_64 kit. Set QT_ROOT, SOAPY_SDK and QT_SOURCE to absolute paths for
the Qt SDK, Soapy prefix and matching Qt sources. For a build without a local
Soapy SDK omit -SoapySdkPrefix and use -WithoutDeviceModules when packaging.
The build script configures Release and runs CTest. MSVC hardware builds use
the pinned [libusb source kit](../cmake/libusb/README.md). For offline use pass
-LibusbArchive with the absolute path to the release tarball.

```powershell
$ErrorActionPreference = 'Stop'
./scripts/build.ps1 -QtRoot $env:QT_ROOT -SoapySdkPrefix $env:SOAPY_SDK -BuildDirectory build/win
Invoke-WebRequest https://raw.githubusercontent.com/apache/tika/dbcbb368e0a913e1a74cca61347fd6ce24bc6d7e/NOTICE.txt -OutFile build/tika-NOTICE.txt
./scripts/package-windows.ps1 -QtRoot $env:QT_ROOT -BuildDirectory build/win -OutputDirectory dist/win -WithoutOptionalWindowsBinaries -QtNoticeSource $env:QT_SOURCE -TikaNotice build/tika-NOTICE.txt
./scripts/smoke-windows.ps1 -PackageDirectory dist/win
python scripts/check-map-notices.py dist/win
if ($LASTEXITCODE) { throw 'Notice check failed' }
Compress-Archive -Path dist/win/* -DestinationPath dist/sdr-next-win-x64.zip
Get-FileHash dist/sdr-next-win-x64.zip
```

This variant expects the Microsoft Visual C++ x64 runtime on the target.
Test Start-SDR.cmd outside the development environment. Supply the Soapy
runtime through SDR_SOAPY_RUNTIME for physical devices.

## Linux x86-64

For a portable build use Ubuntu 22.04 and GCC 11, Qt built from pinned sources
with XCB and Wayland, patchelf, dpkg-query, libicu70 and libjpeg-turbo8.
Use the [Linux source notes](sdr/QT_LINUX_SOURCE_PROVENANCE.md) for dependency
sources. Test separately on Ubuntu 24.04 and Debian 12. Set QT_ROOT, QT_SOURCE
and SOAPY_SDK as above. Run in a desktop session for the smoke check.

```sh
set -eu
cmake -S . -B build/linux -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DSDR_INSTALL_LINUX_PORTABLE=ON "-DCMAKE_PREFIX_PATH=$QT_ROOT;$SOAPY_SDK"
cmake --build build/linux --parallel 4
ctest --test-dir build/linux --output-on-failure
cmake --install build/linux --prefix "$PWD/dist/linux"
curl -fL https://raw.githubusercontent.com/apache/tika/dbcbb368e0a913e1a74cca61347fd6ce24bc6d7e/NOTICE.txt -o build/tika-NOTICE.txt
python3 scripts/collect-qt-notices.py dist/linux "$QT_SOURCE" build/tika-NOTICE.txt
python3 scripts/check-map-notices.py dist/linux
dist/linux/bin/sdr_app --smoke-test
tar -C dist/linux -czf dist/sdr-next-linux-x86_64.tar.gz .
sha256sum dist/sdr-next-linux-x86_64.tar.gz
```

## Independent extensions

No Qt or running receiver is needed for the examples. Use a matching 64-bit
toolchain in a VS developer shell or Linux shell. Replace source-example with
demod-example or device-example for the other contracts.

```sh
cmake -S plugins/source-example -B build/source-example -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build/source-example
```

Keep each generated manifest next to its DLL or SO. Load a trusted Source or
Demodulator manifest in Extensions. Place a Device Provider pair in devices
beside the executable and refresh with reception stopped. Never enable
untrusted native code. See the [C ABI and Rust example](sdr/PLUGIN_SDK.md),
[device API](sdr/DEVICE_PLUGIN_API.md) and [appearance examples](sdr/examples/appearance/README.md).

## Distribution checklist

- Check [LICENSE](../LICENSE), [third-party notices](../THIRD_PARTY_NOTICES.md),
  the IBM Plex OFL, satellite.js license, map attribution, Qt licenses,
  SBOMs and generated attributions against the staged files.
- Keep matching dependency sources, patches, build instructions and notices
  alongside the release. Review [Windows Qt sources](sdr/QT_WINDOWS_SOURCE_PROVENANCE.md)
  and the Linux notes above. Check licenses/libusb when shipping libusb.
- The [preview checksums](../ci/preview-20261111.json) belong only to the
  archived November preview used by scripts/audit-preview.py. Generate fresh
  checksums for new archives. Do not reuse historic acceptance claims.
- Verify extracted packages on clean targets, with and without optional
  hardware providers. Exclude local settings, recordings, traces and credentials.
