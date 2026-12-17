pragma ComponentBehavior: Bound
import QtQuick
import "Replay.js" as Replay
import "SpectrumLab.js" as Lab

Rectangle {
    id: graph
    required property var ownerPanel
    readonly property var frame: ownerPanel.frame
    readonly property var rows: ownerPanel.rows
    readonly property int tab: ownerPanel.tab
    readonly property int bin: ownerPanel.bin
    readonly property var audio: ownerPanel.audio
    readonly property var refs: ownerPanel.refs
    readonly property var reference: ownerPanel.reference
    readonly property var area: ownerPanel.area
    readonly property real topHeight: tab === 2 ? height : height * .52
    color: "#091323"
    clip: true
    function draw() {
        plot.requestPaint();
        if (tab === 0)
            water.requestPaint();
    }
    onFrameChanged: draw()
    onTabChanged: draw()
    onAudioChanged: draw()
    onRefsChanged: draw()
    onReferenceChanged: draw()
    onRowsChanged: if (!ownerPanel.paused)
        draw()
    function save(url) {
        if (!water.grabToImage(result => ownerPanel.savedImage(url, result.image)))
            ownerPanel.error = "write";
    }
    Canvas {
        id: plot
        anchors.fill: parent
        onPaint: {
            const c = getContext("2d");
            c.clearRect(0, 0, width, height);
            c.strokeStyle = "#263853";
            c.beginPath();
            for (let i = 1; i < 10; i++) {
                c.moveTo(i * width / 10, 0);
                c.lineTo(i * width / 10, height);
            }
            for (let i = 1; i < 4; i++) {
                c.moveTo(0, i * graph.topHeight / 4);
                c.lineTo(width, i * graph.topHeight / 4);
            }
            c.stroke();
            function curve(data, color, y, h, low, high, times) {
                if (!data || !data.length)
                    return;
                c.strokeStyle = color;
                c.lineWidth = 1.3;
                c.beginPath();
                for (let i = 0; i < data.length; i++) {
                    const px = times ? width * (times[i].us - times[0].us) / Math.max(1, times[times.length - 1].us - times[0].us) : i * width / Math.max(1, data.length - 1);
                    const py = y + h * (1 - Math.max(0, Math.min(1, (data[i] - low) / (high - low))));
                    if (i)
                        c.lineTo(px, py);
                    else
                        c.moveTo(px, py);
                }
                c.stroke();
            }
            if (graph.tab === 2) {
                curve(graph.audio, "#69e7ce", 0, height, -160, 0);
                return;
            }
            if (!graph.frame)
                return;
            if (graph.tab === 1) {
                const colors = ["#ffbc47", "#bb92ff", "#ef8297", "#80afff"];
                graph.refs.forEach((r, i) => {
                    if (Replay.same(graph.frame, r))
                        curve(r.data, colors[i], 0, graph.topHeight, -160, 0);
                });
                if (Replay.same(graph.frame, graph.reference)) {
                    c.fillStyle = "#48566a";
                    c.fillRect(0, height * .64, width, 1);
                    curve(Lab.compare(graph.frame, graph.reference, Replay.same), "#ffbc47", height * .53, height * .22, -60, 60);
                }
                curve(Lab.trace(graph.rows, graph.bin).map(v => v.db), "#6bc4ff", height * .76, height * .24, -160, 0, graph.rows);
            }
            curve(graph.frame.data, "#69e7ce", 0, graph.topHeight, -160, 0);
        }
    }
    onBinChanged: if (tab === 1)
        plot.requestPaint()
    Canvas {
        id: water
        property var cache: new Map()
        objectName: "replayWaterfall"
        visible: graph.tab === 0
        y: graph.topHeight
        width: graph.width
        height: graph.height - y
        onPaint: {
            const c = getContext("2d");
            c.fillStyle = "#091323";
            c.fillRect(0, 0, width, height);
            const rows = graph.rows;
            if (!rows.length) {
                cache.clear();
                return;
            }
            const next = new Map();
            const n = Math.min(96, rows.length), m = 384;
            const palette = ["#0c1731", "#14235b", "#214194", "#2865c2", "#2799be", "#45c6b5", "#acdd67", "#ffd34b", "#ff8240", "#fff7d9"];
            const bottom = rows[0].us, top = rows[rows.length - 1].us;
            for (let j = 0; j < n; j++) {
                const data = rows[Replay.nearest(rows, top - (top - bottom) * j / Math.max(1, n - 1))].data;
                let colors = cache.get(data);
                if (!colors) {
                    colors = [];
                    for (let i = 0; i < m; i++) {
                        let v = -Infinity;
                        for (let k = Math.floor(i * data.length / m); k < Math.floor((i + 1) * data.length / m); k++)
                            v = Math.max(v, data[k]);
                        colors.push(palette[Math.max(0, Math.min(9, Math.floor((v + 130) / 10)))]);
                    }
                }
                next.set(data, colors);
                for (let i = 0; i < m; ) {
                    let end = i + 1;
                    while (end < m && colors[end] === colors[i])
                        ++end;
                    c.fillStyle = colors[i];
                    c.fillRect(i * width / m, j * height / n, Math.ceil((end - i) * width / m), Math.ceil(height / n));
                    i = end;
                }
            }
            cache = next;
        }
    }
    Rectangle {
        visible: graph.tab === 0 && !!graph.area
        color: "#33ffbf47"
        border.color: "#ffbf47"
        x: graph.area ? graph.area.low * graph.width / 2048 : 0
        width: graph.area ? (graph.area.high - graph.area.low + 1) * graph.width / 2048 : 0
        y: graph.area ? water.y + water.height * graph.ownerPanel.fraction(graph.area.last) : 0
        height: graph.area ? Math.max(2, water.height * (graph.ownerPanel.fraction(graph.area.first) - graph.ownerPanel.fraction(graph.area.last))) : 0
    }
    Rectangle {
        visible: graph.tab === 0 && !!graph.frame
        width: graph.width
        height: 1
        color: "#ffbd54"
        y: water.y + water.height * graph.ownerPanel.fraction(graph.ownerPanel.index)
    }
    Rectangle {
        width: 1
        height: parent.height
        color: "#dcefff"
        x: (parent.width - 1) * graph.ownerPanel.cursor
    }
    MouseArea {
        anchors.fill: parent
        property bool selecting: false
        property real startX: 0
        property double startTime: 0
        function ratio(px) {
            return Math.max(0, Math.min(1, px / width));
        }
        function time(py) {
            return graph.ownerPanel.atFraction(Math.max(0, Math.min(1, (py - water.y) / water.height)));
        }
        onPressed: mouse => {
            graph.ownerPanel.cursor = ratio(mouse.x);
            selecting = graph.tab === 0 && graph.rows.length > 0 && mouse.y >= water.y;
            if (selecting) {
                startX = ratio(mouse.x);
                startTime = time(mouse.y);
                graph.ownerPanel.seek(startTime);
            }
        }
        onPositionChanged: mouse => {
            if (!pressed)
                return;
            graph.ownerPanel.cursor = ratio(mouse.x);
            if (selecting)
                graph.ownerPanel.selectArea(startTime, time(mouse.y), startX, ratio(mouse.x));
        }
        onReleased: selecting = false
    }
}
