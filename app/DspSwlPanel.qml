pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "DspChains.js" as DSP
import "SwlLog.js" as SWL
import "Activity.js" as Activity

Popup {
    id: panel
    objectName: "dspSwlPanel"
    required property var host
    required property var backend
    required property bool disabled
    required property var channels
    required property var events
    required property string mainMode
    property var profiles: ({
            version: 1,
            slots: {}
        })
    property var journal: SWL.document([])
    property string defaultAntenna: ""
    property string defaultHome: ""
    property bool loaded: false
    property bool dspReady: false
    property bool swlReady: false
    property string message: ""
    property var pending: null
    readonly property bool activeDsp: tabs.currentIndex === 0
    function txt(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function fail(code) {
        const labels = {
            input: txt("Проверьте поля и формат данных", "Check fields and format"),
            demod: txt("Нужен один включенный DEM", "One enabled DEM required"),
            order: txt("IQ до DEM, аудио после DEM", "IQ before DEM, audio after DEM"),
            limit: txt("До 12 блоков и 1000 наблюдений", "Up to 12 blocks and 1000 observations"),
            locator: txt("Локатор должен содержать 4, 6 или 8 знаков", "Use a 4, 6 or 8 character locator"),
            utc: txt("Дата UTC в формате ГГГГ-ММ-ДД чч:мм:сс", "Use UTC YYYY-MM-DD hh:mm:ss"),
            hz: txt("Введите частоту в целых Гц", "Enter integer Hz"),
            level: txt("Проверьте уровень и SNR", "Check level and SNR"),
            link: txt("Выберите локальный файл", "Choose a local file"),
            zone: txt("Проверьте DXCC и зоны CQ/ITU", "Check DXCC and CQ/ITU zones"),
            size: txt("Файл превышает лимит", "File too large"),
            write: txt("Ошибка записи", "Write failed"),
            path: txt("Выберите новый локальный файл", "Choose a new local file"),
            read: txt("Не удалось прочитать файл", "Cannot read file")
        };
        message = labels[code] || labels.input;
    }
    function load() {
        if (loaded || disabled)
            return;
        loaded = true;
        try {
            const result = backend.readCollection("dsp");
            if (result.error)
                throw new Error("read");
            if (!result.missing)
                profiles = DSP.profiles(JSON.parse(result.json));
            dspReady = true;
        } catch (e) {
            dspReady = false;
        }
        try {
            const result = backend.readCollection("swl");
            if (result.error)
                throw new Error("read");
            if (!result.missing)
                journal = SWL.read(result.json);
            swlReady = true;
        } catch (e) {
            swlReady = false;
        }
        dsp.restore();
        swl.edit(-1);
    }
    function commit(kind, doc) {
        if (disabled || !(kind === "dsp" ? dspReady : swlReady))
            return false;
        const err = backend.writeCollection(kind, JSON.stringify(doc));
        if (err) {
            fail(err);
            return false;
        }
        if (kind === "dsp")
            profiles = doc;
        else
            journal = doc;
        message = txt("Сохранено", "Saved");
        return true;
    }
    function exchange(kind) {
        if (disabled)
            return;
        message = "";
        if (kind === "import") {
            input.open();
            return;
        }
        output.csv = kind === "csv";
        output.content = activeDsp ? JSON.stringify({
            version: 1,
            kind: "dsp",
            pair: dsp.current
        }) : output.csv ? SWL.csv(swl.filtered, Activity.cell) : JSON.stringify(journal);
        output.open();
    }
    function inspect(url) {
        if (disabled)
            return;
        try {
            const f = backend.readActivity(url);
            if (f.error)
                throw new Error("read");
            if (activeDsp) {
                const obj = JSON.parse(f.json);
                if (obj.version !== 1 || obj.kind !== "dsp")
                    throw new Error("input");
                pending = DSP.pair(obj.pair);
            } else
                pending = SWL.read(f.json);
        } catch (e) {
            fail(e.message);
        }
    }
    function accept() {
        if (!pending || disabled)
            return;
        if (activeDsp) {
            dsp.replacePair(pending);
            message = txt("Загружено в редактор. Сохраните профиль.", "Loaded into editor. Save the profile.");
        } else {
            if (!commit("swl", pending))
                return;
            swl.resetFilter();
            swl.edit(-1);
        }
        pending = null;
    }
    function confirmDelete() {
        deletion.open();
    }
    Dialog {
        id: deletion
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        title: panel.txt("Удалить наблюдение?", "Delete observation?")
        standardButtons: Dialog.Yes | Dialog.No
        onAccepted: swl.saveRow(true)
    }
    parent: Overlay.overlay
    width: Math.min(952, host.width - 32)
    height: Math.min(720, host.height - 30)
    x: (host.width - width) / 2
    y: (host.height - height) / 2
    focus: true
    modal: true
    closePolicy: Popup.CloseOnEscape
    onAboutToShow: {
        load();
        if (swl.selected < 0 && !swl.modified)
            swl.edit(-1);
    }
    onClosed: pending = null
    FileDialog {
        id: input
        nameFilters: ["JSON (*.json)"]
        fileMode: FileDialog.OpenFile
        onAccepted: panel.inspect(selectedFile)
    }
    FileDialog {
        id: output
        property bool csv: false
        property string content: ""
        nameFilters: csv ? ["CSV (*.csv)"] : ["JSON (*.json)"]
        defaultSuffix: csv ? "csv" : "json"
        fileMode: FileDialog.SaveFile
        onAccepted: {
            if (panel.disabled)
                return;
            const e = panel.backend.writeActivity(selectedFile, content, csv);
            if (e)
                panel.fail(e);
            else
                panel.message = panel.txt("Экспорт завершен", "Export complete");
        }
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                Layout.fillWidth: true
                font.bold: true
                font.pixelSize: 20
                text: panel.txt("Обработка и наблюдения", "Processing and observations")
            }
            ToolButton {
                text: "×"
                Accessible.name: panel.txt("Закрыть", "Close")
                onClicked: panel.close()
            }
        }
        TabBar {
            id: tabs
            objectName: "processingTabs"
            enabled: !panel.pending
            Layout.fillWidth: true
            onCurrentIndexChanged: panel.message = ""
            TabButton {
                text: panel.txt("Цепочки DSP", "DSP chains")
            }
            TabButton {
                text: panel.txt("Журнал SWL", "SWL log")
            }
        }
        StackLayout {
            currentIndex: tabs.currentIndex
            Layout.fillHeight: true
            Layout.minimumHeight: 60
            enabled: !panel.disabled && !panel.pending
            DspPane {
                id: dsp
                ownerPanel: panel
                enabled: panel.dspReady
            }
            SwlPane {
                id: swl
                ownerPanel: panel
                enabled: panel.swlReady
            }
        }
        RowLayout {
            visible: !!panel.pending
            Label {
                text: panel.activeDsp ? panel.txt("Заменить A и B в редакторе?", "Replace A and B in editor?") : panel.txt("Заменить весь журнал? Записей в файле ", "Replace entire log? Imported rows ") + (panel.pending?.rows?.length || 0)
            }
            Button {
                text: panel.txt("Заменить", "Replace")
                onClicked: panel.accept()
            }
            Button {
                text: panel.txt("Отмена", "Cancel")
                onClicked: panel.pending = null
            }
        }
        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: (panel.activeDsp ? panel.dspReady : panel.swlReady) ? panel.message : panel.txt("Документ не прочитан. Изменения заблокированы.", "Cannot read document. Editing disabled.")
        }
    }
}
