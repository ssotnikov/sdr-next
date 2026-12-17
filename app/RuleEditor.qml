pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Rules.js" as Rules

ColumnLayout {
    id: editor
    required property var store
    required property var ownerPanel
    function t(ru, en) {
        return ownerPanel.txt(ru, en);
    }
    property int index: -1
    function load(i) {
        const r = store.rules[i] || Rules.draft();
        index = i;
        names.currentIndex = i;
        title.text = r.name;
        enabledBox.checked = r.enabled;
        eventBox.currentIndex = Rules.triggers.indexOf(r.trigger);
        action.currentIndex = Rules.actions.indexOf(r.action);
        low.text = String(r.low);
        high.text = String(r.high);
        threshold.text = String(r.threshold);
        duration.text = String(r.duration);
        delay.text = String(r.delay);
        cooldown.text = String(r.cooldown);
        favorite.checked = r.bookmarks;
        timeBox.text = r.at;
        days.text = r.days;
        ownerPanel.message = "";
    }
    function number(field) {
        return field.text.trim() ? Number(field.text) : NaN;
    }
    function value() {
        return {
            name: title.text.trim(),
            enabled: enabledBox.checked,
            trigger: Rules.triggers[eventBox.currentIndex],
            action: Rules.actions[action.currentIndex],
            low: number(low),
            high: number(high),
            threshold: number(threshold),
            duration: number(duration),
            delay: number(delay),
            cooldown: number(cooldown),
            bookmarks: favorite.checked,
            at: timeBox.text.trim(),
            days: days.text.trim()
        };
    }
    component Box: TextField {
        Layout.fillWidth: true
        Layout.minimumWidth: 60
        selectByMouse: true
    }
    RowLayout {
        ComboBox {
            id: names
            Layout.fillWidth: true
            model: editor.store.rules.map(r => (r.enabled ? "● " : "○ ") + r.name)
            onActivated: editor.load(currentIndex)
        }
        Button {
            text: editor.t("+ Правило", "+ Rule")
            onClicked: editor.load(-1)
        }
        Button {
            text: editor.t("Удалить", "Delete")
            enabled: editor.index >= 0
            onClicked: if (editor.store.change(editor.index, null))
                editor.load(-1)
        }
        Button {
            text: editor.t("Импорт", "Import")
            onClicked: editor.ownerPanel.openFile("import")
        }
        Button {
            text: editor.t("Экспорт", "Export")
            onClicked: editor.ownerPanel.openFile("rules")
        }
    }
    ScrollView {
        id: scroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 60
        contentWidth: availableWidth
        ColumnLayout {
            width: scroll.availableWidth - 16
            GridLayout {
                columns: 2
                Label {
                    text: editor.t("Название", "Name")
                }
                Box {
                    id: title
                    maximumLength: 48
                }
                Label {
                    text: editor.t("Событие", "Event")
                }
                ComboBox {
                    id: eventBox
                    Layout.fillWidth: true
                    model: editor.t(["Появление", "Исчезновение", "По времени UTC"], ["Signal", "Signal lost", "UTC schedule"])
                }
                Label {
                    text: editor.t("Действие", "Action")
                }
                ComboBox {
                    id: action
                    Layout.fillWidth: true
                    model: editor.ownerPanel.actions
                }
            }
            GridLayout {
                columns: 4
                visible: eventBox.currentIndex !== 2
                Label {
                    text: editor.t("От, Гц", "From, Hz")
                }
                Box {
                    id: low
                }
                Label {
                    text: editor.t("До, Гц", "To, Hz")
                }
                Box {
                    id: high
                }
                Label {
                    text: editor.t("Порог, dBFS", "Threshold, dBFS")
                }
                Box {
                    id: threshold
                }
                Label {
                    text: editor.t("Длительность, с", "Duration, s")
                }
                Box {
                    id: duration
                }
            }
            GridLayout {
                columns: 4
                visible: eventBox.currentIndex === 2
                Label {
                    text: "UTC (hh:mm)"
                }
                Box {
                    id: timeBox
                }
                Label {
                    text: editor.t("Дни (1 — Пн, 7 — Вс)", "Days (1 Mon, 7 Sun)")
                }
                Box {
                    id: days
                }
            }
            GridLayout {
                columns: 4
                Label {
                    text: editor.t("Задержка, с", "Delay, s")
                }
                Box {
                    id: delay
                }
                Label {
                    text: editor.t("Повтор через, с", "Cooldown, s")
                }
                Box {
                    id: cooldown
                }
            }
            RowLayout {
                CheckBox {
                    id: enabledBox
                    text: editor.t("Включено", "Enabled")
                }
                CheckBox {
                    id: favorite
                    visible: eventBox.currentIndex !== 2
                    text: editor.t("Только закладки", "Bookmarks only")
                }
            }
            Label {
                text: editor.t("Запись и запуск сканера только в режиме имитации.", "Recording and scanner commands are simulated.")
            }
        }
    }
    RowLayout {
        Button {
            text: editor.t("Сохранить", "Save")
            onClicked: {
                if (editor.store.change(editor.index, editor.value())) {
                    editor.load(editor.index < 0 ? editor.store.rules.length - 1 : editor.index);
                    editor.ownerPanel.message = editor.t("Сохранено", "Saved");
                }
            }
        }
        Button {
            text: editor.t("Проверить", "Preview")
            onClicked: if (editor.store.preview(editor.value()))
                editor.ownerPanel.message = editor.t("Имитация · ", "Preview · ") + action.currentText
        }
    }
}
