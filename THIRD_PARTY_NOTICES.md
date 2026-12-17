# Third-party notices — preview distribution

The project's own sdr-app code is distributed under the MIT license (LICENSE). Third-party components retain their own terms; the complete executable package is not declared to be entirely MIT-licensed.

## Qt 6.10.0

The application uses dynamically linked Qt Core, Gui, Qml, Quick, QuickControls2/Fusion, Multimedia, and their required dependencies. The selected open-source licensing option is subject to the licenses of the respective modules (including LGPLv3); the source code for the exact version is available in the [Qt download archive](https://download.qt.io/archive/qt/6.10/6.10.0/). The primary license texts are included in licenses; the complete set of third-party components is determined from the Qt SBOM and the actual DLL/SO files in each package.

Qt libraries must remain replaceable with compatible builds. The application source code and CMake instructions allow the application to be rebuilt and relinked. The packaging process does not link Qt statically. The terms applicable to the selected modules and their transitive components must be reviewed before the final release.

The Windows build uses the native multimedia backend. The packaging script disables automatic FFmpeg deployment and uses the operating system's ICU library when the deployed copy matches the system file. The package inventory identifies the Microsoft redistributables included with each build.

The Linux preview built from the pinned Qt sources uses PulseAudio for audio output and includes Qt's XCB and Wayland client plugins. FFmpeg is disabled in this build. The Qt SDK's SPDX documents are included under `licenses/qt-sbom/` when supplied by the SDK. These documents describe the SDK build, including files that are outside this package, and record the SDK checksums before deployment. The source revisions used for the Linux build are recorded in `dependencies.lock.json` in the application source repository.

The audited Linux and Windows previews include a Qt attribution index and license texts under `licenses/qt-attributions/`. The index maps reachable Qt SPDX attribution records to their source entries and included texts. It includes records for platform-conditional code. The Windows index also includes the Qt SDK's records for bundled modules, such as FreeType, HarfBuzz, and PCRE2. The corresponding Qt source companions contain the Public Suffix List data used by Qt Network, under MPL-2.0.

The Ubuntu 22.04 reference build of Qt contains code from the X.Org libraries `libx11` 2:1.7.5-1ubuntu0.4, `libxcb` 1.14-3ubuntu3, and `xcb-util` 0.4.0-1build2. The copyright and license notices from the Ubuntu development packages used for this build are in `licenses/linux-qt/`. Review the XCB link inputs when rebuilding Qt with a different toolchain or dependency set.

The Linux portable package bundles ICU 70 and libjpeg-turbo (JPEG ABI 8) from Ubuntu 22.04. Package versions, file hashes, and the Ubuntu copyright notices are included in `licenses/linux-portable-runtime/`. The ICU libraries that depend on each other use a relative runtime search path. The matching Ubuntu source packages accompany the release.

## Natural Earth

The map uses [Natural Earth 1:110m land data](https://github.com/nvkelso/natural-earth-vector/blob/master/geojson/ne_110m_land.geojson).
The bundled dataset in `app/Land.js` contains exterior rings with coordinates rounded to 0.01 degrees.

## satellite.js 5.0.0

The satellite planner uses [satellite.js](https://github.com/shashwatak/satellite-js) under the MIT license. The bundled source adapts the UMD wrapper for QML. The license text is included in `third_party/licenses/satellite.js.txt` and distributed under `licenses/upstream/`.

## libusb (Windows MSVC packages with Soapy device modules)

The replaceable libusb-1.0.dll is built from [libusb 1.0.30](https://github.com/libusb/libusb/releases/tag/v1.0.30)
with the SDR Next Windows IOCP scheduling change dated 2026-12-17.
It is distributed under LGPL-2.1-or-later, without warranty. See licenses/libusb
for COPYING, source archive with upstream copyrights, patch, build recipe
and replacement instructions. Users may modify and replace this library
and reverse engineer the application to debug those modifications.

## SoapySDR and hardware drivers

SoapySDR 0.8 is an external runtime accessed through its public C API; upstream: [pothosware/SoapySDR](https://github.com/pothosware/SoapySDR), BSL-1.0. Users install SoapyHackRF/SoapyRTLSDR/SoapyAirspy, device SDKs and any additional driver dependencies separately. These components are not copied by the packaging process and are not covered by the application's MIT license. Driver terms may differ, including copyleft licenses; distributing them together requires a separate review.

## Build tools and compiler runtime

The Qt SDK, CMake, Ninja, Cargo/Rust, and build environments are not included in the executable package. When MinGW is used, its runtime components are distributed under their own terms, including applicable runtime exceptions; the presence and text of these terms are checked for each specific preview build.

The source repository includes a modified SoapySDR vcpkg port recipe derived from microsoft/vcpkg, copyright Microsoft Corporation, under the MIT license. See cmake/vcpkg-ports/soapysdr/LICENSE.txt. This recipe license does not replace the SoapySDR library's BSL-1.0 license.

## Status

The final G6 gate requires checking the actual binary dependencies, all applicable notices, and license texts. The Windows `package-manifest.json` records filenames, sizes, and SHA-256 hashes. The Qt SPDX documents provide license and dependency information for the SDK, while the shipped binary inventory determines which records apply to each package.

## IBM Plex fonts

The application embeds unmodified IBM Plex Sans (Regular, Medium, SemiBold) and IBM Plex Mono (Regular, Medium) fonts. Copyright and SIL Open Font License 1.1: see assets/fonts/OFL.txt in source distributions and licenses/IBM-Plex/OFL.txt in application packages. Font filenames and SHA-256 identifiers are listed in assets/fonts/README.md.
