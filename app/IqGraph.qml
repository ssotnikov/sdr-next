pragma ComponentBehavior: Bound
import QtQuick

Rectangle {
    id: graph
    required property var ownerPanel
    readonly property int tab: ownerPanel.tab
    readonly property var iqValues: ownerPanel.iqValues
    readonly property var result: ownerPanel.result
    readonly property int count: ownerPanel.shown
    readonly property real gain: ownerPanel.gain
    readonly property bool heat: ownerPanel.heat
    readonly property var density: ownerPanel.density
    property real a: 0
    property real b: 1
    color: "#091323"
    clip: true
    onIqValuesChanged: canvas.requestPaint()
    onResultChanged: canvas.requestPaint()
    onGainChanged: canvas.requestPaint()
    onCountChanged: canvas.requestPaint()
    onHeatChanged: canvas.requestPaint()
    onDensityChanged: canvas.requestPaint()
    onTabChanged: canvas.requestPaint()
    function cursors() {
        if (!result)
            return "";
        if (tab === 1)
            return "ΔI " + (2 * width * Math.abs(a - b) / (Math.min(width, height) * gain)).toFixed(3);
        if (tab === 0) {
            const m = Math.round(a * (count - 1)), n = Math.round(b * (count - 1));
            return "A " + (ownerPanel.first + m) + " · B " + (ownerPanel.first + n) + " · Δt " + (1e6 * Math.abs(n - m) / ownerPanel.info.rate).toFixed(2) + " µs · ΔI " + (iqValues[2 * n] - iqValues[2 * m]).toFixed(3) + " · ΔQ " + (iqValues[2 * n + 1] - iqValues[2 * m + 1]).toFixed(3);
        }
        const f = ownerPanel.info;
        return "A " + Number(f.center + (a - .5) * f.rate).toFixed(2) + " · B " + Number(f.center + (b - .5) * f.rate).toFixed(2) + " · Δ " + (Math.abs(b - a) * f.rate).toFixed(2) + " Hz";
    }
    Canvas {
        id: canvas
        anchors.fill: parent
        onPaint: {
            const c = getContext("2d");
            c.clearRect(0, 0, width, height);
            c.fillStyle = "#233852";
            for (let i = 1; i < 20; i++)
                c.fillRect(i * width / 20, 0, 1, height);
            for (let i = 1; i < 10; i++)
                c.fillRect(0, i * height / 10, width, 1);
            if (!graph.result)
                return;
            const iqValues = graph.iqValues, scale = height * .45 * graph.gain;
            if (graph.tab === 1) {
                const side = Math.min(width, height);
                c.fillStyle = "#69e7ce";
                for (let k = 0; k < graph.count; k++) {
                    const x = width / 2 + iqValues[2 * k] * side * .5 * graph.gain;
                    const y = height / 2 - iqValues[2 * k + 1] * side * .5 * graph.gain;
                    c.fillRect(x - 1, y - 1, 2.5, 2.5);
                }
                return;
            }
            if (graph.tab === 0) {
                for (let j = 0; j < 2; j++) {
                    c.strokeStyle = j ? "#ffbb44" : "#69e7ce";
                    c.beginPath();
                    for (let k = 0; k < graph.count; k++) {
                        const x = k * width / (graph.count - 1), y = height / 2 - scale * iqValues[2 * k + j];
                        if (k)
                            c.lineTo(x, y);
                        else
                            c.moveTo(x, y);
                    }
                    c.stroke();
                }
                return;
            }
            const spec = graph.result.spectrum;
            if (graph.heat && graph.density) {
                const d = graph.density;
                for (let i = 0; i < d.grid.length; i++) {
                    if (!d.grid[i])
                        continue;
                    const v = Math.sqrt(d.grid[i] / d.max);
                    c.fillStyle = "rgb(" + Math.round(250 * v) + "," + Math.round(100 + 110 * v) + "," + Math.round(240 - 180 * v) + ")";
                    c.fillRect(i % d.width * width / d.width, Math.floor(i / d.width) * height / d.height, Math.ceil(width / d.width), Math.ceil(height / d.height));
                }
            }
            c.strokeStyle = "#69e7ce";
            c.beginPath();
            for (let k = 0; k < spec.length; k++) {
                const x = width * k / spec.length, y = Math.max(0, -spec[k] * height / 160);
                if (k)
                    c.lineTo(x, y);
                else
                    c.moveTo(x, y);
            }
            c.stroke();
        }
    }
    Rectangle {
        visible: graph.a !== 0 || graph.b !== 1
        x: Math.min(graph.a, graph.b) * graph.width
        width: Math.max(1, Math.abs(graph.a - graph.b) * graph.width)
        height: graph.height
        color: "#21ffbb44"
        border.color: "#ffbb44"
    }
    MouseArea {
        anchors.fill: parent
        function ratio(px) {
            return Math.max(0, Math.min(1, px / width));
        }
        onPressed: mouse => {
            graph.a = ratio(mouse.x);
            graph.b = graph.a;
        }
        onPositionChanged: mouse => {
            if (pressed)
                graph.b = ratio(mouse.x);
        }
        onReleased: mouse => {
            graph.b = ratio(mouse.x);
            if (graph.a !== graph.b && graph.tab >= 2)
                graph.ownerPanel.pickBand(graph.a, graph.b);
        }
    }
}
