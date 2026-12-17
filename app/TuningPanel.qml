pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Tuning.js" as T
import "Personalization.js" as P

Popup {
    id: panel
    objectName: "tuningPanel"
    required property var host
    required property var store
    required property string language
    property var draft: T.initial
    property string message: ""
    readonly property string group: P.groups[typeBox.currentIndex] || "workspace"
    readonly property var rows: store.document[group]
    readonly property var labels: txt(["Прием / Стоп", "Открыть IQ", "Стоп", "Меню", "VFO / Профили"], ["Start / Stop", "Open IQ", "Stop", "Menu", "VFO / Profiles"])
    readonly property var commands: ["rx", "open", "stop", "menu", "panel"]
    function txt(ru, en) {
        return language === "ru" ? ru : en;
    }
    function explain(code) {
        const ru = {
            input: "Проверьте значения полей",
            center: "Центр вне диапазона устройства",
            band: "Фильтр выходит за полосу IQ",
            lock: "LOCK запрещает смещение центра или выход за полосу IQ",
            offset: "Смещение должно совпадать с OFFSET",
            device: "Остановите прием и проверьте доступность устройства",
            demod: "Режим недоступен",
            disabled: "Действие сейчас недоступно",
            write: "Не удалось сохранить настройки",
            version: "Неизвестный формат настроек",
            key: "Недопустимое сочетание",
            conflict: "Сочетание занято",
            duplicate: "Имя занято",
            limit: "Не более 12 записей каждого типа",
            missing: "Выберите запись"
        };
        const en = {
            input: "Check input values",
            center: "Center outside device range",
            band: "Filter outside IQ bandwidth",
            lock: "LOCK blocks a center change or tuning outside IQ",
            offset: "Offset must match OFFSET",
            device: "Stop RX and check device availability",
            demod: "Mode unavailable",
            disabled: "Action unavailable",
            write: "Could not save settings",
            version: "Unsupported settings format",
            key: "Invalid key combination",
            conflict: "Shortcut already assigned",
            duplicate: "Name in use",
            limit: "Limit of 12 per category",
            missing: "Select a profile"
        };
        return txt(ru, en)[code] || code;
    }
    function sync() {
        draft = Object.assign({}, store.tuning);
        delta.text = String(draft.delta);
        nearField.text = String(draft.near);
        farField.text = String(draft.far);
        tint.text = draft.tint;
    }
    property var editedKeys: P.keys
    function keys(values) {
        editedKeys = Object.assign({}, values);
    }
    function applyKeys() {
        const map = editedKeys;
        const result = P.shortcuts(map);
        if (result.error) {
            message = labels[commands.indexOf(result.action)] + " · " + explain(result.error) + " " + (result.value || "");
            return;
        }
        const error = store.assignKeys(map);
        message = error ? explain(error) : txt("Сохранено", "Saved");
        if (!error)
            keys(store.keys);
    }
    function apply() {
        if (!delta.text.trim() || !nearField.text.trim() || !farField.text.trim()) {
            message = explain("input");
            return;
        }
        const t = {
            mode: T.modes[modeBox.currentIndex],
            delta: Number(delta.text),
            shape: T.shapes[shape.currentIndex],
            near: shape.currentIndex === 3 ? 0 : Number(nearField.text),
            far: Number(farField.text),
            alpha: Math.round(alpha.value),
            tint: tint.text.trim()
        };
        const error = host.applyTuning(t);
        if (error)
            message = explain(error);
        else
            close();
    }
    function record(remove, replace) {
        const row = remove ? null : host.captureProfile(group);
        const err = store.edit(group, nameField.text, row, replace);
        if (err === "duplicate") {
            confirm.remove = false;
            confirm.open();
            return;
        }
        if (!err && remove)
            nameField.clear();
        message = err ? explain(err) : txt("Сохранено", "Saved");
    }
    function load(row) {
        const err = host.restoreProfile(group, row);
        if (err)
            message = explain(err);
        else
            close();
    }
    onAboutToShow: {
        tabs.currentIndex = 0;
        message = "";
        sync();
        modeBox.currentIndex = T.modes.indexOf(draft.mode);
        shape.currentIndex = T.shapes.indexOf(draft.shape);
        alpha.value = draft.alpha;
        keys(store.keys);
    }
    parent: Overlay.overlay
    width: 370
    height: Math.min(562, host.height - 36)
    x: parent ? parent.width - width - 16 : 0
    y: parent ? (parent.height - height) / 2 : 0
    focus: true
    modal: true
    Dialog {
        id: confirm
        property bool remove: false
        parent: Overlay.overlay
        anchors.centerIn: parent
        title: remove ? panel.txt("Удалить профиль?", "Delete profile?") : panel.txt("Заменить профиль?", "Replace profile?")
        modal: true
        standardButtons: Dialog.Ok | Dialog.Cancel
        Label {
            text: nameField.text
            textFormat: Text.PlainText
            elide: Text.ElideRight
            width: 240
        }
        onAccepted: panel.record(remove, true)
    }
    contentItem: ColumnLayout {
        TabBar {
            id: tabs
            Layout.fillWidth: true
            onCurrentIndexChanged: panel.message = ""
            TabButton {
                text: "VFO"
            }
            TabButton {
                text: panel.txt("Профили", "Profiles")
            }
            TabButton {
                text: panel.txt("Клавиши", "Shortcuts")
            }
        }
        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: tabs.currentIndex
            ColumnLayout {
                Label {
                    text: panel.txt("Режим настройки", "Tuning mode")
                }
                ComboBox {
                    id: modeBox
                    Layout.fillWidth: true
                    model: T.modes
                    currentIndex: T.modes.indexOf(panel.draft.mode)
                }
                RowLayout {
                    visible: modeBox.currentIndex === 4
                    Label {
                        text: panel.txt("Смещение, Гц", "Offset, Hz")
                    }
                    TextField {
                        id: delta
                        Layout.fillWidth: true
                        validator: IntValidator {
                            bottom: -10000000
                            top: 10000000
                        }
                    }
                }
                Label {
                    text: panel.txt("Макет полосы", "Filter preview")
                }
                ComboBox {
                    id: shape
                    Layout.fillWidth: true
                    model: T.shapes
                    currentIndex: T.shapes.indexOf(panel.draft.shape)
                }
                RowLayout {
                    visible: shape.currentIndex > 0
                    Label {
                        text: panel.txt("Границы, Гц", "Edges, Hz")
                    }
                    TextField {
                        id: nearField
                        visible: shape.currentIndex !== 3
                        Layout.preferredWidth: 76
                        validator: IntValidator {
                            bottom: 0
                            top: 99990
                        }
                    }
                    TextField {
                        id: farField
                        Layout.preferredWidth: 85
                        validator: IntValidator {
                            bottom: 10
                            top: 100000
                        }
                    }
                }
                RowLayout {
                    Label {
                        text: panel.txt("Цвет визира", "Cursor color")
                    }
                    Rectangle {
                        implicitWidth: 24
                        implicitHeight: 24
                        color: /^#[0-9a-f]{6}$/i.test(tint.text) ? tint.text : "#ffca78"
                    }
                    TextField {
                        id: tint
                        Layout.fillWidth: true
                        maximumLength: 7
                        placeholderText: "#RRGGBB"
                    }
                }
                Label {
                    text: panel.txt("Непрозрачность полосы", "Passband opacity") + " · " + Math.round(alpha.value) + "%"
                }
                Slider {
                    id: alpha
                    from: 0
                    to: 100
                    stepSize: 1
                    value: panel.draft.alpha
                    Layout.fillWidth: true
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: panel.txt("Включите расширенный спектр для перетаскивания границ. Макет не меняет фильтр DSP.", "Enable enhanced spectrum to drag edges. Preview leaves DSP unchanged.")
                }
                Item {
                    Layout.fillHeight: true
                }
                RowLayout {
                    Button {
                        text: panel.txt("Отмена", "Cancel")
                        onClicked: panel.close()
                    }
                    Item {
                        Layout.fillWidth: true
                    }
                    Button {
                        text: panel.txt("Применить", "Apply")
                        highlighted: true
                        onClicked: panel.apply()
                    }
                }
            }
            ColumnLayout {
                ComboBox {
                    id: typeBox
                    Layout.fillWidth: true
                    model: panel.txt(["Рабочее пространство", "Устройство", "Прием"], ["Workspace", "Device", "Reception"])
                    onActivated: {
                        nameField.clear();
                        panel.message = "";
                    }
                }
                TextField {
                    id: nameField
                    placeholderText: panel.txt("Имя профиля", "Profile name")
                    maximumLength: 48
                    Layout.fillWidth: true
                }
                RowLayout {
                    Button {
                        text: panel.txt("Сохранить", "Save")
                        enabled: !!nameField.text.trim()
                        onClicked: panel.record(false, false)
                    }
                    Button {
                        text: panel.txt("Удалить", "Delete")
                        enabled: panel.rows.some(r => r.name === nameField.text)
                        onClicked: {
                            confirm.remove = true;
                            confirm.open();
                        }
                    }
                }
                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: panel.rows
                    ScrollBar.vertical: ScrollBar {}
                    delegate: ItemDelegate {
                        id: entry
                        required property var modelData
                        width: ListView.view.width - 12
                        highlighted: nameField.text === modelData.name
                        contentItem: Label {
                            text: entry.modelData.name
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                        }
                        onClicked: nameField.text = modelData.name
                    }
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: panel.txt("Загрузка не запускает прием. Для смены устройства остановите RX. Bias-T включается вручную.", "Loading does not start RX. Stop RX before changing devices. Enable Bias-T manually.")
                }
                Button {
                    text: panel.txt("Загрузить", "Load")
                    enabled: panel.rows.some(r => r.name === nameField.text)
                    onClicked: panel.load(panel.rows.find(r => r.name === nameField.text))
                }
            }
            ColumnLayout {
                Repeater {
                    id: fields
                    model: 5
                    delegate: RowLayout {
                        id: bindingRow
                        required property int index
                        Label {
                            text: panel.labels[bindingRow.index]
                            Layout.fillWidth: true
                        }
                        TextField {
                            id: keyField
                            text: panel.editedKeys[panel.commands[bindingRow.index]]
                            onTextEdited: panel.editedKeys[panel.commands[bindingRow.index]] = text
                            Layout.preferredWidth: 148
                            maximumLength: 28
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: panel.txt("Введите F1–F24, Esc, Space или сочетание Ctrl/Alt с буквой или цифрой. Alt+M открывает меню.", "Enter F1–F24, Esc, Space or Ctrl/Alt plus a letter or digit. Alt+M opens the menu.")
                }
                Item {
                    Layout.fillHeight: true
                }
                RowLayout {
                    Button {
                        text: panel.txt("Сброс", "Reset")
                        onClicked: panel.keys(P.keys)
                    }
                    Item {
                        Layout.fillWidth: true
                    }
                    Button {
                        text: panel.txt("Применить", "Apply")
                        onClicked: panel.applyKeys()
                    }
                }
            }
        }
        Label {
            visible: !!text
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: panel.message
            textFormat: Text.PlainText
        }
    }
}
