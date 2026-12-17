# SDR Next Windows libusb source kit

libusb 1.0.30, LGPL-2.1-or-later. See COPYING and the copyright notices
in the upstream archive. The SDR Next changes in this directory are
available under LGPL-2.1-or-later. On 2026-12-17 SDR Next modified
libusb/os/windows_common.c by inserting iocp.inc at IOCP thread startup.
CMake applies the modification to a build copy. The archive is unchanged.

From this directory in a Visual Studio 2026 x64 developer prompt run

```
cmake -S . -B out -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build out --target sdr_libusb
```

The packaged kit builds offline. For a repository checkout use
`-DSDR_LIBUSB_ARCHIVE=<absolute path to libusb-1.0.30.tar.bz2>`
or allow CMake to fetch the pinned release. To modify upstream sources,
edit the extracted files in out/libusb-1.0.30 and rerun both commands.
With SDR Next closed, replace libusb-1.0.dll next to sdr_app.exe with
out/libusb-1.0.dll. No system DLL installation is needed.
