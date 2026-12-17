pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "Antennas.js" as Ant
import "SwlLog.js" as SWL

Popup {
    id: panel
    objectName: "mapAntennaPanel"
    required property var host
    required property var backend
    required property bool disabled
    required property var logPanel
    property var catalog: Ant.empty()
    property bool ready: false
    property string message: ""
    property string selected: ""
    property var draft: Ant.blank()
    readonly property var journal: logPanel.journal.rows
    readonly property string activeName: catalog.profiles.find(a => a.id === catalog.active)?.name || ""
    readonly property var labels: txt(["Название", "Тип", "Диапазоны", "Поляризация", "Высота, м", "Азимут, °", "Усиление, dBi", "Потери, дБ", "Фото", "Диаграмма", "Расчет", "Описание"], ["Name", "Type", "Bands", "Polarization", "Height, m", "Azimuth, °", "Gain, dBi", "Loss, dB", "Photo", "Pattern", "Calculation", "Description"])
    function txt(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function fail(code) {
        const labels = {
            input: txt("Проверьте поля и формат", "Check input and format"),
            range: txt("Проверьте числовые параметры", "Check numeric fields"),
            locator: txt("Проверьте локатор Maidenhead", "Check Maidenhead locator"),
            duplicate: txt("Имя уже используется", "Name in use"),
            link: txt("Нужен локальный файл", "Choose a local file"),
            name: txt("Укажите название", "Enter name"),
            sweep: txt("Проверьте формат Touchstone и порядок частот", "Check Touchstone format and frequency order"),
            limit: txt("До 4096 точек", "Up to 4096 points"),
            missing: txt("Антенна не найдена", "Antenna missing"),
            path: txt("Проверьте путь. Для экспорта нужен новый файл", "Check path. Export requires a new file"),
            write: txt("Ошибка записи", "Write failed"),
            read: txt("Ошибка чтения", "Read failed"),
            size: txt("Файл слишком большой", "File too large")
        };
        message = labels[code] || labels.input;
    }
    function load() {
        if (disabled)
            return;
        try {
            const file = backend.readCollection("antennas");
            if (file.error)
                throw new Error("read");
            if (!file.missing)
                catalog = Ant.validate(JSON.parse(file.json));
            ready = true;
        } catch (e) {
            ready = false;
        }
    }
    Component.onCompleted: load()
    function save(next) {
        if (!ready || disabled)
            return false;
        const checked = Ant.validate(next);
        const error = backend.writeCollection("antennas", JSON.stringify(checked));
        if (error) {
            fail(error);
            return false;
        }
        const firstId = measurements.first?.id || "";
        const secondId = measurements.second?.id || "";
        catalog = checked;
        measurements.select(firstId, secondId);
        message = txt("Сохранено", "Saved");
        return true;
    }
    function saveHome(value) {
        const home = value.trim().toUpperCase();
        if (home === catalog.home)
            return;
        try {
            if (home)
                SWL.locator(home);
            save(Object.assign({}, catalog, {
                home: home
            }));
        } catch (e) {
            fail(e.message);
        }
    }
    function prepare(hz) {
        const err = host.prepareActivity(hz);
        message = err ? txt("Частота недоступна с текущими настройками", "Frequency unavailable with current settings") : txt("Частота подготовлена. Примените в приемнике.", "Frequency ready. Apply in receiver.");
    }
    function choose(id) {
        const a = catalog.profiles.find(p => p.id === id);
        selected = a ? a.id : "";
        draft = a ? Object.assign({}, a) : Ant.blank();
        message = "";
    }
    function setField(key, value) {
        const next = Object.assign({}, draft);
        next[key] = value;
        draft = next;
        message = "";
    }
    function commit(remove) {
        try {
            const id = selected || "ant-" + Date.now();
            const next = Ant.edit(catalog, selected, remove ? null : Object.assign({}, draft, {
                id: id
            }));
            if (save(next)) {
                choose(remove ? "" : id);
                message = remove ? txt("Удалено", "Removed") : txt("Сохранено", "Saved");
            }
        } catch (e) {
            fail(e.message);
        }
    }
    function selectActive(id) {
        try {
            return save(Object.assign({}, catalog, {
                active: id
            }));
        } catch (e) {
            fail(e.message);
            return false;
        }
    }
    function restoreActive(id) {
        if (!ready || (id && !catalog.profiles.some(p => p.id === id)))
            return false;
        catalog = Object.assign({}, catalog, {
            active: id
        });
        return true;
    }
    function openSweep(id) {
        input.kind = "sweep";
        input.targetId = id;
        input.open();
    }
    function importFile(url, kind, id) {
        if (disabled || !ready)
            return;
        try {
            if (kind === "sweep") {
                const file = backend.readTouchstone(url);
                if (file.error)
                    throw new Error(file.error);
                const a = catalog.profiles.find(p => p.id === id);
                const sweep = Ant.parse(file.text, file.ports);
                if (!a)
                    throw new Error("missing");
                if (a.sweep) {
                    replacement.targetId = id;
                    replacement.pending = sweep;
                    replacement.open();
                } else
                    applySweep(id, sweep);
            } else if (kind === "json") {
                const file = backend.readActivity(url);
                if (file.error)
                    throw new Error(file.error);
                const a = Ant.imported(file.json, "ant-" + Date.now());
                selected = "";
                draft = a;
                message = txt("Импортировано в форму. Укажите уникальное имя и сохраните.", "Imported into editor. Use a unique name and save.");
            } else
                setField(kind, url.toString());
        } catch (e) {
            fail(e.message);
        }
    }
    parent: Overlay.overlay
    width: Math.min(950, host.width - 32)
    height: Math.min(700, host.height - 30)
    x: (host.width - width) / 2
    y: (host.height - height) / 2
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    onAboutToShow: {
        logPanel.load();
        mapView.reload();
        if (!selected && !draft.name)
            choose(catalog.active || catalog.profiles[0]?.id || "");
    }
    FileDialog {
        id: input
        property string kind: "json"
        property string targetId: ""
        fileMode: FileDialog.OpenFile
        nameFilters: kind === "json" ? ["JSON (*.json)"] : kind === "sweep" ? ["Touchstone (*.s1p *.s2p *.S1P *.S2P)"] : ["* (*)"]
        onAccepted: panel.importFile(selectedFile, kind, targetId)
    }
    FileDialog {
        id: output
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: ["JSON (*.json)"]
        onAccepted: {
            if (panel.disabled)
                return;
            const a = panel.catalog.profiles.find(p => p.id === panel.selected);
            if (!a)
                return;
            const error = panel.backend.writeActivity(selectedFile, Ant.exchange(a), false);
            if (error)
                panel.fail(error);
            else
                panel.message = panel.txt("Экспорт завершен", "Export complete");
        }
    }
    function applySweep(id, sweep) {
        try {
            const a = catalog.profiles.find(p => p.id === id);
            if (!a)
                throw new Error("missing");
            if (save(Ant.edit(catalog, id, Object.assign({}, a, {
                sweep: sweep
            })))) {
                if (selected === id)
                    setField("sweep", sweep);
                measurements.select(id, measurements.second?.id || "");
                message = txt("Точек S11 ", "S11 points ") + sweep.points.length;
            }
        } catch (e) {
            fail(e.message);
        }
    }
    Dialog {
        id: replacement
        objectName: "replaceSweep"
        property string targetId
        property var pending
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        title: panel.txt("Заменить измерения S11?", "Replace S11 measurements?")
        standardButtons: Dialog.Yes | Dialog.No
        onAccepted: panel.applySweep(targetId, pending)
        onClosed: pending = null
    }
    Dialog {
        id: deletion
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        title: panel.txt("Удалить антенну и ее измерения?", "Delete antenna and measurements?")
        standardButtons: Dialog.Yes | Dialog.No
        onAccepted: panel.commit(true)
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                Layout.fillWidth: true
                font.bold: true
                font.pixelSize: 20
                text: panel.txt("Карта и антенны", "Map and antennas")
            }
            Label {
                text: panel.txt("Прием · ", "RX · ") + (panel.activeName || "—")
                textFormat: Text.PlainText
            }
            ToolButton {
                text: "×"
                Accessible.name: panel.txt("Закрыть", "Close")
                onClicked: panel.close()
            }
        }
        TabBar {
            id: tabs
            objectName: "mapTabs"
            Layout.fillWidth: true
            TabButton {
                text: panel.txt("Карта", "Map")
            }
            TabButton {
                text: "Bandmap"
            }
            TabButton {
                text: panel.txt("Антенны", "Antennas")
            }
            TabButton {
                text: panel.txt("Измерения", "Measurements")
            }
        }
        SpotView {
            id: mapView
            ownerPanel: panel
            scaleOnly: tabs.currentIndex === 1
            visible: tabs.currentIndex < 2
            Layout.fillWidth: true
            Layout.fillHeight: true
        }
        ColumnLayout {
            visible: tabs.currentIndex === 2
            enabled: panel.ready && !panel.disabled
            Layout.fillWidth: true
            Layout.fillHeight: true
            RowLayout {
                ComboBox {
                    Layout.fillWidth: true
                    model: panel.catalog.profiles.map(p => p.name)
                    currentIndex: panel.catalog.profiles.findIndex(p => p.id === panel.selected)
                    onActivated: panel.choose(panel.catalog.profiles[currentIndex].id)
                }
                Button {
                    text: panel.txt("+ Антенна", "+ Antenna")
                    onClicked: panel.choose("")
                }
                Button {
                    text: panel.txt("Удалить", "Delete")
                    enabled: !!panel.selected
                    onClicked: deletion.open()
                }
                Button {
                    text: panel.selected && panel.selected === panel.catalog.active ? panel.txt("Снять выбор", "Deselect") : panel.txt("Выбрать для приема", "Use for RX")
                    enabled: !!panel.selected
                    onClicked: panel.selectActive(panel.selected === panel.catalog.active ? "" : panel.selected)
                }
            }
            GridLayout {
                columns: 4
                Layout.fillWidth: true
                Repeater {
                    model: Ant.fields
                    delegate: ColumnLayout {
                        id: field
                        required property string modelData
                        required property int index
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Label {
                            text: panel.labels[field.index]
                        }
                        RowLayout {
                            TextField {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 30
                                text: panel.draft[field.modelData] || ""
                                onTextEdited: panel.setField(field.modelData, text)
                            }
                            ToolButton {
                                visible: Ant.links.includes(field.modelData)
                                text: "…"
                                onClicked: {
                                    input.kind = field.modelData;
                                    input.open();
                                }
                            }
                        }
                    }
                }
            }
            RowLayout {
                Button {
                    text: panel.txt("Сохранить", "Save")
                    onClicked: panel.commit(false)
                }
                Button {
                    text: panel.txt("Импорт JSON", "Import JSON")
                    onClicked: {
                        input.kind = "json";
                        input.open();
                    }
                }
                Button {
                    text: panel.txt("Экспорт JSON", "Export JSON")
                    enabled: !!panel.selected
                    onClicked: output.open()
                }
                Label {
                    text: panel.draft.sweep ? "S11 · " + panel.draft.sweep.points.length : ""
                }
            }
            Item {
                Layout.fillHeight: true
            }
        }
        AntennaChart {
            id: measurements
            ownerPanel: panel
            visible: tabs.currentIndex === 3
            enabled: panel.ready && !panel.disabled
            Layout.fillHeight: true
            Layout.fillWidth: true
        }
        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: panel.ready ? panel.message : panel.txt("Ошибка каталога. Запись отключена.", "Catalog error. Saving disabled.")
        }
    }
}
