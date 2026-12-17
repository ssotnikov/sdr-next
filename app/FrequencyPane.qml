pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Files
import "FrequencyLibrary.js" as Library

ColumnLayout {
    id: pane
    required property var store
    required property string language
    property bool canPrepare: true
    required property double currentHz
    signal prepare(double hz)
    property string editing: ""
    readonly property bool band: kind.currentIndex === 2
    readonly property bool history: kind.currentIndex === 3
    function txt(ru, en) {
        return language === "ru" ? ru : en;
    }
    function select(row) {
        editing = row?.id || "";
        nameField.text = row?.name || "";
        hzField.text = String(Math.round(row?.hz ?? row?.low ?? currentHz));
        upper.text = String(row?.high || "");
        tag.text = row?.group || "";
        note.text = row?.comment || "";
    }
    function save() {
        const id = editing || "f-" + Date.now();
        const common = {
            id: id,
            name: nameField.text.trim()
        };
        const entry = band ? {
            low: Number(hzField.text),
            high: Number(upper.text)
        } : {
            kind: kind.currentIndex === 0 ? "bookmark" : "station",
            hz: Number(hzField.text),
            group: tag.text,
            comment: note.text
        };
        if (store.change(band ? "bands" : "entries", editing, Object.assign(common, entry)))
            select(null);
    }
    Component.onCompleted: select(null)
    onVisibleChanged: if (visible)
        select(null)
    ComboBox {
        id: kind
        Layout.fillWidth: true
        model: pane.txt(["Закладки", "Станции", "План диапазонов", "История"], ["Bookmarks", "Stations", "Band plan", "History"])
        onActivated: pane.select(null)
    }
    TextField {
        id: query
        Layout.fillWidth: true
        placeholderText: pane.txt("Поиск по названию, группе, частоте", "Name, group or frequency")
    }
    ListView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 60
        clip: true
        ScrollBar.vertical: ScrollBar {}
        model: pane.band ? pane.store.data.bands.filter(b => b.name.toLowerCase().includes(query.text.toLowerCase())) : pane.history ? pane.store.data.history.filter(h => String(h.hz).includes(query.text)) : Library.search(pane.store.data, query.text, kind.currentIndex === 0 ? "bookmark" : "station", "")
        delegate: ItemDelegate {
            id: entryDelegate
            required property var modelData
            width: ListView.view.width - 12
            text: ((modelData.hz ?? modelData.low) / 1e6).toFixed(6) + " · " + (modelData.name ?? new Date(modelData.time).toLocaleString())
            highlighted: !!pane.editing && pane.editing === modelData.id
            onClicked: pane.select(modelData)
            contentItem: Label {
                text: entryDelegate.text
                textFormat: Text.PlainText
                elide: Text.ElideRight
            }
        }
    }
    TextField {
        id: nameField
        visible: !pane.history
        Layout.fillWidth: true
        placeholderText: pane.txt("Название", "Name")
        maximumLength: 80
    }
    RowLayout {
        Label {
            text: pane.txt("Гц", "Hz")
        }
        TextField {
            id: hzField
            Layout.fillWidth: true
            Layout.minimumWidth: 70
            placeholderText: "MIN"
            validator: RegularExpressionValidator {
                regularExpression: /[0-9]{1,13}/
            }
        }
        TextField {
            id: upper
            visible: pane.band
            Layout.fillWidth: true
            Layout.minimumWidth: 70
            placeholderText: "MAX"
            validator: RegularExpressionValidator {
                regularExpression: /[0-9]{1,13}/
            }
        }
    }
    TextField {
        id: tag
        visible: !pane.band && !pane.history
        Layout.fillWidth: true
        placeholderText: pane.txt("Группа", "Group")
        maximumLength: 64
    }
    TextField {
        id: note
        visible: !pane.band && !pane.history
        Layout.fillWidth: true
        placeholderText: pane.txt("Комментарий", "Comment")
        maximumLength: 512
    }
    RowLayout {
        visible: !pane.history
        Button {
            text: "+"
            Layout.preferredWidth: 36
            Accessible.name: pane.txt("Новая запись", "New entry")
            onClicked: pane.select(null)
        }
        Button {
            text: pane.txt("Сохранить", "Save")
            enabled: pane.store.writable
            onClicked: pane.save()
        }
        Button {
            text: pane.txt("Удалить", "Delete")
            enabled: !!pane.editing
            onClicked: removeDialog.open()
        }
    }
    Button {
        visible: !pane.band
        Layout.fillWidth: true
        text: pane.txt("Подготовить частоту", "Prepare frequency")
        enabled: pane.canPrepare && Library.validHz(Number(hzField.text))
        onClicked: pane.prepare(Number(hzField.text))
    }
    RowLayout {
        Button {
            text: pane.txt("Импорт", "Import")
            enabled: pane.store.writable
            onClicked: inputFile.open()
        }
        Button {
            text: pane.txt("Экспорт", "Export")
            enabled: pane.store.writable
            onClicked: outputFile.open()
        }
        Button {
            text: "↻"
            Layout.preferredWidth: 36
            Accessible.name: pane.txt("Обновить", "Refresh")
            onClicked: {
                pane.store.load();
                pane.select(null);
            }
        }
    }
    Label {
        Layout.fillWidth: true
        visible: !!text
        text: pane.store.error
        textFormat: Text.PlainText
        wrapMode: Text.WrapAnywhere
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: pane.txt("Записи сохраняются сразу. История остается на этом устройстве.", "Entries save immediately. History stays on this device.")
    }
    Files.FileDialog {
        id: inputFile
        nameFilters: ["JSON (*.json)"]
        onAccepted: {
            pane.store.inspect(selectedFile);
            if (pane.store.pending)
                confirmDialog.open();
        }
    }
    Files.FileDialog {
        id: outputFile
        fileMode: Files.FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: ["JSON (*.json)"]
        onAccepted: pane.store.exportTo(selectedFile)
    }
    Dialog {
        id: confirmDialog
        parent: Overlay.overlay
        onAboutToShow: {
            x = (parent.width - width) / 2;
            y = (parent.height - height) / 2;
        }
        modal: true
        title: pane.txt("Заменить записи и планы?", "Replace entries and plans?")
        standardButtons: Dialog.Ok | Dialog.Cancel
        Label {
            text: pane.txt("Записей ", "Entries ") + (pane.store.pending?.entries.length || 0) + " · " + pane.txt("диапазонов ", "bands ") + (pane.store.pending?.bands.length || 0)
        }
        onAccepted: {
            pane.store.acceptImport();
            pane.select(null);
        }
        onRejected: pane.store.pending = null
    }
    Dialog {
        id: removeDialog
        parent: Overlay.overlay
        onAboutToShow: {
            x = (parent.width - width) / 2;
            y = (parent.height - height) / 2;
        }
        modal: true
        title: pane.txt("Удалить запись?", "Delete entry?")
        standardButtons: Dialog.Ok | Dialog.Cancel
        onAccepted: if (pane.store.change(pane.band ? "bands" : "entries", pane.editing, null))
            pane.select(null)
    }
}
