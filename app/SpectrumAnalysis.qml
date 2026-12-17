pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "SpectrumMath.js" as MathRF

Item {
    id: tools
    implicitHeight: controlRows.implicitHeight
    objectName: "analysisTools"
    required property var plot
    required property var chart
    required property var view
    required property string language
    property bool opened: false
    visible: opened && plot.enhanced
    property int selected: 0
    property var markers: [null, null]
    property var frame: null
    property var history: MathRF.history()
    property var locked: null
    property var lockedTop: null
    function toggleLock() {
        if (locked === null) {
            if (!view.noiseReady)
                return;
            lockedTop = view.noiseTop;
            locked = view.noiseFloor;
        } else {
            view.relearn();
            locked = null;
            lockedTop = null;
        }
    }
    readonly property int average: avg.checked ? samples.value : 0
    readonly property int duration: peaks.checked ? hold.value : -1
    readonly property bool drawing: visible && (average > 0 || duration >= 0)
    readonly property var a: MathRF.measure(frame, markers[0], 0)
    readonly property var b: MathRF.measure(frame, markers[1], 0)
    readonly property string report: description("A", a) + "    " + description("B", b) + "    Δ B−A " + (a && b ? (b.hz - a.hz).toFixed(1) + " Hz  " + (b.db - a.db).toFixed(1) + " dB" : "—")
    function txt(ru, en) {
        return language === "ru" ? ru : en;
    }
    function description(name, value) {
        return name + " " + (value ? (value.hz / 1e6).toFixed(6) + " MHz  " + value.db.toFixed(1) + " dBFS" : "—");
    }
    function clearCurves() {
        history = MathRF.history();
        if (curves)
            curves.requestPaint();
    }
    function invalidate() {
        frame = null;
        clearCurves();
    }
    function receive(data, us, center, rate) {
        if (!visible || view.paused || data.length !== 2048 || !(rate > 0))
            return;
        if (frame && (frame.center !== center || frame.rate !== rate || us < frame.us))
            clearCurves();
        const raw = Array.from(data);
        frame = {
            data: raw,
            us: us,
            center: center,
            rate: rate
        };
        if (drawing) {
            MathRF.advance(history, raw, us, average, duration, decay.value);
            curves.requestPaint();
        }
    }
    function setMarker(hz) {
        const updated = markers.slice();
        updated[selected - 1] = hz;
        markers = updated;
    }
    function place(fraction, globalPeak, water) {
        if (!visible || !selected || !frame)
            return;
        const left = water ? plot.waterLeft : plot.leftHz;
        const span = water ? plot.waterWidth : plot.widthHz;
        const hz = left + Math.max(0, Math.min(.99999999, fraction)) * span;
        const value = MathRF.measure(frame, hz, globalPeak ? frame.data.length : snap.checked ? 4 : 0, globalPeak || snap.checked ? left : undefined, globalPeak || snap.checked ? left + span : undefined);
        if (value)
            setMarker(value.hz);
    }
    onVisibleChanged: {
        if (!visible) {
            selected = 0;
            invalidate();
        }
    }
    onAverageChanged: clearCurves()
    onDurationChanged: clearCurves()
    Connections {
        target: tools.view
        function onViewChanged() {
            if (tools.view.paused)
                tools.history.last = 0;
            if (tools.drawing)
                curves.requestPaint();
        }
    }
    Connections {
        target: tools.plot
        function onCenterHzChanged() {
            tools.invalidate();
        }
        function onRateHzChanged() {
            tools.invalidate();
        }
    }
    ColumnLayout {
        id: controlRows
        width: parent.width
        RowLayout {
            Layout.fillWidth: true
            Repeater {
                model: ["A", "B"]
                delegate: Button {
                    required property int index
                    required property string modelData
                    text: modelData
                    Layout.preferredWidth: 36
                    highlighted: tools.selected === index + 1
                    onClicked: tools.selected = highlighted ? 0 : index + 1
                }
            }
            CheckBox {
                id: snap
                text: tools.txt("К пику", "Snap")
            }
            Button {
                text: tools.txt("Макс.", "Max")
                enabled: tools.selected > 0 && !!tools.frame
                onClicked: tools.place(.5, true)
            }
            Button {
                text: "→ VFO"
                enabled: tools.plot.canEdit && (tools.selected === 1 ? !!tools.a : tools.selected === 2 && !!tools.b)
                onClicked: tools.plot.prepareOffset((tools.selected === 1 ? tools.a : tools.b).hz - tools.plot.centerHz)
            }
            Button {
                text: "×"
                Layout.preferredWidth: 36
                enabled: tools.selected > 0
                onClicked: tools.setMarker(null)
                Accessible.name: tools.txt("Удалить маркер", "Remove marker")
            }
            Button {
                text: tools.txt("Копия", "Copy")
                onClicked: {
                    readout.selectAll();
                    readout.copy();
                    readout.deselect();
                }
            }
            Item {
                Layout.fillWidth: true
            }
            Button {
                enabled: tools.plot.styleData.automatic && (tools.view.noiseReady || tools.locked !== null)
                text: tools.locked === null ? tools.txt("Фиксировать", "Lock") : tools.txt("Обучить", "Learn")
                highlighted: tools.locked !== null && tools.plot.styleData.automatic
                onClicked: tools.toggleLock()
            }
        }
        TextField {
            id: readout
            objectName: "markerReadings"
            Layout.fillWidth: true
            readOnly: true
            selectByMouse: true
            text: tools.report
            font.pixelSize: 12
        }
        RowLayout {
            Layout.fillWidth: true
            CheckBox {
                id: peaks
                text: tools.txt("Пики", "Peaks")
                palette.windowText: "#e8a23c"
            }
            SpinBox {
                id: hold
                from: 0
                to: 120
                value: 4
                enabled: peaks.checked
                textFromValue: function (v) {
                    return v === 0 ? "∞" : v + tools.txt(" с", " s");
                }
                Accessible.name: tools.txt("Удержание", "Hold")
            }
            Label {
                text: tools.txt("дБ/с", "dB/s")
            }
            SpinBox {
                id: decay
                from: 0
                to: 60
                value: 6
                enabled: tools.duration > 0
                Accessible.name: tools.txt("Спад", "Decay")
            }
            CheckBox {
                id: avg
                text: tools.txt("Среднее", "Mean")
                palette.windowText: "#32b8c5"
            }
            SpinBox {
                id: samples
                from: 2
                to: 64
                value: 8
                enabled: avg.checked
                Accessible.name: tools.txt("Окно в кадрах", "Window in frames")
            }
            Item {
                Layout.fillWidth: true
            }
            Button {
                text: tools.txt("Сброс", "Reset")
                onClicked: tools.clearCurves()
            }
        }
    }
    readonly property Canvas curveOverlay: Canvas {
        id: curves
        parent: tools.chart
        visible: tools.drawing
        width: tools.chart.width
        height: tools.chart.plotHeight
        y: tools.chart.plotTop
        z: 1
        onVisibleChanged: if (visible)
            requestPaint()
        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            function draw(values, color) {
                ctx.beginPath();
                ctx.strokeStyle = color;
                ctx.lineWidth = 1.5;
                let connected = false;
                for (let i = 0; i < values.length; i++) {
                    const x = ((i / values.length - tools.view.position) / tools.view.span + .5) * width;
                    const y = Math.max(0, Math.min(1, -values[i] / 120)) * height;
                    if (!Number.isFinite(y)) {
                        connected = false;
                        continue;
                    }
                    if (connected)
                        ctx.lineTo(x, y);
                    else
                        ctx.moveTo(x, y);
                    connected = true;
                }
                ctx.stroke();
            }
            if (tools.duration >= 0)
                draw(tools.history.peak, "#e8a23c");
            if (tools.average)
                draw(tools.history.mean, "#32b8c5");
        }
    }
    readonly property Item markerOverlay: Item {
        parent: tools.chart
        anchors.fill: parent
        visible: tools.visible
        z: 2
        Repeater {
            model: 4
            delegate: Rectangle {
                id: marker
                required property int index
                readonly property bool water: index >= 2
                readonly property var hz: tools.markers[index % 2]
                visible: hz !== null && x >= 0 && x < tools.chart.width
                x: (hz - (water ? tools.plot.waterLeft : tools.plot.leftHz)) / (water ? tools.plot.waterWidth : tools.plot.widthHz) * tools.chart.width
                width: 2
                height: water ? tools.chart.waterHeight : tools.chart.plotHeight
                y: water ? tools.chart.waterTop : tools.chart.plotTop
                color: index % 2 === 0 ? "#ffbd54" : "#5ce2ff"
                Label {
                    text: marker.index === 0 ? " A " : " B "
                    color: "#101820"
                    background: Rectangle {
                        color: marker.color
                    }
                    x: marker.x + width > tools.chart.width ? -width : 0
                    visible: !marker.water
                    y: marker.index * height
                }
            }
        }
    }
}
