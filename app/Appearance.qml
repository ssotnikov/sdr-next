pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Files
import "Appearance.js" as A
import "BrandTokens.js" as Tokens

Popup {
    id: panel
    objectName: "appearanceDialog"
    required property var backend
    required property var host
    required property var paletteSelector
    function txt(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function ocean() {
        const list = [];
        for (let i = 0; i < 256; ++i) {
            const x = i / 255;
            list.push(Qt.hsva(.68 - .55 * x, .8, .08 + .92 * x, 1).toString());
        }
        return list;
    }
    readonly property var base: A.builtins(Tokens.themes, ocean())
    property var catalog: base
    property var saved: A.selection(backend.settings)
    property bool unknown: backend.settings.appearance !== undefined && backend.settings.appearance?.format !== 1
    property var applied: A.resolve(base, saved)
    property var preview: null
    readonly property var current: preview || applied
    readonly property string mode: host.dark ? "dark" : "light"
    readonly property var ui: A.colors(base, current[0], mode)
    readonly property var spec: A.colors(base, current[1], mode)
    readonly property var water: A.colors(base, current[2], mode)
    readonly property bool customSpec: current[1] !== base[1][A.defaults[1]]
    readonly property bool customWater: current[2] !== base[2][A.defaults[2]]
    readonly property bool customMap: !Object.values(base[3]).includes(current[3])
    readonly property int mapIndex: customMap ? 2 : preview ? (A.maps.includes(draft.colorMapId) ? A.maps.indexOf(draft.colorMapId) : 2) : (paletteSelector ? paletteSelector.currentIndex : 2)
    readonly property var mapStops: A.stops(customMap ? current[3] : base[3]["builtin:next"])
    property var draft: saved
    property int layer: 0
    property var original: null
    property var editor: null
    property bool dirty: false
    property string message: ""
    property bool reset: false
    property int previewMode: -1
    readonly property string variant: variantBox.currentIndex === 1 ? "light" : "dark"
    readonly property var roles: editor && layer < 3 && editor.variants ? A.colors(base, editor, variant) : ({})
    readonly property var points: editor && layer === 3 && !editor.variants ? A.stops(editor) : []
    function refresh() {
        const errors = [];
        catalog = A.catalog(base, backend.appearanceFiles(), errors);
        message = errors.slice(0, 2).join(" • ");
    }
    Component.onCompleted: {
        refresh();
        applied = A.resolve(catalog, saved);
    }
    function selection() {
        const s = Object.assign({}, saved, {
            mode: A.modes[host.theme]
        });
        if (A.maps.includes(saved.colorMapId))
            s.colorMapId = A.maps[paletteSelector.currentIndex] || A.maps[2];
        return s;
    }
    function persisted() {
        if (unknown)
            return backend.settings.appearance;
        const s = selection();
        const accent = host.accent.toLowerCase();
        if (host.enduranceActive || accent === "#ffb224" || s.uiThemeId !== A.defaults[0])
            return s;
        for (let i = 0; i < 3; i++) {
            if (s[A.keys[i]] !== A.defaults[i])
                continue;
            const r = A.copy(base[i][A.defaults[i]]);
            r.id = "accent-" + accent.slice(1);
            r.name = "Accent " + accent;
            for (const m of ["dark", "light"]) {
                const c = r.variants[m].colors;
                if (i === 0)
                    c.dial = accent;
                else
                    c.cursor = accent;
            }
            try {
                A.validate(base, r);
                let n = 1;
                while (catalog[i]["user:" + r.id] && ["dark", "light"].some(m => catalog[i]["user:" + r.id].variants[m].colors[i === 0 ? "dial" : "cursor"] !== accent) && n <= 128)
                    r.id = "accent-" + accent.slice(1) + "-" + n++;
                if (n > 128 || (!catalog[i]["user:" + r.id] && backend.writeAppearance(r, "", false)))
                    return s;
                s[A.keys[i]] = "user:" + r.id;
            } catch (e) {
                return s;
            }
        }
        return s;
    }
    function edit(i) {
        layer = i;
        original = A.resolve(catalog, draft)[i];
        gradientEditor.resetSelection();
        restoreOriginal();
    }
    function restoreOriginal() {
        editor = A.copy(original);
        gradientEditor.selected = 0;
        gradientEditor.gamma = 1;
        preview = null;
        previewMode = -1;
        message = "";
        editorScroll.contentItem.contentY = 0;
        identity.text = editor.id;
        titleField.text = editor.name;
        dirty = false;
        replaceBox.checked = false;
    }
    function switchLayer(i, key) {
        if (layer === i && draft[A.keys[i]] === key)
            return;
        if (!dirty) {
            choose(i, key);
            return;
        }
        discard.targetLayer = i;
        discard.targetKey = key;
        discard.open();
    }
    Dialog {
        id: discard
        property int targetLayer: 0
        property string targetKey: ""
        modal: true
        parent: Overlay.overlay
        anchors.centerIn: parent
        title: panel.txt("Отменить правки и перейти к другому профилю?", "Discard edits and switch profiles?")
        standardButtons: Dialog.Discard | Dialog.Cancel
        onDiscarded: {
            close();
            panel.choose(targetLayer, targetKey);
        }
    }
    function choose(i, id) {
        const d = A.copy(draft);
        d[A.keys[i]] = id;
        draft = d;
        edit(i);
    }
    function change(key, value) {
        const pattern = key === "traceFill" ? /^#[0-9a-f]{6}([0-9a-f]{2})?$/i : /^#[0-9a-f]{6}$/i;
        if (typeof value !== "string" || !pattern.test(value)) {
            message = txt("Проверьте HEX", "Invalid HEX");
            return false;
        }
        const r = A.copy(editor);
        if (layer !== 3)
            r.variants[variant].colors[key] = value;
        else if (r.colors)
            r.colors[key] = value;
        else
            r.stops[key].color = value;
        editor = r;
        dirty = true;
        message = "";
        return true;
    }
    function alter(index, action, value) {
        try {
            const update = A.editMap(base, editor, index, action, Number(value));
            editor = update.resource;
            dirty = true;
            message = "";
            return update.index;
        } catch (e) {
            message = String(e);
            return index;
        }
    }
    function resource() {
        const r = Object.assign({}, editor, {
            id: identity.text,
            name: titleField.text
        });
        A.validate(base, r);
        return r;
    }
    function storeResource(r, select) {
        if (host.enduranceActive)
            return;
        const i = A.validate(base, r);
        const err = backend.writeAppearance(r, "", replaceBox.checked);
        if (err) {
            message = err;
            return;
        }
        refresh();
        if (select)
            choose(i, "user:" + r.id);
        else
            message = txt("Добавлено в каталог", "Added to catalog") + " · " + r.name;
    }
    function showDraft(commit) {
        if (host.enduranceActive)
            return;
        try {
            if (commit && unknown && !reset)
                throw new Error(txt("Сначала сбросьте неизвестную версию", "Reset unknown version first"));
            if (commit && dirty)
                throw new Error(txt("Сначала сохраните копию", "Save a copy first"));
            const resolved = A.resolve(catalog, draft);
            if (dirty)
                resolved[layer] = resource();
            preview = resolved;
            previewMode = A.modes.indexOf(draft.mode);
            if (!commit)
                return;
            if (!host.save(draft)) {
                message = txt("Ошибка сохранения", "Save failed");
                return;
            }
            saved = draft;
            applied = resolved;
            unknown = false;
            host.theme = previewMode;
            host.accent = Qt.binding(function () {
                return panel.ui.dial;
            });
            paletteSelector.currentIndex = A.maps.includes(saved.colorMapId) ? A.maps.indexOf(saved.colorMapId) : 2;
            close();
        } catch (e) {
            message = String(e);
        }
    }
    onAboutToShow: {
        refresh();
        const warnings = message;
        reset = false;
        draft = selection();
        edit(0);
        message = warnings;
    }
    onClosed: {
        preview = null;
        previewMode = -1;
    }
    modal: true
    focus: true
    parent: Overlay.overlay
    anchors.centerIn: Overlay.overlay
    width: Math.min(810, host.width - 28)
    height: Math.min(705, host.height - 28)
    Files.FileDialog {
        id: importer
        nameFilters: ["JSON (*.json)"]
        onAccepted: {
            try {
                const file = panel.backend.readAppearance(selectedFile);
                if (file.error)
                    throw new Error(file.error);
                panel.storeResource(A.parseResource(file.json), false);
            } catch (e) {
                panel.message = String(e);
            }
        }
    }
    Files.FileDialog {
        id: exporter
        fileMode: Files.FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: ["JSON (*.json)"]
        onAccepted: {
            try {
                panel.message = panel.backend.writeAppearance(panel.resource(), selectedFile, false);
            } catch (e) {
                panel.message = String(e);
            }
        }
    }
    contentItem: ColumnLayout {
        RowLayout {
            Label {
                text: panel.txt("Оформление", "Appearance")
                font.bold: true
                Layout.fillWidth: true
            }
            ComboBox {
                model: panel.txt(["Темная", "Светлая", "Системная"], ["Dark", "Light", "System"])
                currentIndex: A.modes.indexOf(panel.draft.mode)
                onActivated: panel.draft = Object.assign({}, panel.draft, {
                    mode: A.modes[currentIndex]
                })
            }
            Button {
                text: panel.txt("Обновить", "Refresh")
                onClicked: panel.refresh()
            }
            Button {
                text: panel.txt("Импорт", "Import")
                onClicked: importer.open()
            }
            Button {
                text: panel.txt("Экспорт", "Export")
                onClicked: exporter.open()
            }
        }
        Repeater {
            model: panel.txt(["Интерфейс", "Спектр", "Водопад", "Карта цветов"], ["Interface", "Spectrum", "Waterfall", "Color map"])
            delegate: RowLayout {
                id: row
                required property int index
                required property string modelData
                readonly property var group: panel.catalog[index]
                readonly property string selected: panel.draft[A.keys[index]]
                Button {
                    text: row.modelData
                    Layout.preferredWidth: 154
                    highlighted: panel.layer === row.index
                    onClicked: panel.switchLayer(row.index, row.selected)
                }
                ComboBox {
                    Layout.fillWidth: true
                    model: Object.keys(row.group)
                    currentIndex: model.indexOf(row.selected)
                    displayText: currentIndex < 0 ? panel.txt("Недоступен · ", "Unavailable · ") + row.selected : row.group[row.selected].name + " · " + row.selected
                    onActivated: i => {
                        const target = model[i];
                        currentIndex = Qt.binding(function () {
                            return model.indexOf(row.selected);
                        });
                        panel.switchLayer(row.index, target);
                    }
                }
                Button {
                    text: panel.txt("Сброс", "Reset")
                    onClicked: panel.choose(row.index, A.defaults[row.index])
                }
            }
        }
        RowLayout {
            ComboBox {
                id: variantBox
                visible: panel.layer < 3
                model: ["dark", "light"]
            }
            TextField {
                id: identity
                placeholderText: "id"
                Layout.fillWidth: true
                onTextEdited: panel.dirty = true
            }
            TextField {
                id: titleField
                placeholderText: panel.txt("Название", "Name")
                Layout.fillWidth: true
                onTextEdited: panel.dirty = true
            }
            CheckBox {
                id: replaceBox
                text: panel.txt("Заменить ID", "Replace ID")
            }
            Button {
                text: panel.txt("Сохранить", "Save")
                onClicked: {
                    try {
                        panel.storeResource(panel.resource(), true);
                    } catch (e) {
                        panel.message = String(e);
                    }
                }
            }
        }
        ScrollView {
            id: editorScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth - 16
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            GradientEditor {
                id: gradientEditor
                width: editorScroll.contentWidth
                dialog: panel
            }
        }
        Label {
            text: panel.message
            textFormat: Text.PlainText
            Layout.fillWidth: true
            elide: Text.ElideRight
        }
        RowLayout {
            Button {
                text: panel.txt("Сбросить все", "Reset all")
                onClicked: {
                    panel.reset = true;
                    panel.draft = A.selection({});
                    panel.edit(0);
                }
            }
            Item {
                Layout.fillWidth: true
            }
            Button {
                text: panel.txt("Предпросмотр", "Preview")
                onClicked: panel.showDraft(false)
            }
            Button {
                text: panel.txt("Отмена", "Cancel")
                onClicked: panel.close()
            }
            Button {
                text: panel.txt("Применить", "Apply")
                highlighted: true
                onClicked: panel.showDraft(true)
            }
        }
    }
}
