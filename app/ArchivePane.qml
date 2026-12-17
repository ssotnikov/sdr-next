pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "Archive.js" as Archive

ColumnLayout {
    id: view
    objectName: "archivePane"
    required property var ownerPanel
    required property var store
    required property var events
    required property var bands
    property string key: ""
    readonly property var results: store ? Archive.search(store.files, query.text, bands) : []
    readonly property var row: results.find(r => r.url === key) || null
    readonly property var matches: row ? Archive.links(row, events) : []
    readonly property double sample: Math.round(seek.value)
    function t(ru, en) {
        return ownerPanel.txt(ru, en);
    }
    function seconds(s) {
        return row ? (s / row.rate).toFixed(3) + " s" : "—";
    }
    function choose(r) {
        key = r ? r.url : "";
        hz.text = r && r.hz ? String(r.hz) : "";
        mode.text = r ? r.mode : "";
        note.text = r ? r.comment : "";
        seek.value = 0;
        mark.text = "";
        marks.currentIndex = -1;
        links.currentIndex = -1;
        ownerPanel.message = "";
    }
    function inspect(url) {
        if (store.inspect(url)) {
            query.text = "";
            choose(store.files.find(r => r.url === store.inspectedUrl));
        }
    }
    function saveEdit(values) {
        if (store.update(row, values)) {
            ownerPanel.message = t("Сохранено", "Saved");
            marks.currentIndex = -1;
            mark.text = "";
        }
    }
    FileDialog {
        id: openFile
        fileMode: FileDialog.OpenFile
        nameFilters: ["SDR Next (*.wav *.cf32 *.WAV *.CF32)"]
        onAccepted: view.inspect(selectedFile)
    }
    RowLayout {
        TextField {
            id: query
            objectName: "archiveSearch"
            Layout.fillWidth: true
            placeholderText: view.t("Дата UTC, частота в Гц, диапазон, метка", "UTC date, frequency in Hz, band, mark")
            onTextEdited: if (!view.row)
                view.choose(null)
        }
        Button {
            text: "+ WAV / IQ"
            onClicked: openFile.open()
        }
        Button {
            text: view.t("Обновить", "Refresh")
            enabled: !!view.row
            onClicked: view.inspect(view.row.url)
        }
    }
    ListView {
        id: list
        objectName: "archiveFiles"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 60
        clip: true
        model: view.results
        ScrollBar.vertical: ScrollBar {}
        delegate: ItemDelegate {
            required property var modelData
            width: list.width
            highlighted: modelData.url === view.key
            text: Archive.date(modelData) + " UTC   " + (modelData.kind === "iq" ? "CF32" : "WAV") + "   " + (modelData.hz || "—") + " Hz   " + modelData.mode + "   " + (modelData.bytes / 1048576).toFixed(1) + " MiB   " + Archive.duration(modelData).toFixed(3) + " s   " + modelData.name
            onClicked: view.choose(modelData)
        }
        Label {
            anchors.centerIn: parent
            visible: !list.count
            text: view.t("Нет записей. Выберите WAV или CF32 с метаданными.", "No results. Choose a WAV or a CF32 with metadata.")
        }
    }
    Label {
        Layout.fillWidth: true
        elide: Text.ElideMiddle
        text: !view.row ? "" : (view.row.complete ? "" : view.t("Неполная · ", "Incomplete · ")) + view.t("Разрывы ", "Gaps ") + view.row.gaps + " · " + view.row.rate + " Hz · " + view.row.url
        textFormat: Text.PlainText
    }
    Slider {
        id: seek
        objectName: "archiveTimeline"
        Layout.fillWidth: true
        enabled: !!view.row
        from: 0
        to: view.row ? view.row.samples - 1 : 0
        stepSize: 1
        onMoved: {
            marks.currentIndex = -1;
            mark.text = "";
        }
        Repeater {
            model: view.row ? view.row.marks : []
            delegate: Rectangle {
                required property var modelData
                width: 2
                height: 10
                color: "#ffb224"
                x: seek.leftPadding + seek.handle.width / 2 + (seek.availableWidth - seek.handle.width) * modelData.sample / Math.max(1, seek.to)
            }
        }
    }
    RowLayout {
        enabled: !!view.row
        Label {
            text: view.seconds(view.sample)
        }
        TextField {
            id: mark
            Layout.fillWidth: true
            maximumLength: 64
            placeholderText: view.t("Название метки", "Mark name")
        }
        Button {
            text: view.t("+ Закладка", "+ Mark")
            enabled: !!mark.text.trim()
            onClicked: view.saveEdit({
                sample: view.sample,
                name: mark.text
            })
        }
        ComboBox {
            id: marks
            objectName: "archiveMarks"
            Layout.preferredWidth: 210
            model: view.row ? view.row.marks.map(m => view.seconds(m.sample) + " · " + m.name) : []
            displayText: currentIndex < 0 ? view.t("Метки", "Marks") : currentText
            onActivated: {
                const m = view.row.marks[currentIndex];
                seek.value = m.sample;
                mark.text = m.name;
            }
        }
        Button {
            text: view.t("Удалить метку", "Delete mark")
            enabled: !!view.row && view.row.marks.some(m => m.sample === view.sample)
            onClicked: view.saveEdit({
                sample: view.sample,
                name: null
            })
        }
    }
    RowLayout {
        enabled: !!view.row
        Label {
            text: view.t("Гц", "Hz")
        }
        TextField {
            id: hz
            Layout.preferredWidth: 148
            readOnly: !!view.row && view.row.kind === "iq"
            placeholderText: "—"
        }
        Label {
            text: view.t("Режим", "Mode")
        }
        TextField {
            id: mode
            Layout.preferredWidth: 90
            maximumLength: 32
        }
        TextField {
            id: note
            Layout.fillWidth: true
            maximumLength: 512
            placeholderText: view.t("Комментарий", "Comment")
        }
        Button {
            text: view.t("Сохранить", "Save")
            onClicked: view.saveEdit({
                hz: Number(hz.text),
                mode: mode.text,
                comment: note.text
            })
        }
    }
    RowLayout {
        Label {
            text: view.t("Возможные совпадения с журналом", "Possible activity matches") + " · " + view.matches.length
        }
        ComboBox {
            id: links
            objectName: "archiveMatches"
            Layout.fillWidth: true
            enabled: view.matches.length > 0
            model: view.matches.map(e => new Date(e.start).toISOString() + " · " + e.hz + " Hz · " + e.peak.toFixed(1) + " dBFS")
            onActivated: {
                const e = view.matches[currentIndex];
                seek.value = Math.max(0, Math.min(seek.to, Math.round((e.start - view.row.start) * view.row.rate / 1000)));
                marks.currentIndex = -1;
                mark.text = "";
            }
        }
    }
}
