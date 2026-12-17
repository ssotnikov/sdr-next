# Исходники Qt для SDR Next 0.1 Windows Preview

Локальный архив `sdr-next-0.1-preview-20261111-win64-qt-6.10.0-source.tar.gz` относится к Qt DLL из `sdr-next-0.1-preview-20261111-win64-system-icu`. Он содержит Qt superproject, четыре модуля, из которых происходят DLL (`qtbase`, `qtdeclarative`, `qtmultimedia`, `qtsvg`), и `qtshadertools`. Ревизии закреплены в `dependencies.lock.json` в корне архива. Ревизия Qt Multimedia дополнительно сверена с файлом `.tag` из официального архива Qt. [Архивы исходников Qt 6.10.0](https://download.qt.io/archive/qt/6.10/6.10.0/submodules/)

В `sdk-spdx/` сохранены исходные SPDX четырёх модулей из Windows Qt SDK. Таблица `binary-to-source-spdx.tsv` связывает файлы preview с их путями в SDK, идентификаторами бинарного SPDX, SHA-256 подписанного файла и SHA-1 до подписания. Файл `source-verification.txt` содержит итоги проверки исходного SPDX. Для файлов с переводом строки CRLF Windows SDK совпадение проверялось после преобразования окончаний строк в памяти.

Архив сохраняет исходники Qt. Для сборки на Windows нужны MSVC x64, Windows SDK, CMake и Ninja. Проверена пересборка и замена QtSvg из этого архива. Сборки других модулей Windows Qt и их совместимость требуют отдельных проверок. Источники и уведомления Mesa/LLVM для `opengl32sw.dll` и условия Microsoft Redist проверяются отдельно. [Развёртывание Qt на Windows](https://doc.qt.io/qt-6.10/windows-deployment.html)

## Проверка замены Qt6Svg.dll

В Developer PowerShell Visual Studio 2026 x64 укажите установленный Qt 6.10.0, распакованный каталог `qt-source` и новые каталоги сборки и установки. Установите CMake и Ninja или добавьте их каталоги в PATH.

```powershell
& "$qtSdk/bin/qt-cmake.bat" -S "$qtSource/qtsvg" -B $qtSvgBuild -G Ninja `
    -DCMAKE_BUILD_TYPE=Release "-DCMAKE_INSTALL_PREFIX=$qtSvgInstall" `
    -DQT_BUILD_TESTS=OFF -DQT_BUILD_EXAMPLES=OFF
cmake --build $qtSvgBuild --parallel 4
cmake --install $qtSvgBuild
```

В отдельной копии распакованного кандидата замените `Qt6Svg.dll` файлом из `$qtSvgInstall/bin/` и запустите `scripts/smoke-windows.ps1 -PackageDirectory $candidateCopy -ReceiveSynthetic` из исходников SDR Next. В проверке Windows 11/MSVC 19.51 перестроенная DLL отличалась от поставляемой по SHA-256. Системный PATH, синтетический RX и обновление спектра прошли. Отдельная проверка `QImageReader` с поставляемым SVG-плагином и перестроенной DLL декодировала SVG в ожидаемые пиксели. Журналы в `build/release-7-qt-windows/`. Результат относится к QtSvg на проверенном кандидате.

## Уведомления для Windows-пакета

Передай упаковщику папку `qt-source` из проверенного архива и `NOTICE.txt` Apache Tika из [закреплённой ревизии](https://github.com/apache/tika/blob/dbcbb368e0a913e1a74cca61347fd6ce24bc6d7e/NOTICE.txt). Нужен Python 3.9 или новее в `PATH`. Выбери новую папку для пакета.

```powershell
.\scripts\package-windows.ps1 -QtRoot $qtSdk -BuildDirectory $buildDir -OutputDirectory $previewDir `
    -QtNoticeSource $verifiedQtSource -TikaNotice $tikaNotice
```

Упаковщик сопоставляет установленные DLL с бинарным SPDX Windows Qt SDK, сверяет SHA-1 с учётом подписания PE и собирает уведомления по достижимым `DEPENDS_ON`. Результат в `licenses/qt-attributions/` попадает в SHA-256 манифест пакета. Индекс включает условные зависимости из графа Qt SDK. Включение записи в индекс само по себе не подтверждает, что код компонента присутствует в DLL. [Атрибуции стороннего кода Qt](https://doc.qt.io/qt-6.10/licenses-used-in-qt.html)
