pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "Activity.js" as Activity
import "Rules.js" as Rules

Popup {
    id: panel
    objectName: "activityPanel"
    required property var store
    required property var host
    required property var translator
    property string message: ""
    property string kind: ""
    property var selected: null
    readonly property var actions: txt(["Уведомить", "Отметить в журнале", "Начать запись", "Остановить запись", "Запустить сканер"], ["Notify", "Log event", "Start recording", "Stop recording", "Start scanner"])
    readonly property var filtered: Activity.search(store.rows, query.text, ["", "demo", "fft"][source.currentIndex])
    function txt(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function reason(key) {
        const labels = {
            lost: txt("По порогу", "Threshold"),
            stop: txt("Стоп", "Stopped"),
            gap: txt("Разрыв", "Gap"),
            pause: txt("Пауза", "Paused"),
            skip: txt("Пропуск", "Skipped"),
            grid: txt("Изменились условия наблюдения", "Observation changed"),
            offline: txt("Нужны прием и каналы VFO", "Start RX and add channels"),
            path: txt("Выберите новый локальный файл", "Choose a new local file"),
            size: txt("Превышено 2 МиБ", "Over 2 MiB"),
            read: txt("Ошибка чтения или формата файла", "File read or format error"),
            limit: txt("До 32 правил", "Up to 32 rules"),
            duplicate: txt("Имя занято", "Duplicate name"),
            conflict: txt("Конфликт включенных правил", "Conflicting enabled rules")
        };
        return labels[key] || translator.explain(key);
    }
    function openFile(type) {
        kind = type;
        file.open();
    }
    function stamp(ms) {
        return new Date(ms).toISOString().slice(0, 19).replace("T", " ");
    }
    parent: Overlay.overlay
    width: Math.min(880, host.width - 32)
    height: Math.min(600, host.height - 32)
    x: (host.width - width) / 2
    y: (host.height - height) / 2
    focus: true
    modal: true
    closePolicy: Popup.CloseOnEscape
    onAboutToShow: {
        editor.load(store.rules.length ? 0 : -1);
        selected = null;
    }
    onClosed: store.flush()
    FileDialog {
        id: file
        fileMode: panel.kind === "import" ? FileDialog.OpenFile : FileDialog.SaveFile
        nameFilters: panel.kind === "csv" ? ["CSV (*.csv)"] : ["JSON (*.json)"]
        defaultSuffix: panel.kind === "csv" ? "csv" : "json"
        onAccepted: {
            if (panel.kind === "import")
                panel.store.inspect(selectedFile);
            else {
                panel.store.exportFile(selectedFile, panel.kind, panel.filtered);
                if (!panel.store.error)
                    panel.message = panel.txt("Экспорт завершен", "Export complete");
            }
        }
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                Layout.fillWidth: true
                font.bold: true
                font.pixelSize: 20
                text: panel.txt("Журнал и правила", "Activity and rules")
            }
            ToolButton {
                text: "×"
                onClicked: panel.close()
            }
        }
        TabBar {
            id: tabs
            Layout.fillWidth: true
            onCurrentIndexChanged: panel.message = ""
            TabButton {
                text: panel.txt("Активность", "Activity")
            }
            TabButton {
                text: panel.txt("Правила", "Rules")
            }
            TabButton {
                text: panel.txt("Выполнение", "Actions")
            }
        }
        StackLayout {
            currentIndex: tabs.currentIndex
            Layout.fillHeight: true
            Layout.minimumHeight: 60
            enabled: panel.store.ready && !panel.store.disabled
            ColumnLayout {
                RowLayout {
                    Label {
                        text: panel.store.parallel ? "FFT · VFO" : panel.store.scanner.run ? (panel.store.scanner.live ? "FFT" : panel.txt("Демо", "Demo")) : panel.txt("Сканер остановлен", "Scanner stopped")
                    }
                    Button {
                        text: panel.store.parallel ? panel.txt("Вернуться к сканеру", "Back to scanner") : panel.txt("Наблюдать все VFO", "Watch all VFOs")
                        onClicked: panel.store.watch()
                    }
                    Label {
                        text: panel.store.scanner.config.threshold + " dBFS · " + panel.store.scanner.config.hold + " ms"
                    }
                    CheckBox {
                        text: panel.txt("Уведомления", "Notifications")
                        checked: panel.store.notices
                        onToggled: {
                            panel.store.notices = checked;
                            panel.store.dirty = true;
                        }
                    }
                }
                RowLayout {
                    TextField {
                        id: query
                        Layout.fillWidth: true
                        placeholderText: panel.txt("Частота, режим, диапазон, дата UTC", "Frequency, mode, band, UTC date")
                        onTextChanged: panel.selected = null
                    }
                    ComboBox {
                        id: source
                        model: panel.txt(["Все источники", "Демо", "FFT"], ["All sources", "Demo", "FFT"])
                        onActivated: panel.selected = null
                    }
                    Button {
                        text: "CSV"
                        onClicked: panel.openFile("csv")
                    }
                    Button {
                        text: "JSON"
                        onClicked: panel.openFile("json")
                    }
                }
                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: panel.filtered
                    ScrollBar.vertical: ScrollBar {}
                    delegate: ItemDelegate {
                        required property var modelData
                        width: ListView.view.width
                        highlighted: panel.selected === modelData
                        text: panel.stamp(modelData.start) + " UTC   " + modelData.hz + " Hz   " + modelData.device + "  " + (modelData.channel ? "VFO " + modelData.channel : "") + " " + modelData.mode + " " + modelData.band + "   " + modelData.peak.toFixed(1) + " dBFS   " + (modelData.elapsed / 1000).toFixed(2) + " s"
                        onClicked: panel.selected = modelData
                    }
                    Label {
                        anchors.centerIn: parent
                        visible: panel.filtered.length === 0
                        text: panel.txt("Нет завершенных наблюдений. Запустите сканер или наблюдение VFO.", "No completed observations. Start the scanner or watch VFOs.")
                    }
                }
                RowLayout {
                    enabled: !!panel.selected
                    Button {
                        text: panel.txt("Подготовить частоту", "Prepare frequency")
                        onClicked: {
                            const failure = panel.host.prepareActivity(panel.selected.hz);
                            panel.message = failure ? panel.reason(failure) : panel.txt("Частота подготовлена", "Frequency prepared");
                        }
                    }
                    Button {
                        text: panel.txt("+ Закладка", "+ Bookmark")
                        onClicked: panel.message = panel.store.bookmark(panel.selected.hz) ? panel.txt("В закладках", "Bookmarked") : panel.txt("Ошибка записи", "Write failed")
                    }
                    Label {
                        text: panel.selected ? panel.stamp(panel.selected.end) + " UTC · " + panel.reason(panel.selected.reason) : ""
                    }
                }
            }
            RuleEditor {
                id: editor
                store: panel.store
                ownerPanel: panel
            }
            ListView {
                clip: true
                model: panel.store.log
                ScrollBar.vertical: ScrollBar {}
                delegate: ItemDelegate {
                    width: ListView.view.width
                    required property var modelData
                    text: panel.stamp(modelData.time) + " UTC · " + (modelData.simulated ? panel.txt("Имитация · ", "Simulation · ") : "") + modelData.source + " · " + modelData.name + " · " + panel.actions[Rules.actions.indexOf(modelData.action)] + (modelData.hz ? " · " + modelData.hz + " Hz" : "")
                }
            }
        }
        RowLayout {
            visible: !!panel.store.pending
            Label {
                text: panel.txt("Заменить правила? Все будут выключены.", "Replace rules? All will be disabled.") + " (" + (panel.store.pending || []).length + ")"
            }
            Button {
                text: panel.txt("Заменить", "Replace")
                onClicked: if (panel.store.replace(panel.store.pending)) {
                    panel.store.pending = null;
                    editor.load(-1);
                }
            }
            Button {
                text: panel.txt("Отмена", "Cancel")
                onClicked: panel.store.pending = null
            }
        }
        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: panel.store.error ? panel.reason(panel.store.error) : panel.message
        }
    }
}
