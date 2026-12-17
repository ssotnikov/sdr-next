pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "Orbit.js" as Orbit
import "SatelliteLib.js" as Satellite
import "SwlLog.js" as SWL

Popup {
    id: panel
    objectName: "satellitePanel"
    required property var host
    required property var backend
    required property bool disabled
    property string homeGrid: ""
    property bool receiving: false
    signal reminder(string description)
    property bool ready: false
    property var documentData: ({
            config: null,
            plans: []
        })
    property var notified: []
    property var contextData: null
    property var positionData: null
    property var job: null
    property var passes: []
    property string message: ""
    readonly property bool planning: tabs.currentIndex === 2
    readonly property bool stale: !!contextData && !!positionData && Math.abs(positionData.time - contextData.epoch) > 7 * 86400000
    parent: Overlay.overlay
    width: Math.min(910, host.width - 32)
    height: Math.min(690, host.height - 30)
    anchors.centerIn: parent
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    function t(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function utc(ms) {
        return new Date(ms).toISOString().slice(0, 19).replace("T", " ");
    }
    function errorText(code) {
        const labels = {
            checksum: t("Ошибка контрольной суммы TLE", "Invalid TLE checksum"),
            tle: t("Проверьте две строки TLE и номер спутника", "Check both TLE lines and satellite ID"),
            locator: t("Проверьте локатор Maidenhead", "Check Maidenhead locator"),
            orbit: t("Не удалось вычислить орбиту. Обновите TLE", "Orbit calculation failed. Update TLE"),
            duplicate: t("Этот пролет уже в плане", "Pass already scheduled"),
            plan: t("Проверьте план. Предел 128 записей", "Check plan. Limit 128 entries"),
            write: t("Не удалось сохранить план", "Could not save plan")
        };
        return labels[code] || t("Проверьте название, частоту и порог от 0 до 90° (не включая 90°)", "Check name, frequency and threshold (0 to below 90°)");
    }
    function load() {
        if (disabled)
            return;
        try {
            documentData = Orbit.readStore(backend, disabled, Satellite.api, SWL.locator);
            ready = true;
            const c = documentData.config;
            if (c) {
                satName.text = c.name;
                gridField.text = c.grid;
                frequencyField.text = (c.hz / 1e6).toFixed(6);
                threshold.text = String(c.mask);
                elements.text = c.tle;
            }
        } catch (e) {
            ready = false;
            message = t("Ошибка чтения плана. Запись заблокирована", "Cannot read plan. Saving disabled");
        }
    }
    function invalidate() {
        job = null;
        contextData = null;
        positionData = null;
        passes = [];
        message = "";
        if (visible && !disabled && ready)
            debounce.restart();
    }
    function numberFrom(s) {
        const v = s.trim().replace(",", ".");
        return /^\d+(\.\d+)?$/.test(v) ? Number(v) : NaN;
    }
    function preview() {
        if (!ready || disabled)
            return false;
        try {
            const c = Orbit.setup({
                name: satName.text,
                grid: gridField.text,
                hz: Math.round(numberFrom(frequencyField.text) * 1e6),
                mask: numberFrom(threshold.text),
                tle: elements.text
            }, Satellite.api, SWL.locator);
            const p = Orbit.track(c, Date.now());
            contextData = c;
            positionData = p;
            message = "";
            return true;
        } catch (e) {
            contextData = null;
            positionData = null;
            message = errorText(e.message);
            return false;
        }
    }
    function save(config, plans) {
        if (!ready || disabled)
            return false;
        try {
            documentData = Orbit.writeStore(backend, disabled, config, plans, Satellite.api, SWL.locator);
            message = t("Сохранено", "Saved");
            return true;
        } catch (e) {
            message = errorText(e.message);
            return false;
        }
    }
    function calculate() {
        debounce.stop();
        if (!preview())
            return;
        try {
            const next = Orbit.start(contextData, Date.now());
            if (!save(contextData.config, documentData.plans))
                return;
            passes = [];
            job = next;
            message = "";
            tabs.currentIndex = 1;
        } catch (e) {
            message = errorText(e.message);
        }
    }
    function addPass(row) {
        try {
            save(documentData.config, Orbit.add(documentData.plans, row));
        } catch (e) {
            message = errorText(e.message);
        }
    }
    function removePass(index) {
        save(documentData.config, documentData.plans.filter((r, i) => i !== index));
    }
    function checkReminders(now) {
        if (!ready || disabled)
            return;
        const batch = Orbit.due(documentData.plans, now, notified);
        notified = batch.active;
        if (batch.alerts.length)
            reminder(batch.alerts.map(r => r.config.name + " · " + utc(r.rise).slice(11) + " UTC").join("\n"));
    }
    function prepare() {
        if (disabled || receiving || !contextData || !positionData)
            return;
        const hz = contextData.config.hz + positionData.shift;
        message = host.prepareActivity(hz) ? t("Частота недоступна", "Frequency unavailable") : t("Подготовлено, МГц ", "Prepared, MHz ") + (hz / 1e6).toFixed(6);
    }
    Component.onCompleted: load()
    onAboutToShow: {
        if (!ready || disabled)
            return;
        if (!gridField.text)
            gridField.text = homeGrid;
        if (elements.text)
            preview();
    }
    onClosed: {
        debounce.stop();
        job = null;
    }
    Timer {
        id: debounce
        interval: 350
        onTriggered: panel.preview()
    }
    Timer {
        interval: 1000
        repeat: true
        running: panel.visible && !panel.disabled && tabs.currentIndex === 0 && !!panel.contextData
        onTriggered: {
            try {
                panel.positionData = Orbit.track(panel.contextData, Date.now());
            } catch (e) {
                panel.positionData = null;
                panel.contextData = null;
                panel.message = panel.errorText(e.message);
            }
        }
    }
    Timer {
        interval: 10
        repeat: true
        running: panel.visible && !panel.disabled && !!panel.job
        onTriggered: {
            try {
                if (Orbit.advance(panel.job, 60)) {
                    panel.passes = panel.job.passes;
                    panel.job = null;
                    panel.message = panel.t("Расчет завершен", "Calculation complete");
                }
            } catch (e) {
                panel.job = null;
                panel.message = panel.errorText(e.message);
            }
        }
    }
    Timer {
        interval: 5000
        repeat: true
        running: panel.ready && !panel.disabled && panel.documentData.plans.length > 0
        onTriggered: panel.checkReminders(Date.now())
    }
    FileDialog {
        id: output
        property var row
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: ["JSON (*.json)"]
        onAccepted: {
            if (panel.disabled || !panel.ready || !row)
                return;
            const error = panel.backend.writeActivity(selectedFile, Orbit.exportPlan(row), false);
            panel.message = error ? panel.t("Ошибка экспорта. Выберите новый локальный файл", "Export failed. Choose a new local file") : panel.t("План экспортирован", "Plan exported");
        }
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                Layout.fillWidth: true
                font.bold: true
                font.pixelSize: 20
                text: panel.t("Спутники", "Satellites")
            }
            ToolButton {
                text: "×"
                Accessible.name: panel.t("Закрыть", "Close")
                onClicked: panel.close()
            }
        }
        TabBar {
            id: tabs
            objectName: "satelliteTabs"
            Layout.fillWidth: true
            TabButton {
                text: panel.t("Трекер", "Tracker")
            }
            TabButton {
                text: panel.t("Пролеты", "Passes")
            }
            TabButton {
                text: panel.t("План", "Plan") + " · " + panel.documentData.plans.length
            }
        }
        GridLayout {
            columns: 4
            Layout.fillWidth: true
            enabled: panel.ready && !panel.disabled && tabs.currentIndex === 0
            Label {
                text: panel.t("Спутник", "Satellite")
            }
            Label {
                text: panel.t("Локатор", "Locator")
            }
            Label {
                text: panel.t("МГц", "MHz")
            }
            Label {
                text: panel.t("Порог, °", "Threshold, °")
            }
            TextField {
                id: satName
                objectName: "satName"
                Layout.fillWidth: true
                maximumLength: 64
                onTextEdited: panel.invalidate()
            }
            TextField {
                id: gridField
                objectName: "satGrid"
                Layout.fillWidth: true
                maximumLength: 8
                onTextEdited: panel.invalidate()
            }
            TextField {
                id: frequencyField
                objectName: "satMHz"
                Layout.fillWidth: true
                text: "145.800"
                onTextEdited: panel.invalidate()
            }
            TextField {
                id: threshold
                objectName: "satMask"
                Layout.fillWidth: true
                text: "10"
                onTextEdited: panel.invalidate()
            }
        }
        ColumnLayout {
            visible: tabs.currentIndex === 0
            enabled: panel.ready && !panel.disabled
            Layout.fillWidth: true
            Layout.fillHeight: true
            RowLayout {
                Layout.fillHeight: true
                Layout.fillWidth: true
                Canvas {
                    id: sky
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredWidth: 320
                    Layout.minimumHeight: 90
                    readonly property var point: panel.positionData
                    onPointChanged: requestPaint()
                    onVisibleChanged: requestPaint()
                    onPaint: {
                        const c = getContext("2d");
                        const x = width / 2, y = height / 2, r = Math.min(x, y) - 18;
                        if (r <= 0)
                            return;
                        c.fillStyle = "#0d1622";
                        c.fillRect(0, 0, width, height);
                        c.strokeStyle = "#455975";
                        for (let i = 1; i <= 3; i++) {
                            c.beginPath();
                            c.arc(x, y, r * i / 3, 0, 2 * Math.PI);
                            c.stroke();
                        }
                        c.beginPath();
                        c.moveTo(x - r, y);
                        c.lineTo(x + r, y);
                        c.moveTo(x, y - r);
                        c.lineTo(x, y + r);
                        c.stroke();
                        c.fillStyle = "#bfd5ef";
                        c.textAlign = "center";
                        c.fillText("N", x, y - r - 4);
                        c.fillText("S", x, y + r + 13);
                        c.fillText("E", x + r + 10, y + 4);
                        c.fillText("W", x - r - 10, y + 4);
                        if (point && point.el >= 0) {
                            const a = point.az * Math.PI / 180, d = r * (1 - point.el / 90);
                            c.fillStyle = point.visible ? "#88dec8" : "#ffba68";
                            c.beginPath();
                            c.arc(x + d * Math.sin(a), y - d * Math.cos(a), 5, 0, Math.PI * 2);
                            c.fill();
                        }
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Label {
                        readonly property var p: panel.positionData
                        text: p ? (p.visible ? panel.t("Виден", "Visible") : panel.t("Ниже порога", "Below threshold")) + " · " + panel.utc(p.time).slice(11) + " UTC" : "—"
                        font.bold: true
                    }
                    Label {
                        readonly property var p: panel.positionData
                        lineHeight: 1.35
                        text: p && panel.contextData ? [panel.t("Азимут ", "Azimuth ") + p.az.toFixed(1) + "°", panel.t("Угол места ", "Elevation ") + p.el.toFixed(1) + "°", panel.t("Дальность ", "Range ") + p.km.toFixed(1) + " km", panel.t("Доплер ", "Doppler ") + (p.shift > 0 ? "+" : "") + p.shift + " Hz", panel.t("Прием ", "RX ") + ((panel.contextData.config.hz + p.shift) / 1e6).toFixed(6) + " MHz"].join("\n") : panel.t("Введите параметры и TLE", "Enter settings and TLE")
                    }
                    Button {
                        text: panel.t("Подготовить частоту", "Prepare frequency")
                        enabled: !!panel.positionData && !panel.receiving
                        onClicked: panel.prepare()
                    }
                }
            }
            Label {
                text: panel.t("Орбитальные данные TLE · две строки", "Orbital data · two TLE lines")
            }
            ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: 75
                TextArea {
                    id: elements
                    objectName: "satTle"
                    font.family: "IBM Plex Mono"
                    font.pixelSize: 13
                    textFormat: TextEdit.PlainText
                    onTextChanged: if (panel.ready && panel.visible)
                        panel.invalidate()
                }
            }
            Button {
                text: panel.t("Рассчитать на 24 ч", "Calculate 24 hours")
                enabled: !panel.job
                onClicked: panel.calculate()
            }
        }
        ListView {
            id: list
            visible: tabs.currentIndex !== 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 6
            model: panel.planning ? panel.documentData.plans : panel.passes
            ScrollBar.vertical: ScrollBar {}
            Label {
                anchors.centerIn: parent
                visible: list.count === 0
                text: panel.planning ? panel.t("Добавьте пролет из прогноза", "Add a pass from the forecast") : panel.job ? panel.t("Расчет…", "Calculating…") : panel.t("Нет полных пролетов. Проверьте расчет в трекере.", "No complete passes. Check the tracker.")
            }
            delegate: RowLayout {
                id: entry
                required property var modelData
                required property int index
                width: list.width - 18
                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    text: entry.modelData.config.name + " · " + entry.modelData.config.grid + " · " + (entry.modelData.config.hz / 1e6).toFixed(6) + " MHz\n" + panel.utc(entry.modelData.rise) + " — " + panel.utc(entry.modelData.end) + " UTC\n" + panel.t("Максимум ", "Peak ") + entry.modelData.el.toFixed(1) + "° · " + panel.utc(entry.modelData.peak).slice(11) + " UTC"
                }
                Button {
                    visible: !panel.planning
                    text: panel.t("Добавить в план", "Add to plan")
                    onClicked: panel.addPass(entry.modelData)
                }
                Button {
                    visible: panel.planning
                    text: panel.t("Экспорт JSON", "Export JSON")
                    onClicked: {
                        output.row = entry.modelData;
                        output.open();
                    }
                }
                Button {
                    visible: panel.planning
                    text: panel.t("Удалить", "Remove")
                    onClicked: panel.removePass(entry.index)
                }
            }
        }
        Label {
            visible: panel.stale && !panel.planning
            text: panel.t("Эпоха TLE отличается более чем на 7 суток. Обновите данные.", "TLE epoch is over 7 days away. Update orbital data.")
            font.bold: true
        }
        Label {
            Layout.fillWidth: true
            text: panel.message || panel.t("UTC · Без автоматического управления приемником", "UTC · No automatic receiver control")
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }
    }
}
