pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "DspChains.js" as DSP

ColumnLayout {
    id: view
    objectName: "dspPane"
    required property var ownerPanel
    property int slot: 0
    property string side: "a"
    property int selected: 0
    property var drafts: ({})
    readonly property var current: drafts[slot] || ownerPanel.profiles.slots[slot] || DSP.defaults(modeFor(slot))
    readonly property var chain: current[side]
    readonly property var entry: chain[selected] || chain[0]
    readonly property int typeIndex: DSP.types.indexOf(entry.type)
    readonly property var range: DSP.ranges[typeIndex]
    readonly property bool running: ownerPanel.visible && ownerPanel.activeDsp && ownerPanel.dspReady && !ownerPanel.disabled
    readonly property var stimulus: running ? DSP.stimulus() : null
    readonly property var a: stimulus ? DSP.simulate(current.a, stimulus) : null
    readonly property var b: stimulus ? DSP.simulate(current.b, stimulus) : null
    readonly property var curveA: running ? DSP.response(current.a) : []
    readonly property var curveB: running ? DSP.response(current.b) : []
    readonly property var types: t(["NB", "Фильтр", "DEM", "NR", "Notch", "Авто notch", "EQ", "Компрессор", "Лимитер"], DSP.types)
    readonly property var params: t(["Порог, амплитуда", "Срез, Гц", "Режим", "Сглаживание, %", "Частота, Гц", "Глубина, /50", "1200 Гц, дБ", "Порог, dBFS", "Порог, dBFS"], ["Amplitude threshold", "Cutoff, Hz", "Mode", "Smoothing, %", "Frequency, Hz", "Depth, /50", "1200 Hz, dB", "Threshold, dBFS", "Threshold, dBFS"])
    function t(ru, en) {
        return ownerPanel.txt(ru, en);
    }
    function modeFor(n) {
        return n ? (ownerPanel.channels.find(c => c.id === n)?.mode || "AM") : ownerPanel.mainMode;
    }
    function restore() {
        drafts = {};
        selected = 0;
    }
    function replacePair(pair, focusIndex) {
        const changed = Object.assign({}, drafts);
        changed[slot] = DSP.pair(pair);
        drafts = changed;
        selected = focusIndex === undefined ? 0 : focusIndex;
    }
    function modify(op, value) {
        try {
            const i = selected;
            const next = DSP.edit(chain, i, op, value);
            const pair = Object.assign({}, current);
            pair[side] = next;
            const focusIndex = op === "add" ? next.findIndex(v => !chain.includes(v)) : Math.min(next.length - 1, op === "move" ? i + value : i);
            replacePair(pair, focusIndex);
            ownerPanel.message = "";
        } catch (e) {
            ownerPanel.fail(e.message);
        }
    }
    function copySide() {
        replacePair({
            a: chain.slice(),
            b: chain.slice()
        });
        ownerPanel.message = "";
    }
    function commit() {
        if (ownerPanel.commit("dsp", DSP.save(ownerPanel.profiles, slot, current))) {
            const changed = Object.assign({}, drafts);
            delete changed[slot];
            drafts = changed;
        }
    }
    function summary(label, r) {
        if (!r)
            return "";
        return label + " · RMS " + r.rms.toFixed(4) + " · " + t("Пик ", "Peak ") + r.peak.toFixed(4) + (r.notch ? " · Notch " + r.notch + " Hz" : "");
    }
    RowLayout {
        ComboBox {
            id: slots
            objectName: "dspSlot"
            Layout.preferredWidth: 220
            model: [0, 1, 2, 3, 4, 5, 6, 7, 8].map(n => {
                const c = view.ownerPanel.channels.find(row => row.id === n);
                return n ? "VFO " + n + (c ? " · " + c.hz + " Hz" : "") : view.t("Основной VFO", "Main VFO");
            })
            onActivated: {
                view.slot = currentIndex;
                view.selected = 0;
                view.ownerPanel.message = "";
            }
        }
        Button {
            text: "A"
            highlighted: view.side === "a"
            onClicked: {
                view.side = "a";
                view.selected = 0;
            }
        }
        Button {
            text: "B"
            highlighted: view.side === "b"
            onClicked: {
                view.side = "b";
                view.selected = 0;
            }
        }
        Button {
            text: view.side === "a" ? "A → B" : "B → A"
            onClicked: view.copySide()
        }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignRight
            text: view.t("Имитация · 48 кГц · прием не меняется", "Simulation · 48 kHz · RX unchanged")
        }
    }
    Flow {
        Layout.fillWidth: true
        spacing: 5
        Repeater {
            model: view.chain
            delegate: Button {
                required property int index
                required property var modelData
                text: (modelData.enabled ? "" : "× ") + (index + 1) + " · " + view.types[DSP.types.indexOf(modelData.type)]
                highlighted: index === view.selected
                onClicked: view.selected = index
            }
        }
    }
    RowLayout {
        Button {
            text: "←"
            enabled: view.selected > 0
            onClicked: view.modify("move", -1)
        }
        Button {
            text: "→"
            enabled: view.selected < view.chain.length - 1
            onClicked: view.modify("move", 1)
        }
        Button {
            text: view.entry.enabled ? view.t("Обход", "Bypass") : view.t("Включить", "Enable")
            enabled: view.typeIndex !== 2
            onClicked: view.modify("bypass")
        }
        Button {
            text: view.t("Удалить", "Remove")
            enabled: view.typeIndex !== 2
            onClicked: view.modify("remove")
        }
        ComboBox {
            id: blocks
            Layout.fillWidth: true
            model: view.types.filter((_, i) => i !== 2)
        }
        Button {
            text: view.t("+ Блок", "+ Block")
            enabled: view.chain.length < 12
            onClicked: view.modify("add", DSP.types.filter((_, i) => i !== 2)[blocks.currentIndex])
        }
    }
    RowLayout {
        Label {
            text: view.params[view.typeIndex]
        }
        ComboBox {
            visible: view.typeIndex === 2
            model: DSP.modes
            currentIndex: view.typeIndex === 2 ? view.entry.value : 0
            onActivated: view.modify("set", currentIndex)
        }
        SpinBox {
            visible: view.typeIndex !== 2
            from: view.range[0]
            to: view.range[1]
            editable: true
            value: view.entry.value
            onValueModified: view.modify("set", value)
        }
        Slider {
            visible: view.typeIndex !== 2
            Layout.fillWidth: true
            from: view.range[0]
            to: view.range[1]
            stepSize: 1
            value: view.entry.value
            onMoved: if (!pressed)
                view.modify("set", Math.round(value))
            onPressedChanged: if (!pressed && Math.round(value) !== view.entry.value)
                view.modify("set", Math.round(value))
        }
    }
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 60
        color: "#091323"
        radius: 6
        Canvas {
            id: plot
            anchors.fill: parent
            property var first: view.curveA
            property var second: view.curveB
            onFirstChanged: requestPaint()
            onSecondChanged: requestPaint()
            onPaint: {
                const c = getContext("2d");
                c.clearRect(0, 0, width, height);
                c.fillStyle = "#28394c";
                for (let k = 0; k <= 12; k++)
                    c.fillRect(38 + k * (width - 60) / 12, 0, 1, height - 20);
                c.font = "12px sans-serif";
                for (let k = 0; k <= 4; k++) {
                    const y = 8 + k * (height - 32) / 4;
                    c.fillStyle = "#28394c";
                    c.fillRect(38, y, width - 60, 1);
                    c.fillStyle = "#bacde3";
                    c.fillText(String(12 - 18 * k), 3, y + 4);
                    c.fillText(String(k * 3), 38 + k * (width - 60) / 4, height - 4);
                }
                function draw(line, color) {
                    c.strokeStyle = color;
                    c.lineWidth = 2;
                    c.beginPath();
                    for (let i = 0; i < line.length; i++) {
                        const x = 38 + i * (width - 60) / (line.length - 1), y = 8 + Math.max(0, Math.min(1, (12 - line[i]) / 72)) * (height - 32);
                        if (i)
                            c.lineTo(x, y);
                        else
                            c.moveTo(x, y);
                    }
                    c.stroke();
                }
                draw(first, "#69e7ce");
                draw(second, "#ffbc47");
            }
        }
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        text: view.t("АЧХ фильтра, ручного notch и EQ · дБ / кГц · A бирюзовый, B желтый", "Filter, manual notch and EQ response · dB / kHz · A teal, B yellow")
    }
    RowLayout {
        Label {
            text: view.summary("A", view.a)
            Layout.fillWidth: true
        }
        Label {
            text: view.summary("B", view.b)
            Layout.fillWidth: true
        }
    }
    RowLayout {
        Button {
            text: view.t("Сохранить", "Save")
            onClicked: view.commit()
        }
        Button {
            text: view.t("Импорт JSON", "Import JSON")
            onClicked: view.ownerPanel.exchange("import")
        }
        Button {
            text: view.t("Экспорт JSON", "Export JSON")
            onClicked: view.ownerPanel.exchange("json")
        }
        Label {
            text: view.drafts[view.slot] ? view.t("Есть изменения", "Modified") : ""
        }
    }
}
