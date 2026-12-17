pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "SwlLog.js" as SWL

ColumnLayout {
    id: view
    objectName: "swlPane"
    required property var ownerPanel
    property bool modified: false
    property int selected: -1
    property var draft: SWL.draft(Date.now())
    property string modeFilter: ""
    readonly property var rows: ownerPanel.journal.rows
    readonly property var modes: Array.from(new Set(rows.map(r => r.mode).filter(v => v))).sort()
    readonly property var indices: SWL.filter(rows, query.text, modeFilter)
    readonly property var filtered: indices.map(i => rows[i])
    readonly property var stats: SWL.summary(filtered)
    readonly property var events: ownerPanel.events.filter(e => e.source === "fft")
    readonly property var route: calculate()
    readonly property var labels: t(["UTC", "Станция / позывной", "Частота, Гц", "Режим", "Диапазон", "Страна", "Мой локатор", "Локатор станции", "Уровень, dBFS", "SNR, дБ", "SDR", "Антенна", "Теги", "Заметки", "Аудио", "IQ", "Водопад", "Префикс", "DXCC", "CQ", "ITU", "Регион"], ["UTC", "Station / call", "Frequency, Hz", "Mode", "Band", "Country", "My locator", "Station locator", "Level, dBFS", "SNR, dB", "SDR", "Antenna", "Tags", "Notes", "Audio", "IQ", "Waterfall", "Prefix", "DXCC", "CQ", "ITU", "Region"])
    function t(ru, en) {
        return ownerPanel.txt(ru, en);
    }
    function calculate() {
        try {
            return SWL.route(draft.home, draft.grid);
        } catch (e) {
            return null;
        }
    }
    function resetFilter() {
        query.text = "";
        modeFilter = "";
    }
    function edit(index) {
        modified = false;
        const home = ownerPanel.defaultHome || draft.home;
        selected = index;
        draft = index < 0 ? Object.assign(SWL.draft(Date.now()), {
            antenna: ownerPanel.defaultAntenna,
            home: home
        }) : Object.assign({}, rows[index]);
        ownerPanel.message = "";
        scroll.contentItem.contentY = 0;
    }
    function setField(key, value) {
        modified = true;
        const next = Object.assign({}, draft);
        next[key] = value;
        draft = next;
        ownerPanel.message = "";
    }
    function transfer(i) {
        if (!events[i])
            return;
        edit(-1);
        draft = Object.assign(SWL.fromEvent(events[i], draft.home), {
            antenna: ownerPanel.defaultAntenna
        });
        modified = true;
    }
    function saveRow(remove) {
        try {
            const next = SWL.change(ownerPanel.journal, selected, remove ? null : draft);
            if (ownerPanel.commit("swl", next)) {
                if (!modes.includes(modeFilter))
                    modeFilter = "";
                if (remove)
                    edit(-1);
                else
                    edit(selected < 0 ? 0 : selected);
                ownerPanel.message = remove ? t("Удалено", "Removed") : t("Наблюдение сохранено", "Observation saved");
            }
        } catch (e) {
            ownerPanel.fail(e.message);
        }
    }
    FileDialog {
        id: attachment
        property string field: ""
        fileMode: FileDialog.OpenFile
        onAccepted: view.setField(field, selectedFile.toString())
    }
    RowLayout {
        TextField {
            id: query
            objectName: "swlSearch"
            Layout.fillWidth: true
            placeholderText: view.t("Позывной, страна, тег, UTC", "Call, country, tag, UTC")
        }
        ComboBox {
            Layout.preferredWidth: 145
            model: [view.t("Все режимы", "All modes")].concat(view.modes)
            currentIndex: view.modes.indexOf(view.modeFilter) + 1
            onActivated: view.modeFilter = view.modes[currentIndex - 1] || ""
        }
        Button {
            text: view.t("+ Наблюдение", "+ Observation")
            onClicked: view.edit(-1)
        }
        ComboBox {
            Layout.preferredWidth: 225
            enabled: view.events.length > 0
            displayText: view.t("Из активности", "From activity") + " · " + view.events.length
            model: view.events.map(e => new Date(e.start).toISOString() + " · " + e.hz + " Hz")
            onActivated: view.transfer(currentIndex)
        }
    }
    ListView {
        id: list
        objectName: "swlRows"
        Layout.fillWidth: true
        Layout.preferredHeight: 100
        Layout.minimumHeight: 50
        clip: true
        model: view.indices
        ScrollBar.vertical: ScrollBar {}
        delegate: ItemDelegate {
            required property int modelData
            readonly property var record: view.rows[modelData]
            width: list.width
            highlighted: view.selected === modelData
            text: record ? record.utc + " UTC   " + (record.station || "—") + "   " + record.hz + " Hz   " + record.mode + "   " + record.band + "   " + record.country + "   " + record.tags : ""
            onClicked: view.edit(modelData)
        }
        Label {
            anchors.centerIn: parent
            visible: list.count === 0
            text: view.t("Нет наблюдений", "No observations")
        }
    }
    Label {
        Layout.fillWidth: true
        text: view.t("Наблюдений ", "Observations ") + view.stats.count + view.t(" · Станций ", " · Stations ") + view.stats.stations + view.t(" · Стран ", " · Countries ") + view.stats.countries + view.t(" · Диапазонов ", " · Bands ") + view.stats.bands + (view.route ? "    ·    " + view.route.km.toFixed(1) + " km · " + (view.route.azimuth === null ? "—" : view.route.azimuth.toFixed(1) + "°") : "")
    }
    ScrollView {
        id: scroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 95
        contentWidth: availableWidth
        GridLayout {
            width: scroll.availableWidth - 16
            columns: 4
            Repeater {
                model: SWL.fields
                delegate: ColumnLayout {
                    id: field
                    required property string modelData
                    required property int index
                    Layout.preferredWidth: 1
                    Layout.fillWidth: true
                    spacing: 1
                    Label {
                        text: view.labels[field.index]
                    }
                    RowLayout {
                        TextField {
                            objectName: "swl_" + field.modelData
                            Layout.fillWidth: true
                            Layout.minimumWidth: 30
                            text: view.draft[field.modelData] || ""
                            maximumLength: SWL.links.includes(field.modelData) ? 2048 : field.modelData === "notes" ? 512 : 128
                            selectByMouse: true
                            onTextEdited: view.setField(field.modelData, text)
                        }
                        ToolButton {
                            visible: SWL.links.includes(field.modelData)
                            text: "…"
                            onClicked: {
                                attachment.field = field.modelData;
                                attachment.open();
                            }
                        }
                    }
                }
            }
        }
    }
    RowLayout {
        Button {
            text: view.t("Сохранить", "Save")
            onClicked: view.saveRow(false)
        }
        Button {
            text: view.t("Удалить", "Delete")
            enabled: view.selected >= 0
            onClicked: view.ownerPanel.confirmDelete()
        }
        Button {
            text: view.t("Импорт JSON", "Import JSON")
            onClicked: view.ownerPanel.exchange("import")
        }
        Button {
            text: view.t("Экспорт JSON", "Export JSON")
            onClicked: view.ownerPanel.exchange("json")
        }
        Button {
            text: "CSV"
            enabled: view.filtered.length > 0
            onClicked: view.ownerPanel.exchange("csv")
        }
        Label {
            text: view.selected < 0 ? view.t("Новая запись", "New entry") : view.t("Изменение", "Editing")
        }
    }
}
