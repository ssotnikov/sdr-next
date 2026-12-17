# Сборка и проверка

## Среда

C++20, CMake ≥3.22, Qt **6.10.0** Core/Gui/Qml/Quick/QuickControls2/Multimedia. См. [матрицу платформ](sdr/ADR-013-desktop-platforms.md) и [сборку дистрибутива](RELEASE.md). Qt задаётся через `CMAKE_PREFIX_PATH`, без машинных путей в tracked presets. Скачать SDK можно официальным Qt installer или aqtinstall; download/build caches находятся вне репозитория.

SoapySDR headers ABI 0.8 обнаруживаются через `CMAKE_PREFIX_PATH`/`SDR_SOAPY_INCLUDE_DIR` только при сборке optional модулей устройств. Runtime загружается внутри модулей по C ABI; драйверы устанавливаются отдельно. `SDR_ENABLE_SOAPY=OFF` или отсутствие SDK исключает три Soapy provider из сборки, сохраняя хост, software RX и SDK-пример. Core/GUI не содержат Soapy-кода и списка семейств. Для Windows-сборки используется MSVC из Visual Studio 2026. Локальная MinGW-сборка — дополнительное свидетельство, не замена MSVC gate.

## Ручная установка или дополнение MSVC

Выберите установленную Visual Studio 2026 или Build Tools 2026 в **Visual Studio Installer → Modify / Изменить**. Добавьте **Desktop development with C++**, инструменты **MSVC x64/x86** (v145) и Windows SDK. CMake и Ninja можно установить в составе C++ CMake tools for Windows.

Откройте **Developer PowerShell for VS 2026** для x64 и проверьте `cl /Bv`. Скрипт `scripts/build.ps1` находит установку 2026 через `vswhere` и загружает окружение самостоятельно. Официальный комплект Qt 6.10.0 для MSVC по-прежнему называется `msvc2022_64`. [Установка инструментов MSVC](https://learn.microsoft.com/en-us/cpp/overview/acquire-msvc?view=msvc-180)

Сборка расширений отдельно от приложения описана в [Plugin SDK Guide](sdr/PLUGIN_SDK.md).

## Headless (Qt не требуется)

```sh
cmake -S . -B build/core -DSDR_BUILD_GUI=OFF -DSDR_ENABLE_SOAPY=OFF -DCMAKE_BUILD_TYPE=Release
cmake --build build/core --config Release --parallel 4
ctest --test-dir build/core -C Release --output-on-failure
```

Тесты проверяют порядок/ограничение очереди, нормировку и bins FFT, контрольный AM/NFM/WFM тон, RIFF/CF32 round-trip, EOF/повреждение данных, загрузку/отклонение ABI и удержание библиотеки живым instance.

## Desktop

```sh
cmake -S . -B build/desktop -DCMAKE_PREFIX_PATH=/path/to/Qt/6.10.0/gcc_64 -DCMAKE_BUILD_TYPE=Release
cmake --build build/desktop --config Release --parallel 4
ctest --test-dir build/desktop -C Release --output-on-failure
build/desktop/bin/sdr_app --smoke-test
```

В Windows используйте Developer PowerShell для Visual Studio 2026 и Qt msvc2022_64. У много-конфигурационного генератора binaries находятся в `bin/Release/`; у Ninja/Make — в `bin/`. При запуске из build-каталога Qt/компиляторные DLL должны быть доступны в PATH. Упаковка — отдельный шаг, SDK не заменяет deployed package.

`sdr_engine_tests` проверяет источник → DSP → запись → файловый RX, metadata count/complete, отклонение перенастройки при записи, duplicate plugin identity и отключение расширений. `--smoke-test` открывает GUI и выходит через 2 секунды; сам по себе не тестирует долгий RX/аудио.

`sdr_settings_tests` проверяет восстановление значений и сохранность повреждённого/неподдерживаемого JSON. `sdr_ui_tests` запускает настоящий Main.qml, RX synthetic, несколько кадров spectrum/waterfall, zoom, темы, RU/EN и перестановку панели. Он использует offscreen из Qt SDK; такой backend не заявляется частью Windows runtime-поставки.

Обычные QML-проверки создают Controller с отключенным аудиовыходом: status.audioSinkState остается -1, поток Qt к устройству не открывается. Реальные аудиопроверки требуют SDR_TEST_AUDIO_OUTPUT=1; на Windows по умолчанию нужен уникальный CABLE Input (VB-Audio Virtual Cable), без fallback. Имя можно явно задать SDR_TEST_AUDIO_OUTPUT_NAME. На Linux opt-in использует явно названный выход либо System default тестового стенда; обычная WSL-проверка остается без аудио. Для локальных тестов этого проекта используется только CABLE Input, физический аудиовыход WSL не включается.

```powershell
$env:SDR_TEST_AUDIO_OUTPUT='1'
$env:SDR_TEST_AUDIO_OUTPUT_NAME='CABLE Input (VB-Audio Virtual Cable)'
ctest --test-dir build/desktop -R '^qml$' --output-on-failure
```

`sdr_session_tests` проверяет независимый device fixture и [контракт настройки](sdr/ADR-031-configuration-outcomes.md). `sdr_recording_tests` проверяет ошибки записи без аудиоустройства.

Модули устройств собираются в `bin/devices`: отдельные HackRF/RTL-SDR/Airspy DLL/SO и manifest. Хост сканирует только `devices` рядом с executable. `sdr_device_tests` проверяет SDK и отрицательные ABI fixtures, `sdr_provider_engine_tests` — discovery, отсутствие модулей, локальные ошибки, actual config и stop/remove/re-add. `SDR_TEST_HACKRF=1` включает физический HackRF-сценарий QML; без устройства его не следует выдавать за выполненный.

Переносимый пакет: `./scripts/package-windows.ps1 -QtRoot <Qt SDK> -BuildDirectory build/desktop -OutputDirectory dist/<new-name>`. Проверка с очищенным developer PATH: `./scripts/smoke-windows.ps1 -PackageDirectory dist/<new-name>`. `Start-SDR.cmd` явно выбирает Windows platform plugin; `qt.conf` закрепляет относительные пути. Внешний Soapy runtime задаётся `SDR_SOAPY_RUNTIME` (папка с SoapySDR.dll и зависимостями). Не устанавливайте `QT_QPA_PLATFORM=offscreen` для пользовательского пакета: он поставляет `windows`, а offscreen используется только в SDK-тестах.

Для пакета без аппаратных модулей добавьте `-WithoutDeviceModules`. Для проверки фактического software RX используйте `smoke-windows.ps1 -ReceiveSynthetic`: native Windows GUI обрабатывает минимум 2.4 M IQ и обновляет спектр, затем завершается; это отдельная проверка от длительной/audio приёмки. SDK device-пример помещается в `examples/device`, без автозагрузки.

### Портативный пакет Linux

Используйте Qt 6.10.0 из закреплённых исходников, собранный на Ubuntu 22.04 с платформенными плагинами XCB и Wayland. Для установки Qt runtime и QML нужны `patchelf`, `libicu70` и `libjpeg-turbo8` из Ubuntu 22.04. При установке сохраняются фактические версии, SHA-256 и уведомления этих библиотек по [ADR-028](sdr/ADR-028-linux-portable-runtime.md). Укажите каталог Qt SDK и, для сборки аппаратных модулей, префикс SDK SoapySDR. Выберите новую папку для установки.

```sh
cmake -S . -B build/linux-portable -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DSDR_INSTALL_LINUX_PORTABLE=ON \
  '-DCMAKE_PREFIX_PATH=/opt/sdr-deps/qt-sdk;/opt/sdr-deps/installed/x64-linux-dynamic'
cmake --build build/linux-portable --parallel 4
ctest --test-dir build/linux-portable --output-on-failure
cmake --install build/linux-portable --prefix "$PWD/dist/sdr-next-0.1-preview-linux-x86_64"
# Перед tar соберите уведомления Qt по инструкции в docs/sdr/QT_LINUX_SOURCE_PROVENANCE.md.
tar -C dist/sdr-next-0.1-preview-linux-x86_64 -czf dist/sdr-next-0.1-preview-linux-x86_64.tar.gz .
```

Распакуйте архив в новую папку. Запустите `bin/sdr_app` из распакованного дерева. Для быстрой проверки окна и синтетического IQ запустите `bin/sdr_app --smoke-rx` без путей Qt SDK в окружении. `bin/portable.txt` включает сохранение настроек в `bin/sdr-settings.json`. Модули устройств находятся в `bin/devices`, примеры SDK в `examples`. Для аппаратного RX установите SoapySDR ABI 0.8 и драйвер устройства в системе и проверьте USB-права. Перед распространением пакета проверьте его на утверждённых чистых системах и сверьте фактический состав с лицензиями.

Для запуска через X11 на Ubuntu 22.04 проверьте наличие системных пакетов `libxcb-cursor0` и `libxkbcommon-x11-0`. Они предоставляют `libxcb-cursor.so.0` и `libxkbcommon-x11.so.0`, которые загружает Qt XCB. При сборке самого Qt нужны также `libxcb-cursor-dev`, `libxkbcommon-x11-dev` и заголовки XCB. Если пакеты распакованы вручную в локальный sysroot, распакуйте вместе с `-dev` пакетом соответствующий runtime: без него ссылка `libxkbcommon-x11.so` в sysroot не разрешается при линковке. На минимальных системах дополнительно требуются системные EGL/OpenGL, fontconfig, HarfBuzz, PCRE2, XCB, Wayland и PulseAudio. Для проверки зависимостей запустите `ldd bin/sdr_app` и `ldd` для платформенных плагинов в `plugins/platforms/`. ICU и JPEG из этого архива загружаются из его `lib/`.

На минимальной установке Ubuntu/Debian базовые графические и аудиобиблиотеки можно поставить так:

```sh
sudo apt install libgl1 libegl1 libopengl0 libfontconfig1 libharfbuzz0b \
  libpcre2-16-0 libpulse0 libwayland-client0 libwayland-cursor0 libwayland-egl1 \
  libx11-xcb1 libxkbcommon-x11-0 libxcb-cursor0 libxcb-icccm4 libxcb-image0 \
  libxcb-keysyms1 libxcb-render-util0 libxcb-shape0
```

В графическом сеансе оставьте `QT_QPA_PLATFORM` незаданной, чтобы Qt выбрал backend среды. При диагностике запустите отдельно `QT_QPA_PLATFORM=xcb bin/sdr_app --smoke-rx` в X11 и `QT_QPA_PLATFORM=wayland bin/sdr_app --smoke-rx` в Wayland. Для этих запусков нужен доступный пользовательский звуковой сервер PulseAudio или совместимый PulseAudio-интерфейс PipeWire.

Для HackRF установите системные пакеты `libsoapysdr0.8`, `soapysdr-tools`, `soapysdr-module-hackrf` и `hackrf`, если они доступны в репозитории дистрибутива. Подключите устройство заново после установки правил udev и проверьте `hackrf_info` и `SoapySDRUtil --find="driver=hackrf"` из обычного пользовательского сеанса. При отказе проверьте правило для подключённого VID:PID и права на соответствующий узел `/dev/bus/usb`.

Для аудита сохраняйте SPDX из фактически использованного Qt SDK. Установка Linux-пакета копирует доступные файлы из `<Qt SDK>/sbom` в `licenses/qt-sbom`. Сверяйте пути из SPDX с составом итогового архива. Qt deployment может изменить RUNPATH, поэтому контрольные суммы архивируемых файлов вычисляйте после установки. Уведомления в `licenses/linux-qt` относятся к статическим входам XCB в эталонной сборке на Ubuntu 22.04.

Независимая сборка нового provider без Qt и Soapy: `cmake -S plugins/device-example -B build/device-sdk-independent -G Ninja -DCMAKE_BUILD_TYPE=Release`, затем `cmake --build build/device-sdk-independent`. Установите полученные manifest и библиотеку в applicationDir/devices и обновите список при остановленном RX. Подробный контракт — [Device Provider API](sdr/DEVICE_PLUGIN_API.md).

## Linux GUI в контейнере

```sh
docker build -t sdr-app-qt:6.10.0 -f ci/Dockerfile.qt .
docker run --rm --network none --cap-drop=DAC_OVERRIDE --cap-drop=DAC_READ_SEARCH -v "${PWD}:/src:ro" sdr-app-qt:6.10.0 sh ci/test-desktop-linux.sh /tmp/sdr-ci-build
```

PowerShell bind mount: `-v "${PWD}:/src:ro"`. Build-каталог `/tmp/sdr-ci-build` находится внутри контейнера; исходный checkout не изменяется и его владелец не влияет на запись результатов. Отключение двух DAC capabilities обязательно для достоверной проверки Unix permission denied внутри root-контейнера; обычные права доступа к build-каталогу сохраняются. Общий QML-прогон не открывает аудиоустройств, отдельный opt-in использует только изолированный PulseAudio null sink `SDR_CI_Output`. Для этого прогона вспомогательный поток нулей удерживает часы null sink в рабочем режиме; скрипт ждет подтвержденной задержки sink до 20 мс и удаляет поток при завершении. Это предусловие виртуального стенда, не изменение буферов или критерия приложения. Без него idle null sink резервирует до двух секунд и дает нерепрезентативную задержку после переоткрытия Qt-выхода. Контейнер Ubuntu 24.04 проверяет сборку, программные сценарии, запуск под виртуальным X11 и подачу звука в виртуальный PulseAudio sink. Он не подтверждает физические USB, Wayland, iGPU или слышимость звука. Для портативной Linux-поставки на Ubuntu 22.04 нужен отдельно проверенный Qt и runtime по ADR-013.

## Контрольные данные и измерения

```sh
build/core/bin/sdr_bench --rate 2400000 --seconds 1 --mode WFM --write-iq build/tone.cf32
build/desktop/bin/sdr_bench --module build/desktop/bin/devices/sdr_device_hackrf.dll --rate 2400000 --seconds 10 --mode WFM
```

Первый вызов создаёт контрольный IQ 1 kHz и metadata; генерация определена формулами в `core/src/source.cpp`, чужие IQ-наборы не включаются. Второй использует реальный HackRF. Для 10/20 MSPS повторите с соответствующим rate; сохраняйте stdout/stderr вместе с описанием среды. Измеряемый throughput включает генерацию или ожидание hardware; это не CPU-only benchmark DSP и не прохождение критериев GUI/audio/burn-in.

В Linux имя библиотеки — `sdr_device_hackrf.so`. Без `--device` выбирается первый экземпляр явно указанного модуля; `--device <raw-key>` выбирает конкретный. Прежний самостоятельный аргумент `--device soapy:...` заменён `--module`; сохранённые GUI ID мигрируют отдельно, только при однозначном совпадении.

Максимальная длительность headless прогона — 28800 секунд. Если он выполняется без GUI/аудиоустройства, его результат не заменяет согласованный восьмичасовой end-to-end тест.

## Фиксированное получение зависимостей (G0, задача 1.4)

Машиночитаемые pins: `dependencies.lock.json` и `vcpkg.json`. `vcpkg-configuration.json` подключает локальный port SoapySDR 0.8.1#1: он исправляет Linux-путь CMake package, сохраняя архив upstream 0.8.1. Скрипт требует Python 3.10+, Git и сеть. Для `--hardware` дополнительно нужны C++ toolchain, CMake, Ninja и системные build prerequisites. Кеши и SDK размещаются **вне** checkout, в постоянной папке (не `/tmp` для WSL). Скрипт не устанавливает компилятор, драйверы устройств и готовый Qt SDK.

Windows x86-64, Developer PowerShell for VS 2026:

```powershell
python scripts/fetch-dependencies.py --root $HOME/sdr-deps --qt-source --hardware
./scripts/build.ps1 -QtRoot $env:QT_ROOT -SoapySdkPrefix $HOME/sdr-deps/installed/x64-windows -BuildDirectory build/pinned-windows
```

`QtRoot` — уже собранный SDK ровно Qt 6.10.0 (официальный msvc2022_64 либо сборка из полученных исходников). Если CMake/Ninja установлены отдельно, добавьте их в PATH. Bootstrap и `build.ps1` выбирают MSVC 2026 через `vswhere`. Директория dependency root должна быть выделенной: скрипт не удаляет чужие данные и отклоняет изменённый checkout.

Ubuntu 22.04/GCC 11 (системные prerequisites устанавливаются администратором):

```sh
sudo apt-get update
sudo apt-get install build-essential cmake ninja-build git python3 curl zip unzip tar pkg-config
env PATH=/usr/local/bin:/usr/bin:/bin python3 scripts/fetch-dependencies.py --root /opt/sdr-deps --qt-source --hardware
```

Выберите доступную для записи внешнюю папку вместо `/opt/sdr-deps`, если нет прав. Команда задаёт PATH только для своего процесса: в WSL это исключает медленный поиск Linux-программ среди унаследованных Windows-каталогов и случайный выбор Windows-инструментов. Глобальные настройки WSL не меняются. При нестандартной установке добавьте каталоги ваших Linux-инструментов в этот PATH. Linux-профиль — `x64-linux-dynamic`, поскольку port SoapySDR не поддерживает статическую сборку. После получения SDK Soapy находится в `installed/<triplet>/include`; runtime — отдельно в `bin` (Windows) или `lib` (Linux). Приложение динамически загружает SoapySDR из provider; драйверы SoapyHackRF/RTLSDR/Airspy нужно устанавливать отдельно, этот bootstrap их не получает и не подменяет действующее окружение RX.

### Qt 6.10.0 из исходников

`--qt-source` получает superproject и пять модулей ровно по commit/gitlinks из lock. Это **исходники**, не установленный Qt. Сборочные и графические prerequisites зависят от ОС; их отсутствие должно быть устранено до configure Qt. На Ubuntu потребуются, в частности, dev-пакеты OpenGL/EGL/X11/XCB/xkbcommon/fontconfig и аудио backend. Wayland и другие дополнительные backend требуют своих dev-пакетов и отдельной квалификации. Наличие source tree не означает прохождения этих проверок.

Пример out-of-source сборки (в Developer PowerShell MSVC либо Linux shell; замените пути):

```sh
cmake -S /opt/sdr-deps/qt-source -B /opt/sdr-deps/qt-build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/sdr-deps/qt-sdk -DBUILD_SHARED_LIBS=ON -DQT_BUILD_EXAMPLES=OFF -DQT_BUILD_TESTS=OFF -DQT_FEATURE_ffmpeg=OFF
cmake --build /opt/sdr-deps/qt-build --parallel 2
cmake --install /opt/sdr-deps/qt-build
cmake -S . -B build/pinned-linux -G Ninja -DCMAKE_BUILD_TYPE=Release '-DCMAKE_PREFIX_PATH=/opt/sdr-deps/qt-sdk;/opt/sdr-deps/installed/x64-linux-dynamic'
cmake --build build/pinned-linux --parallel 2
ctest --test-dir build/pinned-linux --output-on-failure
```

Для общей Linux-поставки Qt собирается на Ubuntu 22.04 по ADR-013. Текущий CI-контейнер Ubuntu 24.04 с готовым Qt 6.10.0 остаётся дополнительной средой тестов; он не заменяет эту portable-сборку. В контейнере SoapySDR теперь получается через тот же manifest/baseline, без `libsoapysdr-dev` из apt.

Обновление pins выполняется отдельным изменением с проверкой состава зависимостей; совпадение версии API 0.8 не разрешает автоматически обновлять runtime или аппаратные драйверы.

### Проверка полученного SDK

Независимый consumer в `tests/dependency-sdk` проверяет не только заголовки, но и импортированный CMake target, линковку, загрузку библиотеки, release 0.8.1 и ABI 0.8:

```sh
cmake -S tests/dependency-sdk -B build/dependency-sdk -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH=/opt/sdr-deps/installed/x64-linux-dynamic
cmake --build build/dependency-sdk
ctest --test-dir build/dependency-sdk --output-on-failure
```

На Windows выполните команды в Developer PowerShell, замените prefix на `installed/x64-windows` и добавьте его `bin` в PATH для загрузки DLL тестом. Upstream добавляет build-info к версии библиотеки, поэтому consumer использует `find_package(SoapySDR 0.8.1 CONFIG REQUIRED)` и отдельно проверяет release/ABI через C API, вместо несовместимого с суффиксом `EXACT 0.8.1`.

## Замедленный GUI

Обычный `ctest -R '^qml$'` включает `test_slow_gui_preserves_rx_and_fresh_fft`: тестовый слот блокирует GUI на 600 мс и измеряет прямые Engine snapshots до возврата к GUI timers. Проверяются IQ/FFT progress и возобновленная отрисовка. QAudioSink отключен; opt-in audio этот отдельный сценарий пропускает.

## Проверка длительных прогонов Windows

Для scripts/run-endurance-windows.ps1 задайте -QtRoot и -SoapyRuntime (каталог с SoapySDR.dll) либо переменные QT_ROOT и SDR_SOAPY_RUNTIME. Укажите -BuildDirectory и -AudioOutput явно.

Для запуска в Windows требуется Python 3 в PATH. Код процесса сохраняется в `process.json`, оценка измеренных показателей — в `quality.json`. Повторная проверка не изменяет файлы прогона.

```powershell
python scripts/review-endurance.py build/endurance/<run>
```

Код 0 означает выполнение проверенных условий, 1 — нарушение, 2 — недостаточные данные. Только восьмичасовой профиль проверяет CPU, RAM и FPS. Задержку ввода, физическую задержку звука и целостность WAV проверяют отдельно.

## Оконная проверка Linux

В графической сессии с доступными X11 и Wayland соберите `sdr_ui_tests` и настройте пути к библиотекам Qt этой сборки. Из корня проекта выполните следующую команду, подставив путь к тесту и новый каталог журналов.

```bash
python3 scripts/check-linux-renderers.py build/linux/bin/sdr_ui_tests build/linux-render-check
```

Сценарий открывает тестовые окна и использует синтетический источник без звука. Для каждого сочетания XCB/Wayland и Software/OpenGL проверяются платформа Qt, режим отрисовки, итоговый DPR 1,5, смена оформления при RX и семь пауз GUI от 100 мс до 5 с. Используйте экран с исходным масштабом 100%, поскольку Qt умножает его на заданный коэффициент. При несовпадении DPR, пропуске сценария, ошибке или тайм-ауте код возврата ненулевой. Журнал каждого режима сохраняется отдельно. Для OpenGL запись `RENDERER` показывает фактический адаптер. Результаты WSLg учитывайте отдельно от нативного Linux.
