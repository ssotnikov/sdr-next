pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "Archive.js" as Archive

Popup {
    id: panel
    objectName: "collectionPanel"
    required property var host
    required property var store
    required property var events
    required property var bands
    property string message: ""
    property string directory: ""
    property double freeBytes: -1
    readonly property string problem: tabs.currentIndex === 0 ? store.statsError : store.error
    function txt(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function explain(code) {
        const labels = {
            input: txt("Проверьте значения полей и число меток", "Check fields and mark count"),
            read: txt("Ошибка чтения документа. Изменения заблокированы.", "Document read failed. Editing disabled."),
            write: txt("Не удалось сохранить данные", "Could not save data"),
            metadata: txt("Проверьте заголовок WAV или файл .cf32.json", "Check WAV header or .cf32.json"),
            changed: txt("Файл изменился. Метки сохранены в исходном каталоге.", "File changed. Original marks retained."),
            size: txt("Превышен допустимый размер файла", "File size limit exceeded"),
            limit: txt("В каталоге уже 256 файлов", "Catalog contains 256 files"),
            path: txt("Проверьте локальный путь. Для экспорта выберите новый файл.", "Check local path. Export to a new file.")
        };
        return labels[code] || code;
    }
    function space() {
        freeBytes = directory ? store.available(directory) : -1;
    }
    function sizeText(n) {
        return (n / 1073741824).toFixed(3) + " GiB";
    }
    function estimate() {
        try {
            return Archive.plan(["iq", "wav", "both"][kind.currentIndex], Number(rate.text), Number(minutes.text), Number(part.text), freeBytes);
        } catch (e) {
            return null;
        }
    }
    readonly property var result: estimate()
    parent: Overlay.overlay
    width: Math.min(940, host.width - 30)
    height: Math.min(660, host.height - 30)
    x: (host.width - width) / 2
    y: (host.height - height) / 2
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    onAboutToShow: {
        store.refresh();
        const p = store.plan;
        kind.currentIndex = ["iq", "wav", "both"].indexOf(p.kind);
        rate.text = String(p.rate);
        minutes.text = String(p.minutes);
        part.text = String(p.part);
        directory = host.recordingFolder;
        freeBytes = -1;
        if (tabs.currentIndex === 2)
            space();
        message = "";
    }
    Timer {
        interval: 3000
        repeat: true
        running: panel.visible && tabs.currentIndex === 0 && panel.store.dirty
        onTriggered: panel.store.refresh()
    }
    FolderDialog {
        id: folder
        onAccepted: {
            panel.directory = selectedFolder.toString();
            panel.space();
        }
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                Layout.fillWidth: true
                font.bold: true
                font.pixelSize: 20
                text: panel.txt("Статистика и архив", "Statistics and archive")
            }
            ToolButton {
                text: "×"
                Accessible.name: panel.txt("Закрыть", "Close")
                onClicked: panel.close()
            }
        }
        TabBar {
            id: tabs
            objectName: "collectionTabs"
            Layout.fillWidth: true
            onCurrentIndexChanged: {
                panel.message = "";
                if (currentIndex === 2 && panel.visible)
                    panel.space();
                if (currentIndex === 0 && panel.visible)
                    panel.store.refresh();
            }
            TabButton {
                text: panel.txt("Статистика", "Statistics")
            }
            TabButton {
                text: panel.txt("Архив", "Archive")
            }
            TabButton {
                text: panel.txt("Размер записи", "Recording size")
            }
        }
        StackLayout {
            currentIndex: tabs.currentIndex
            Layout.fillHeight: true
            Layout.minimumHeight: 60
            enabled: !panel.store.disabled
            StatisticsPane {
                ownerPanel: panel
                store: panel.store
                enabled: panel.store.statsReady
            }
            ArchivePane {
                ownerPanel: panel
                store: panel.store
                events: panel.events
                bands: panel.bands
                enabled: panel.store.archiveReady
            }
            ColumnLayout {
                enabled: panel.store.archiveReady
                GridLayout {
                    columns: 4
                    Label {
                        text: panel.txt("Формат", "Format")
                    }
                    Label {
                        text: panel.txt("IQ, отсч./с", "IQ samples/s")
                    }
                    Label {
                        text: panel.txt("Минуты", "Minutes")
                    }
                    Label {
                        text: panel.txt("Часть, МиБ", "Part, MiB")
                    }
                    ComboBox {
                        id: kind
                        Layout.fillWidth: true
                        model: ["IQ · CF32", "WAV · 48 kHz", "WAV + IQ"]
                    }
                    TextField {
                        id: rate
                        enabled: kind.currentIndex !== 1
                        Layout.fillWidth: true
                    }
                    TextField {
                        id: minutes
                        Layout.fillWidth: true
                        objectName: "estimateMinutes"
                    }
                    TextField {
                        id: part
                        Layout.fillWidth: true
                    }
                }
                Label {
                    objectName: "estimateResult"
                    font.bold: true
                    font.pixelSize: 21
                    text: panel.result ? panel.sizeText(panel.result.bytes) + " · IQ × " + panel.result.iqParts + " · WAV × " + panel.result.wavParts : panel.explain("input")
                }
                RowLayout {
                    Button {
                        text: panel.txt("Выбрать папку", "Choose folder")
                        onClicked: folder.open()
                    }
                    Label {
                        Layout.fillWidth: true
                        elide: Text.ElideMiddle
                        text: panel.directory
                        textFormat: Text.PlainText
                    }
                    Button {
                        text: panel.txt("Обновить", "Refresh")
                        enabled: !!panel.directory
                        onClicked: panel.space()
                    }
                }
                Label {
                    font.bold: true
                    text: panel.freeBytes < 0 ? panel.txt("Свободное место неизвестно", "Free space unknown") : panel.txt("Доступно ", "Available ") + panel.sizeText(panel.freeBytes) + (panel.result && panel.result.enough === false ? panel.txt(" · Недостаточно места", " · Insufficient space") : "")
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: panel.txt("Оценка без метаданных и расходов файловой системы. Папка используется только для проверки места. План не запускает запись и не разделяет файлы.", "Estimate excludes metadata and filesystem overhead. Folder is used only to check space. Planning does not start recording or split files.")
                }
                Button {
                    enabled: !!panel.result
                    text: panel.txt("Сохранить параметры", "Save parameters")
                    onClicked: if (panel.store.savePlan(panel.result.kind, panel.result.rate, panel.result.minutes, panel.result.part))
                        panel.message = panel.txt("Параметры сохранены", "Parameters saved")
                }
                Item {
                    Layout.fillHeight: true
                }
            }
        }
        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: panel.problem ? panel.explain(panel.problem) : panel.message
        }
    }
}
