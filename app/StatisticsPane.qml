pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "ObservationStats.js" as Stats

ColumnLayout {
    id: view
    required property var ownerPanel
    required property var store
    function t(ru, en) {
        return ownerPanel.txt(ru, en);
    }
    property string chosenGroup: ""
    property string chosenDate: ""
    property double chosenHz: 0
    objectName: "statisticsPane"
    property int chosenHour: -1
    readonly property int hour: chosenHour >= 0 ? chosenHour : selected ? Math.max(0, selected.cells.findIndex(c => c !== null)) : 0
    readonly property var groups: Array.from(new Set((store?.rows || []).map(Stats.context))).sort()
    readonly property string group: groups.includes(chosenGroup) ? chosenGroup : (groups[0] || "")
    readonly property var scoped: (store?.rows || []).filter(r => Stats.context(r) === group)
    readonly property var dates: Array.from(new Set(scoped.map(Stats.day))).sort().reverse()
    readonly property string date: dates.includes(chosenDate) ? chosenDate : (dates[0] || "")
    readonly property var filtered: scoped.filter(r => Stats.day(r) === date)
    readonly property var lines: Stats.matrix(scoped, group, date)
    readonly property var selected: lines.find(r => r.hz === chosenHz) || lines[0] || null
    readonly property var cell: selected ? selected.cells[hour] : null
    function groupName(key) {
        const c = JSON.parse(key);
        return (c[0] === "demo" ? t("Демо", "Demo") : "FFT · " + c[1]) + (c[2] ? " · VFO " + c[2] : "") + " · " + c[3] + " dBFS";
    }
    function level(n) {
        return n === null ? "—" : n.toFixed(1);
    }
    function exportAs(csv) {
        output.csv = csv;
        output.snapshot = filtered;
        output.open();
    }
    FileDialog {
        id: output
        property bool csv: false
        property var snapshot: []
        fileMode: FileDialog.SaveFile
        nameFilters: csv ? ["CSV (*.csv)"] : ["JSON (*.json)"]
        defaultSuffix: csv ? "csv" : "json"
        onAccepted: {
            view.store.exportStats(selectedFile, csv, snapshot);
            if (!view.store.statsError)
                view.ownerPanel.message = view.t("Экспорт завершен", "Export complete");
        }
    }
    RowLayout {
        ComboBox {
            objectName: "statisticsSource"
            Layout.fillWidth: true
            model: view.groups.map(k => view.groupName(k))
            currentIndex: view.groups.indexOf(view.group)
            onActivated: view.chosenGroup = view.groups[currentIndex]
        }
        ComboBox {
            Layout.preferredWidth: 165
            model: view.dates.map(d => d + " UTC")
            currentIndex: view.dates.indexOf(view.date)
            onActivated: view.chosenDate = view.dates[currentIndex]
        }
        Button {
            text: view.t("Обновить", "Refresh")
            onClicked: view.store.refresh()
        }
        Button {
            text: "CSV"
            enabled: view.filtered.length > 0
            onClicked: view.exportAs(true)
        }
        Button {
            text: "JSON"
            enabled: view.filtered.length > 0
            onClicked: view.exportAs(false)
        }
    }
    readonly property int first: 128
    readonly property real step: Math.max(3, (width - first - 16) / 24)
    Item {
        Layout.fillWidth: true
        implicitHeight: 20
        Label {
            text: view.t("Гц / час", "Hz / hour")
        }
        Repeater {
            model: 24
            delegate: Label {
                required property int index
                x: view.first + index * view.step
                width: view.step
                horizontalAlignment: Text.AlignHCenter
                text: index
            }
        }
    }
    ListView {
        id: mapList
        objectName: "occupancyMap"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 60
        clip: true
        model: view.lines
        ScrollBar.vertical: ScrollBar {}
        delegate: Item {
            id: line
            required property var modelData
            width: mapList.width
            height: 29
            Label {
                width: view.first
                anchors.verticalCenter: parent.verticalCenter
                font.bold: view.selected === line.modelData
                text: line.modelData.hz + (line.modelData.fresh ? " ★" : "")
            }
            Repeater {
                model: line.modelData.cells
                delegate: Rectangle {
                    id: tile
                    required property int index
                    required property var modelData
                    x: view.first + index * view.step
                    width: view.step - 2
                    height: 26
                    radius: 3
                    color: !modelData || modelData.percent === null ? "#384454" : Qt.hsla(.55 - .12 * modelData.percent / 100, .72, .21 + .49 * modelData.percent / 100, 1)
                    border.width: view.selected === line.modelData && view.hour === index ? 2 : 0
                    border.color: "#ffbb44"
                    TapHandler {
                        onTapped: {
                            view.chosenHz = line.modelData.hz;
                            view.chosenHour = tile.index;
                        }
                    }
                    HoverHandler {
                        id: hover
                    }
                    ToolTip.visible: hover.hovered
                    ToolTip.text: line.modelData.hz + " Hz · " + index + " UTC · " + (modelData && modelData.percent !== null ? modelData.percent.toFixed(2) + " %" : "—")
                }
            }
        }
        Label {
            anchors.centerIn: parent
            visible: !view.lines.length
            text: view.t("Запустите сканер или наблюдение VFO для накопления статистики.", "Start scanning or watch VFOs to collect statistics.")
        }
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: view.t("Темнее — ниже занятость · Серый — нет оценки · ★ Впервые в сохраненной истории", "Darker means less busy · Gray means no estimate · ★ First in retained history") + (view.store?.trimmed ? view.t(" · История сокращена", " · History trimmed") : "")
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        font.bold: true
        text: !view.selected ? "" : view.selected.hz + " Hz · " + view.hour + " UTC · " + (!view.cell ? view.t("Нет данных", "No data") : (view.cell.percent === null ? "—" : view.cell.percent.toFixed(1) + " %") + " · " + view.cell.seconds.toFixed(2) + " s · " + view.t("Сигналов ", "Hits ") + view.cell.hits + " · " + view.t("Среднее ", "Mean ") + view.level(view.cell.average) + " · " + view.t("Пик ", "Peak ") + view.level(view.cell.peak) + " dBFS")
    }
    Rectangle {
        id: graph
        Layout.fillWidth: true
        Layout.preferredHeight: 120
        Layout.minimumHeight: 58
        color: "#0b141f"
        radius: 5
        function levelY(db) {
            return Math.max(0, Math.min(1, -db / 160)) * (height - 4);
        }
        Repeater {
            model: [0, -80, -160]
            delegate: Label {
                required property int modelData
                x: 8
                y: Math.min(graph.height - height, graph.levelY(modelData))
                color: "#92a5ba"
                text: modelData + " dBFS"
            }
        }
        Repeater {
            model: view.selected ? view.selected.cells : []
            delegate: Item {
                id: bar
                required property var modelData
                required property int index
                x: view.first + index * view.step
                width: view.step - 2
                height: graph.height
                Rectangle {
                    visible: !!bar.modelData && bar.modelData.average !== null
                    y: visible ? graph.levelY(bar.modelData.average) : 0
                    height: graph.height - y
                    width: bar.width
                    color: bar.index === view.hour ? "#61bcf4" : "#3f86b2"
                }
                Rectangle {
                    visible: !!bar.modelData
                    y: visible ? graph.levelY(bar.modelData.peak) : 0
                    height: 3
                    width: bar.width
                    color: "#ffbd54"
                }
                TapHandler {
                    onTapped: view.chosenHour = bar.index
                }
            }
        }
    }
    Label {
        text: view.t("Средняя мощность и пик (желтый) по часам UTC", "Mean power and peak (yellow) by UTC hour")
    }
}
