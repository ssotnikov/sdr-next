pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "IqMath.js" as MathIQ
import "IqFormat.js" as FormatIQ
import "SpectrumLab.js" as Lab

Popup {
    id: panel
    objectName: "iqPanel"
    required property var host
    required property var backend
    required property bool disabled
    property var file: null
    property url path
    property var info: ({
            center: 14192000,
            rate: 192000,
            count: 4096,
            stride: 8,
            offset: 0,
            gaps: [],
            type: "cf32_le"
        })
    property var iqValues: []
    property double first: 0
    property string error: ""
    property string message: ""
    readonly property int tab: tabs.currentIndex
    readonly property var result: iqValues.length ? MathIQ.analyze(iqValues, info.rate, info.center, Lab.iqPower) : null
    readonly property int shown: Math.max(2, Math.floor(iqValues.length / 2 / zoom.value))
    readonly property real gain: amplitude.value
    readonly property bool heat: heatBox.checked
    readonly property var density: heat && iqValues.length >= 256 ? MathIQ.density(iqValues, Lab.iqPower) : null
    readonly property var part: selection()
    function t(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function explain(code) {
        const labels = {
            input: t("Недопустимые данные", "Invalid data"),
            unsupported: t("Неподдерживаемая структура IQ", "Unsupported IQ layout"),
            header: t("Нужен двухканальный WAV PCM16 или Float32", "Expected stereo PCM16 or Float32 WAV"),
            size: t("Размер не соответствует формату или запись не завершена", "Size mismatch or incomplete recording"),
            metadata: t("Проверьте файл метаданных", "Check metadata file"),
            path: t("Проверьте путь. Для экспорта нужен новый файл", "Check path. Export requires a new file"),
            gap: t("Внутри интервала есть разрыв", "Selection contains a gap"),
            bounds: t("Проверьте границы времени и частоты", "Check sample and frequency bounds"),
            limit: t("Максимум 32 МиБ на экспорт", "32 MiB export limit"),
            read: t("Ошибка чтения или файл изменился", "Read failed or file changed"),
            write: t("Не удалось сохранить файл", "Write failed"),
            window: t("Для анализа нужно минимум 16 отсчетов", "Analysis requires at least 16 samples")
        };
        return labels[code] || labels.input;
    }
    function selection() {
        try {
            const values = [start.text, count.text, low.text, high.text];
            if (values.some(v => !v.trim()))
                throw new Error("bounds");
            return FormatIQ.selection(info, ...values.map(v => Number(v.replace(",", "."))));
        } catch (e) {
            return {
                error: e.message
            };
        }
    }
    function band(a, b) {
        return info.center + (Math.min(a, b) - .5) * info.rate;
    }
    function pickBand(a, b) {
        low.text = String(band(a, b));
        high.text = String(info.center + (Math.max(a, b) - .5) * info.rate);
        error = "";
        message = "";
    }
    function configure() {
        start.text = "0";
        count.text = String(Math.min(info.count, 4096, ...info.gaps.filter(v => v > 0).slice(0, 1)));
        pickBand(0, 1);
        first = 0;
        graph.a = 0;
        graph.b = 1;
        zoom.value = 1;
        amplitude.value = 1;
    }
    function demo(index) {
        iqValues = [];
        file = null;
        generator.currentIndex = index;
        info = {
            center: 14192000,
            rate: 192000,
            count: 4096,
            stride: 8,
            offset: 0,
            gaps: [],
            type: "cf32_le"
        };
        configure();
        iqValues = MathIQ.demo(index);
    }
    function inspect(url) {
        if (disabled)
            return;
        message = "";
        try {
            const candidate = backend.inspectIq(url);
            if (candidate.error)
                throw new Error(candidate.error);
            const parsed = FormatIQ.inspect(candidate);
            iqValues = [];
            file = candidate;
            path = url;
            info = parsed;
            generator.currentIndex = -1;
            configure();
            loadWindow();
        } catch (e) {
            error = e.message;
        }
    }
    function loadWindow() {
        error = "";
        message = "";
        try {
            if (disabled || part.error)
                throw new Error(part.error || "input");
            const n = Math.min(4096, part.count);
            if (n < 16)
                throw new Error("window");
            let bytes;
            if (file) {
                bytes = backend.iqWindow(path, file.token, part.offset, n * info.stride);
                if (bytes.byteLength !== n * info.stride)
                    throw new Error("read");
            }
            const samples = file ? FormatIQ.samples(bytes, info.type) : MathIQ.demo(generator.currentIndex).slice(part.first * 2, (part.first + n) * 2);
            first = part.first;
            iqValues = samples;
            message = t("Загружено отсчетов ", "Loaded samples ") + n;
        } catch (e) {
            error = e.message;
        }
    }
    function save(kind) {
        if (disabled)
            return;
        message = "";
        error = "";
        output.kind = kind;
        output.textData = "";
        if (kind === "iq" || kind === "job") {
            if (!file || part.error)
                return;
            if (kind === "iq" && part.bytes > 33554432) {
                error = "limit";
                return;
            }
            output.textData = JSON.stringify(kind === "iq" ? FormatIQ.metadata(info, part) : {
                version: 1,
                source: file.name,
                token: file.token,
                datatype: info.type,
                rate: info.rate,
                center: info.center,
                selection: part
            });
        } else {
            const report = MathIQ.report(file ? file.name : generator.currentText, info, first, result);
            output.textData = kind === "csv" ? MathIQ.csv(report) : JSON.stringify(report);
        }
        output.open();
    }
    function summary() {
        const r = result;
        if (!r)
            return "—";
        return "RMS " + r.rms.toFixed(4) + " · " + t("Пик ", "Peak ") + r.peak.toFixed(4) + " · P " + r.power.toFixed(5) + " · " + (r.db === null ? "—" : r.db.toFixed(2)) + " dBFS · BW 99% " + (r.width === null ? "—" : r.width.toFixed(2)) + " Hz · FFT " + r.n;
    }
    parent: Overlay.overlay
    width: Math.min(940, host.width - 32)
    height: Math.min(680, host.height - 32)
    x: (host.width - width) / 2
    y: (host.height - height) / 2
    focus: true
    modal: true
    closePolicy: Popup.CloseOnEscape
    onAboutToShow: if (!iqValues.length && !file && !disabled)
        demo(0)
    FileDialog {
        id: input
        nameFilters: ["IQ (*.cf32 *.sigmf-meta *.sigmf-data *.wav *.WAV)"]
        fileMode: FileDialog.OpenFile
        onAccepted: panel.inspect(selectedFile)
    }
    FileDialog {
        id: output
        property string kind: "json"
        property string textData: ""
        fileMode: FileDialog.SaveFile
        defaultSuffix: kind === "iq" ? "sigmf-data" : kind === "csv" ? "csv" : "json"
        nameFilters: [defaultSuffix.toUpperCase() + " (*." + defaultSuffix + ")"]
        onAccepted: {
            if (panel.disabled)
                return;
            panel.error = kind === "iq" ? panel.backend.exportIq(panel.path, panel.file.token, panel.part.offset, panel.part.bytes, selectedFile, textData) : panel.backend.writeActivity(selectedFile, textData, kind === "csv");
            if (!panel.error)
                panel.message = panel.t("Сохранено", "Saved");
        }
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                Layout.fillWidth: true
                font.bold: true
                font.pixelSize: 20
                text: panel.t("Лаборатория IQ", "IQ laboratory")
            }
            ToolButton {
                text: "×"
                onClicked: panel.close()
                Accessible.name: panel.t("Закрыть", "Close")
            }
        }
        RowLayout {
            ComboBox {
                id: generator
                objectName: "iqGenerator"
                Layout.preferredWidth: 145
                model: panel.t(["Тон", "QPSK", "Два тона"], ["Tone", "QPSK", "Two tones"])
                displayText: panel.file ? panel.t("Файл", "File") : currentText
                onActivated: panel.demo(currentIndex)
            }
            Button {
                text: panel.t("Открыть IQ…", "Open IQ…")
                onClicked: input.open()
            }
            Label {
                Layout.fillWidth: true
                elide: Text.ElideMiddle
                textFormat: Text.PlainText
                text: (panel.file ? panel.file.name : panel.t("Демо", "Demo")) + " · " + panel.info.type + " · " + panel.info.rate + " S/s · " + panel.info.center + " Hz · " + panel.info.count + " · " + (panel.info.count / panel.info.rate).toFixed(5) + " s"
            }
        }
        TabBar {
            id: tabs
            objectName: "iqTabs"
            Layout.fillWidth: true
            TabButton {
                text: panel.t("Осциллограф", "Scope")
            }
            TabButton {
                text: panel.t("Созвездие", "Constellation")
            }
            TabButton {
                text: panel.t("Спектр", "Spectrum")
            }
            TabButton {
                text: panel.t("Фрагмент IQ", "IQ clip")
            }
        }
        IqGraph {
            id: graph
            ownerPanel: panel
            Layout.fillHeight: true
            Layout.fillWidth: true
            Layout.minimumHeight: 92
        }
        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            font.bold: true
            text: panel.summary()
        }
        Label {
            Layout.fillWidth: true
            text: graph.cursors() + " · " + panel.t("Окно с ", "Window from ") + panel.first + " · N " + panel.iqValues.length / 2
        }
        RowLayout {
            visible: panel.tab < 3
            Label {
                text: panel.t("Время", "Time")
            }
            Slider {
                id: zoom
                from: 1
                to: 32
                value: 1
                stepSize: 1
                enabled: panel.tab < 2
                Layout.fillWidth: true
            }
            Label {
                text: panel.t("Амплитуда", "Gain")
            }
            Slider {
                id: amplitude
                from: .25
                to: 5
                value: 1
                enabled: panel.tab < 2
                Layout.fillWidth: true
            }
            CheckBox {
                id: heatBox
                text: panel.t("Плотность", "Density")
                enabled: panel.tab === 2 && panel.iqValues.length >= 256
            }
            Button {
                text: "CSV"
                enabled: !!panel.result
                onClicked: panel.save("csv")
            }
            Button {
                text: "JSON"
                enabled: !!panel.result
                onClicked: panel.save("json")
            }
        }
        Label {
            visible: panel.tab < 3
            text: panel.tab === 2 ? panel.t("Плотность по окнам FFT · шкала −160…0 dBFS", "Density across FFT windows · −160…0 dBFS") : panel.t("I — бирюзовый · Q — желтый · перетащите курсоры", "I in teal · Q in yellow · drag cursors")
        }
        GridLayout {
            columns: 4
            visible: panel.tab === 3
            Label {
                text: panel.t("Первый отсчет", "First sample")
            }
            Label {
                text: panel.t("Количество", "Count")
            }
            Label {
                text: panel.t("От, Гц", "From, Hz")
            }
            Label {
                text: panel.t("До, Гц", "To, Hz")
            }
            TextField {
                id: start
                Layout.fillWidth: true
                objectName: "iqFirst"
            }
            TextField {
                id: count
                Layout.fillWidth: true
                objectName: "iqCount"
            }
            TextField {
                id: low
                Layout.fillWidth: true
            }
            TextField {
                id: high
                Layout.fillWidth: true
            }
        }
        RowLayout {
            visible: panel.tab === 3
            Button {
                text: panel.t("Загрузить окно", "Load window")
                enabled: !panel.part.error
                onClicked: panel.loadWindow()
            }
            Button {
                text: panel.t("Экспорт IQ", "Export IQ")
                enabled: !!panel.file && !panel.part.error
                onClicked: panel.save("iq")
            }
            Button {
                text: panel.t("Задание декодеру", "Decoder job")
                enabled: !!panel.file && !panel.part.error
                onClicked: panel.save("job")
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: panel.part.error ? panel.explain(panel.part.error) : panel.part.bytes + " B · " + panel.part.seconds.toFixed(6) + " s"
            }
        }
        Label {
            visible: panel.tab === 3
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: panel.t("Анализ до 4096 отсчетов. Экспорт исходных I/Q с аннотацией полосы. Для WAV частоты относительно нуля.", "Analyze up to 4096 samples. Original I/Q with band annotation. WAV frequencies are relative to zero.")
        }
        Label {
            visible: text.length > 0
            text: panel.error ? panel.explain(panel.error) : panel.message
        }
    }
}
