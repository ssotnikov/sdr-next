pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "RadioDecode.js" as Decode

Popup {
    id: panel
    objectName: "decoderPanel"
    required property var host
    required property var backend
    required property bool disabled
    property url sourceUrl
    property var result: ({
            text: "",
            rows: []
        })
    property var frame: null
    property var job: null
    property string filename: ""
    property var images: []
    property bool ready: false
    property string message: ""
    readonly property bool gallery: tabs.currentIndex === 2
    readonly property bool cw: tabs.currentIndex === 0
    readonly property var displayed: gallery ? images[picker.currentIndex] : frame
    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(host.width - 32, 910)
    height: Math.min(host.height - 30, 690)
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    function t(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function clearResults() {
        job = null;
        result = {
            text: "",
            rows: []
        };
        frame = null;
        message = "";
    }
    function load() {
        if (disabled || ready)
            return;
        try {
            const file = backend.readCollection("sstv");
            if (file.error)
                throw Error("read");
            images = file.missing ? [] : Decode.gallery(JSON.parse(file.json));
            ready = true;
        } catch (e) {
            ready = false;
        }
    }
    onAboutToShow: load()
    onClosed: job = null
    function persist(rows) {
        if (!ready || disabled)
            return;
        const error = backend.writeCollection("sstv", JSON.stringify({
            version: 1,
            rows: rows
        }));
        if (error) {
            message = t("Ошибка записи", "Write failed");
            return;
        }
        images = rows;
        picker.currentIndex = rows.length ? 0 : -1;
        message = t("Галерея обновлена", "Gallery updated");
    }
    function addFrame() {
        if (!frame)
            return;
        try {
            persist(Decode.insert(images, frame));
        } catch (e) {
            message = e.message === "duplicate" ? t("Кадр уже сохранен", "Already saved") : t("Галерея заполнена (12 кадров)", "Gallery full (12 images)");
        }
    }
    function decode() {
        if (disabled || gallery || job)
            return;
        const offset = Number(start.text.trim().replace(",", "."));
        if (!start.text.trim() || !Number.isFinite(offset) || offset < 0) {
            message = t("Проверьте начало записи", "Check start time");
            return;
        }
        message = "";
        if (cw)
            result = {
                text: "",
                rows: []
            };
        else
            frame = null;
        try {
            const file = backend.decoderAudio(sourceUrl, offset);
            if (file.error)
                throw Error("audio");
            filename = file.name;
            const audio = Decode.pcm(file.bytes);
            if (cw) {
                result = Decode.morse(audio, tone.value, speed.value, file.sample / 48000);
                if (!result.text)
                    message = t("Тон не найден", "Tone not found");
            } else
                job = Decode.frameStart(audio, file.sample / 48000);
        } catch (e) {
            message = e.message === "frame" ? t("Нет полного кадра Robot 36", "No complete Robot 36 frame") : t("Проверьте WAV и начальную позицию", "Check WAV and start time");
        }
    }
    Timer {
        interval: 10
        running: panel.visible && !panel.disabled && !!panel.job
        repeat: true
        onTriggered: {
            try {
                if (Decode.advanceFrame(panel.job, 5)) {
                    panel.frame = Decode.imageRecord(panel.job, panel.filename);
                    panel.job = null;
                }
            } catch (e) {
                panel.job = null;
                panel.message = panel.t("Ошибка кадра", "Frame error");
            }
        }
    }
    FileDialog {
        id: input
        nameFilters: ["WAV (*.wav *.WAV)"]
        onAccepted: {
            panel.clearResults();
            panel.sourceUrl = selectedFile;
        }
    }
    FileDialog {
        id: output
        property var record
        fileMode: FileDialog.SaveFile
        defaultSuffix: "png"
        nameFilters: ["PNG (*.png)"]
        onAccepted: {
            if (!record || panel.disabled)
                return;
            panel.message = panel.backend.saveRobotImage(selectedFile, record.hex) ? panel.t("Выберите новый локальный файл", "Choose a new local file") : panel.t("PNG сохранен", "PNG saved");
        }
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                font.pixelSize: 20
                font.bold: true
                text: panel.t("Декодеры", "Decoders")
                Layout.fillWidth: true
            }
            Label {
                text: panel.t("WAV 48 кГц · PCM16 · моно", "WAV 48 kHz · PCM16 · mono")
            }
            ToolButton {
                text: "×"
                Accessible.name: panel.t("Закрыть", "Close")
                onClicked: panel.close()
            }
        }
        TabBar {
            id: tabs
            objectName: "decoderTabs"
            Layout.fillWidth: true
            enabled: !panel.job
            onCurrentIndexChanged: panel.message = ""
            TabButton {
                text: "CW"
            }
            TabButton {
                text: "SSTV"
            }
            TabButton {
                text: panel.t("Галерея", "Gallery") + " · " + panel.images.length
            }
        }
        RowLayout {
            visible: !panel.gallery
            enabled: !panel.job && !panel.disabled
            Button {
                text: panel.t("Выбрать WAV", "Choose WAV")
                onClicked: input.open()
            }
            Label {
                Layout.fillWidth: true
                elide: Text.ElideMiddle
                textFormat: Text.PlainText
                text: panel.sourceUrl.toString().split("/").pop() || "—"
            }
            Label {
                text: panel.t("Начало, с", "Start, s")
            }
            TextField {
                id: start
                text: "0"
                Layout.preferredWidth: 100
                onTextEdited: panel.clearResults()
            }
        }
        RowLayout {
            visible: !panel.gallery
            enabled: !panel.job && !panel.disabled
            Label {
                visible: panel.cw
                text: panel.t("Тон, Гц", "Tone, Hz")
            }
            SpinBox {
                id: tone
                visible: panel.cw
                editable: true
                from: 300
                to: 1500
                value: 700
                stepSize: 10
                onValueModified: panel.result = {
                    text: "",
                    rows: []
                }
            }
            Label {
                visible: panel.cw
                text: "WPM"
            }
            SpinBox {
                id: speed
                visible: panel.cw
                editable: true
                from: 5
                to: 50
                value: 20
                onValueModified: panel.result = {
                    text: "",
                    rows: []
                }
            }
            Label {
                visible: !panel.cw
                text: "Robot 36 · 320 × 240"
            }
            Item {
                Layout.fillWidth: true
            }
            Button {
                enabled: !!panel.sourceUrl.toString()
                text: panel.t("Декодировать", "Decode")
                onClicked: panel.decode()
            }
            Button {
                visible: panel.cw
                text: panel.t("Пример CW", "CW example")
                onClicked: {
                    panel.result = {
                        text: "CQ CQ DE R1ABC",
                        rows: [
                            {
                                time: .4,
                                code: "-.-.",
                                symbol: "C"
                            },
                            {
                                time: 1.12,
                                code: "--.-",
                                symbol: "Q"
                            }
                        ]
                    };
                    panel.message = panel.t("Пример · первые два символа", "Example · first two symbols");
                }
            }
        }
        ColumnLayout {
            visible: panel.cw
            Layout.fillWidth: true
            Layout.fillHeight: true
            ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: 110
                TextArea {
                    readOnly: true
                    selectByMouse: true
                    font.pixelSize: 21
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    text: panel.result.text
                }
            }
            Label {
                text: panel.t("Время, с                    Код                         Символ", "Time, s                       Code                       Symbol")
            }
            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: panel.result.rows
                ScrollBar.vertical: ScrollBar {}
                delegate: Row {
                    id: symbolRow
                    required property var modelData
                    Label {
                        width: 140
                        text: symbolRow.modelData.time.toFixed(3)
                    }
                    Label {
                        width: 150
                        text: symbolRow.modelData.code
                        font.family: "IBM Plex Mono"
                    }
                    Label {
                        text: symbolRow.modelData.symbol
                    }
                }
            }
        }
        ColumnLayout {
            visible: !panel.cw
            Layout.fillWidth: true
            Layout.fillHeight: true
            ComboBox {
                id: picker
                visible: panel.gallery
                Layout.fillWidth: true
                model: panel.images.map(r => r.name + " · " + r.time.toFixed(3) + " s")
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Canvas {
                    id: preview
                    anchors.centerIn: parent
                    width: Math.max(1, Math.min(parent.width, parent.height * 4 / 3))
                    height: width * .75
                    canvasSize: Qt.size(320, 240)
                    canvasWindow: Qt.rect(0, 0, 320, 240)
                    readonly property var record: panel.displayed
                    onRecordChanged: requestPaint()
                    onVisibleChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, 320, 240);
                        if (!record)
                            return;
                        const img = ctx.createImageData(320, 240);
                        const hex = record.hex;
                        for (let i = 0; i < 76800; i++) {
                            const v = parseInt(hex.slice(i * 6, i * 6 + 6), 16);
                            img.data[i * 4] = v >> 16;
                            img.data[i * 4 + 1] = (v >> 8) & 255;
                            img.data[i * 4 + 2] = v & 255;
                            img.data[i * 4 + 3] = 255;
                        }
                        ctx.putImageData(img, 0, 0);
                    }
                }
                Label {
                    anchors.centerIn: parent
                    visible: !panel.displayed
                    text: panel.gallery ? panel.t("Нет кадров", "No images") : panel.job ? panel.t("Декодирование…", "Decoding…") : panel.t("Выберите WAV с кадром Robot 36", "Choose a Robot 36 WAV")
                }
            }
            RowLayout {
                Label {
                    Layout.fillWidth: true
                    elide: Text.ElideMiddle
                    textFormat: Text.PlainText
                    text: panel.displayed ? panel.displayed.name + " · " + panel.displayed.time.toFixed(3) + " s" : ""
                }
                Button {
                    enabled: !!panel.displayed && !panel.disabled
                    text: panel.t("Экспорт PNG", "Export PNG")
                    onClicked: {
                        output.record = panel.displayed;
                        output.open();
                    }
                }
                Button {
                    enabled: panel.ready && !!panel.displayed && !panel.disabled
                    text: panel.gallery ? panel.t("Удалить", "Remove") : panel.t("В галерею", "Save to gallery")
                    onClicked: if (panel.gallery)
                        panel.persist(panel.images.filter((r, i) => i !== picker.currentIndex))
                    else
                        panel.addFrame()
                }
            }
        }
        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: panel.gallery && !panel.ready ? panel.t("Ошибка чтения галереи. Запись заблокирована", "Gallery read failed. Saving disabled") : panel.message || panel.t("Локальная обработка · до 60 секунд", "Local decoding · up to 60 seconds")
        }
    }
}
