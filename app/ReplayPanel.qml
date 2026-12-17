pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import "Replay.js" as Replay
import "SpectrumLab.js" as Lab

Popup {
    id: panel
    objectName: "replayPanel"
    required property var host
    required property var backend
    required property bool disabled
    required property double sampleRate
    property var live: []
    property var pinned: null
    property var refs: []
    property var audio: []
    property string audioName: ""
    property url audioUrl
    property string error: ""
    property string message: ""
    property real cursor: .5
    property int position: 0
    property var area: null
    readonly property int tab: tabs.currentIndex
    readonly property bool paused: pinned !== null
    readonly property var rows: paused ? pinned : live
    readonly property int index: paused ? Math.min(rows.length - 1, position) : rows.length - 1
    readonly property var frame: rows[index] || null
    readonly property var reference: refs[refBox.currentIndex] || null
    readonly property int bin: Math.round(cursor * (tab === 2 ? 1024 : 2047))
    readonly property double span: rows.length ? (rows[rows.length - 1].us - rows[0].us) / 1e6 : 0
    readonly property double rate: frame ? frame.rate : sampleRate
    readonly property bool incompatible: !!frame && refs.some(r => !Replay.same(frame, r))
    function t(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function explain(code) {
        const labels = {
            input: t("Неверный формат снимка", "Invalid snapshot"),
            grid: t("Несовместимые сетки FFT", "Incompatible FFT grids"),
            audio: t("Нужен WAV PCM16 моно 48 кГц и 2048 отсчетов от выбранной позиции", "Need a 48 kHz mono PCM16 WAV with 2048 samples at this position"),
            path: t("Для экспорта выберите новый локальный файл", "Choose a new local file for export"),
            write: t("Ошибка сохранения", "Save failed"),
            read: t("Ошибка чтения", "Read failed"),
            limit: t("До четырех эталонов", "Up to four references")
        };
        return labels[code] || code;
    }
    function receive(data, us, center, hz, source) {
        if (disabled || !visible)
            return;
        live = Replay.push(live, data, us, Date.now(), center, hz, source.slice(0, 128), depth.value);
    }
    function fraction(i) {
        if (!span || !rows[i])
            return 0;
        return (rows[rows.length - 1].us - rows[i].us) / (span * 1e6);
    }
    function atFraction(y) {
        return rows.length ? rows[rows.length - 1].us - y * span * 1e6 : 0;
    }
    function seek(us) {
        if (!rows.length)
            return;
        position = Replay.nearest(rows, us);
        if (!paused)
            pinned = live;
        area = null;
        message = "";
    }
    function resume() {
        area = null;
        pinned = null;
        message = "";
    }
    function selectArea(a, b, x, y) {
        if (!paused || !rows.length)
            return;
        position = Replay.nearest(rows, b);
        area = Replay.region(rows, rows[Replay.nearest(rows, a)].us, rows[position].us, x, y);
    }
    function pre() {
        if (!frame)
            return;
        seek(frame.us);
        area = Replay.region(rows, frame.us - before.value * 1e6, frame.us, 0, 1);
    }
    function memory() {
        try {
            return (Replay.budget(format.currentText, rate, depth.value) / 1048576).toFixed(1) + " MiB";
        } catch (e) {
            return "—";
        }
    }
    function readout() {
        if (tab === 2)
            return audio.length ? (bin * 48000 / 2048).toFixed(1) + " Hz · " + audio[bin].toFixed(1) + " dBFS · " + audioName : t("Выберите WAV", "Choose WAV");
        if (!frame)
            return t("Нет кадров. Откройте панель при работающем приеме.", "No frames. Open this panel while receiving.");
        let text = Number(frame.center + frame.rate * (bin / 2048 - .5)).toFixed(1) + " Hz · " + frame.data[bin].toFixed(1) + " dBFS · " + new Date(frame.utc).toISOString() + " · " + frame.source;
        if (tab === 1 && Replay.same(frame, reference))
            text += " · Δ " + (frame.data[bin] - reference.data[bin]).toFixed(1) + " dB";
        return text;
    }
    function add() {
        if (!frame || refs.length >= 4)
            return;
        refs = refs.concat([frame]);
        refBox.currentIndex = refs.length - 1;
        error = "";
    }
    function removeRef() {
        const i = refBox.currentIndex;
        refs = refs.filter((r, k) => k !== i);
        refBox.currentIndex = Math.min(i, refs.length - 1);
    }
    function loadJson(url) {
        if (disabled)
            return;
        try {
            const file = backend.readActivity(url);
            if (file.error)
                throw new Error("read");
            const list = Lab.imports(file.json, Replay.valid);
            if (refs.length + list.length > 4)
                throw new Error("limit");
            refs = refs.concat(list);
            refBox.currentIndex = refs.length - 1;
            if (!live.length && !paused) {
                position = 0;
                pinned = [list[0]];
            }
            error = "";
        } catch (e) {
            error = ["limit", "read"].includes(e.message) ? e.message : "input";
        }
    }
    function calculate() {
        if (disabled || !String(audioUrl))
            return;
        const seconds = Number(offset.text.replace(",", "."));
        audio = [];
        audioName = "";
        if (!offset.text.trim() || !Number.isFinite(seconds)) {
            error = "audio";
            return;
        }
        const result = backend.audioWindow(audioUrl, seconds);
        if (result.error) {
            error = "audio";
            return;
        }
        try {
            audio = Lab.spectrum(result.pcm);
            audioName = result.name + " · " + (result.sample / 48000).toFixed(3) + " s";
            error = "";
        } catch (e) {
            error = "audio";
        }
    }
    function openFile(kind) {
        if (disabled)
            return;
        error = "";
        message = "";
        if (kind === "wav" || kind === "open") {
            input.wav = kind === "wav";
            input.open();
            return;
        }
        output.kind = kind;
        output.textData = "";
        if (kind === "json")
            output.textData = JSON.stringify({
                version: 1,
                frames: refs
            });
        if (kind === "csv")
            output.textData = tab === 2 ? Lab.audioCsv(audio) : Lab.csv(frame, reference, Replay.same);
        output.open();
    }
    function savedImage(url, image) {
        if (disabled)
            return;
        error = backend.saveWaterfall(url, image);
        if (!error)
            message = t("Водопад сохранен", "Waterfall saved");
    }
    parent: Overlay.overlay
    width: Math.min(940, host.width - 30)
    height: Math.min(680, host.height - 30)
    x: (host.width - width) / 2
    y: (host.height - height) / 2
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    onClosed: {
        resume();
        live = [];
        error = "";
    }
    FileDialog {
        id: input
        property bool wav: false
        fileMode: FileDialog.OpenFile
        nameFilters: wav ? ["WAV (*.wav *.WAV)"] : ["JSON (*.json)"]
        onAccepted: {
            if (wav) {
                panel.audioUrl = selectedFile;
                offset.text = "0";
                panel.calculate();
            } else
                panel.loadJson(selectedFile);
        }
    }
    FileDialog {
        id: output
        property string kind: "csv"
        property string textData: ""
        fileMode: FileDialog.SaveFile
        defaultSuffix: kind
        nameFilters: [kind.toUpperCase() + " (*." + kind + ")"]
        onAccepted: {
            if (panel.disabled)
                return;
            if (kind === "png")
                graph.save(selectedFile);
            else {
                panel.error = panel.backend.writeActivity(selectedFile, textData, kind === "csv");
                if (!panel.error)
                    panel.message = panel.t("Экспорт завершен", "Export complete");
            }
        }
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                Layout.fillWidth: true
                font.bold: true
                font.pixelSize: 20
                text: panel.t("История и анализ", "History and analysis")
            }
            ToolButton {
                text: "×"
                Accessible.name: panel.t("Закрыть", "Close")
                onClicked: panel.close()
            }
        }
        TabBar {
            id: tabs
            objectName: "replayTabs"
            Layout.fillWidth: true
            onCurrentIndexChanged: {
                panel.error = "";
                panel.message = "";
            }
            TabButton {
                text: panel.t("История FFT", "FFT history")
            }
            TabButton {
                text: panel.t("Сравнение", "Compare")
            }
            TabButton {
                text: panel.t("Аудиоспектр", "Audio spectrum")
            }
        }
        ReplayGraph {
            id: graph
            ownerPanel: panel
            Layout.fillHeight: true
            Layout.fillWidth: true
            Layout.minimumHeight: 110
        }
        Label {
            Layout.fillWidth: true
            elide: Text.ElideMiddle
            textFormat: Text.PlainText
            text: panel.readout()
            font.bold: true
        }
        StackLayout {
            currentIndex: panel.tab
            Layout.fillHeight: false
            ColumnLayout {
                RowLayout {
                    Button {
                        enabled: !!panel.frame && !panel.paused
                        text: panel.t("Пауза", "Pause")
                        onClicked: panel.seek(panel.frame.us)
                    }
                    Slider {
                        objectName: "replaySeek"
                        Layout.fillWidth: true
                        from: 0
                        to: Math.max(0, panel.rows.length - 1)
                        stepSize: 1
                        value: Math.max(0, panel.index)
                        enabled: panel.rows.length > 1
                        onMoved: panel.seek(panel.rows[Math.round(value)].us)
                    }
                    Label {
                        text: (panel.frame ? ((panel.frame.us - panel.rows[panel.rows.length - 1].us) / 1e6).toFixed(1) : "—") + " / " + panel.span.toFixed(1) + " s"
                    }
                    Button {
                        enabled: panel.paused
                        text: panel.t("К эфиру", "Live")
                        onClicked: panel.resume()
                    }
                    Button {
                        text: "PNG"
                        enabled: !!panel.frame
                        onClicked: {
                            panel.seek(panel.frame.us);
                            panel.openFile("png");
                        }
                    }
                }
                RowLayout {
                    Label {
                        text: panel.t("Глубина, с", "Depth, s")
                    }
                    SpinBox {
                        id: depth
                        from: 1
                        to: 60
                        value: 30
                        editable: true
                        onValueModified: if (panel.live.length) {
                            const end = panel.live[panel.live.length - 1].us;
                            panel.live = panel.live.filter(r => end - r.us <= value * 1e6);
                        }
                    }
                    Label {
                        text: panel.t("До события, с", "Pre-event, s")
                    }
                    SpinBox {
                        id: before
                        from: 1
                        to: depth.value
                        value: 5
                        editable: true
                    }
                    Button {
                        text: panel.t("Выделить", "Select")
                        enabled: !!panel.frame
                        onClicked: panel.pre()
                    }
                    ComboBox {
                        id: format
                        model: ["CF32", "SC16", "PCM16"]
                    }
                    Label {
                        text: panel.memory()
                    }
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: panel.area ? (panel.area.complete ? "" : panel.t("Неполный интервал · ", "Partial interval · ")) + panel.area.hz.toFixed(1) + " Hz · BW " + panel.area.width.toFixed(1) + " Hz · " + panel.area.seconds.toFixed(2) + " s · " + panel.area.peak.toFixed(1) + " dBFS" : panel.t("Выделите участок водопада мышью. Объем расчетный. Пауза относится только к просмотру FFT.", "Drag on the waterfall. Size is estimated. Pause affects FFT viewing only.")
                }
            }
            ColumnLayout {
                RowLayout {
                    Button {
                        text: panel.t("+ Эталон", "+ Reference")
                        enabled: !!panel.frame && panel.refs.length < 4
                        onClicked: panel.add()
                    }
                    ComboBox {
                        id: refBox
                        Layout.fillWidth: true
                        model: panel.refs.map((r, i) => (i + 1) + " · " + r.source + " · " + new Date(r.utc).toISOString())
                    }
                    Button {
                        text: panel.t("Удалить", "Remove")
                        enabled: !!panel.reference
                        onClicked: panel.removeRef()
                    }
                    Button {
                        text: panel.t("Открыть JSON", "Open JSON")
                        onClicked: panel.openFile("open")
                    }
                    Button {
                        text: "JSON"
                        enabled: !!panel.refs.length
                        onClicked: panel.openFile("json")
                    }
                    Button {
                        text: "CSV"
                        enabled: !!panel.frame && (!panel.reference || Replay.same(panel.frame, panel.reference))
                        onClicked: panel.openFile("csv")
                    }
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: (panel.incompatible ? panel.t("Несовместимые эталоны скрыты. ", "Incompatible references hidden. ") : "") + panel.t("Сверху вниз · спектры, разность с выбранным эталоном (±60 дБ), уровень во времени (−160…0 dBFS)", "Top to bottom · traces, difference vs selected reference (±60 dB), level over time (−160…0 dBFS)")
                }
            }
            ColumnLayout {
                RowLayout {
                    Button {
                        text: panel.t("Открыть WAV", "Open WAV")
                        onClicked: panel.openFile("wav")
                    }
                    Label {
                        text: panel.t("Позиция, с", "Position, s")
                    }
                    TextField {
                        id: offset
                        text: "0"
                        Layout.preferredWidth: 108
                        onTextEdited: panel.audio = []
                        onAccepted: panel.calculate()
                    }
                    Button {
                        text: panel.t("Рассчитать", "Calculate")
                        enabled: !!String(panel.audioUrl)
                        onClicked: panel.calculate()
                    }
                    Button {
                        text: "CSV"
                        enabled: !!panel.audio.length
                        onClicked: panel.openFile("csv")
                    }
                }
                Label {
                    text: panel.t("PCM16 · моно · 48 кГц · окно Ханна · 2048 отсчетов · 0–24 кГц", "PCM16 · mono · 48 kHz · Hann · 2048 samples · 0–24 kHz")
                }
            }
        }
        Label {
            Layout.fillWidth: true
            text: panel.error ? panel.explain(panel.error) : panel.message
            visible: text.length > 0
        }
    }
}
