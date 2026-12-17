pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "SpotMap.js" as Spots
import "SwlLog.js" as SWL
import "Land.js" as Land

ColumnLayout {
    id: view
    objectName: "spotView"
    required property var ownerPanel
    required property bool scaleOnly
    property double now: Date.now()
    property var demo: []
    property int selected: 0
    property real zoom: 1
    property real lon: 0
    property real lat: 0
    readonly property var origin: locate(home.text)
    readonly property var all: source.currentIndex === 1 ? demo : Spots.fromLog(ownerPanel.journal)
    readonly property var bands: Array.from(new Set(all.map(v => v.band).filter(Boolean))).sort()
    readonly property var modes: Array.from(new Set(all.map(v => v.mode).filter(Boolean))).sort()
    readonly property var rows: Spots.filter(all, bands[band.currentIndex - 1], modes[mode.currentIndex - 1], [0, 5, 15, 30, 60, 1440][age.currentIndex], now)
    readonly property var current: rows[selected] || null
    readonly property var range: Spots.bounds(rows)
    readonly property var route: origin && current && locate(current.grid) ? SWL.route(home.text, current.grid) : null
    function t(ru, en) {
        return ownerPanel.txt(ru, en);
    }
    function locate(s) {
        try {
            return SWL.locator(s);
        } catch (e) {
            return null;
        }
    }
    function project(p) {
        return Spots.project(p, world.width, world.height, zoom, lon, lat);
    }
    function center(x, y) {
        lon = Math.max(-180 + 180 / zoom, Math.min(180 - 180 / zoom, x));
        lat = Math.max(-90 + 90 / zoom, Math.min(90 - 90 / zoom, y));
    }
    function magnify(step) {
        zoom = Math.max(1, Math.min(12, zoom * step));
        center(lon, lat);
    }
    function reload() {
        now = Date.now();
        demo = Spots.demo(now);
        home.text = ownerPanel.catalog.home || ownerPanel.journal.find(r => r.home)?.home || "";
        world.requestPaint();
    }
    function point(i) {
        const row = rows[i];
        if (scaleOnly)
            return {
                x: world.width * (row.hz - range.low) / range.span,
                y: 26 + (i % Math.max(1, Math.floor((world.height - 42) / 35))) * 35
            };
        const p = locate(row.grid);
        return p ? project(p) : null;
    }
    onRowsChanged: {
        if (selected >= rows.length)
            selected = 0;
        world.requestPaint();
    }
    onSelectedChanged: world.requestPaint()
    onOriginChanged: world.requestPaint()
    onScaleOnlyChanged: world.requestPaint()
    onZoomChanged: world.requestPaint()
    onLonChanged: world.requestPaint()
    onLatChanged: world.requestPaint()
    Timer {
        running: view.ownerPanel.visible && view.visible
        repeat: true
        interval: 10000
        onTriggered: {
            const previous = view.current;
            const stamp = Date.now();
            if (source.currentIndex === 1 && view.demo.length && stamp - Math.max(...view.demo.map(s => s.time)) >= 30000) {
                const oldest = Math.min(...view.demo.map(s => s.time));
                view.demo = view.demo.map(s => s.time === oldest ? Object.assign({}, s, {
                        time: stamp
                    }) : s);
            }
            view.now = stamp;
            if (previous) {
                const index = view.rows.findIndex(s => s === previous || (s.name === previous.name && s.hz === previous.hz && s.grid === previous.grid && s.time === previous.time));
                view.selected = Math.max(0, index);
            }
        }
    }
    RowLayout {
        ComboBox {
            id: source
            model: view.t(["SWL", "Демо"], ["SWL", "Demo"])
            onActivated: {
                band.currentIndex = 0;
                mode.currentIndex = 0;
                view.demo = Spots.demo(Date.now());
                view.now = Date.now();
            }
        }
        TextField {
            id: home
            objectName: "homeLocator"
            Layout.preferredWidth: 105
            maximumLength: 8
            placeholderText: view.t("Локатор", "Locator")
            onEditingFinished: view.ownerPanel.saveHome(text)
        }
        ComboBox {
            id: band
            Layout.fillWidth: true
            model: [view.t("Диапазон", "Band")].concat(view.bands)
        }
        ComboBox {
            id: mode
            Layout.fillWidth: true
            model: [view.t("Режим", "Mode")].concat(view.modes)
        }
        ComboBox {
            id: age
            model: view.t(["Все", "5 мин", "15 мин", "30 мин", "1 ч", "24 ч"], ["All", "5 min", "15 min", "30 min", "1 h", "24 h"])
        }
        CheckBox {
            id: grid
            visible: !view.scaleOnly
            checked: true
            text: view.t("Сетка", "Grid")
            onToggled: world.requestPaint()
        }
        ToolButton {
            text: "+"
            visible: !view.scaleOnly
            onClicked: view.magnify(1.5)
        }
        ToolButton {
            text: "−"
            visible: !view.scaleOnly
            onClicked: view.magnify(1 / 1.5)
        }
    }
    Canvas {
        id: world
        objectName: "worldMap"
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 130
        function line(c, x, y, u, v) {
            c.beginPath();
            c.moveTo(x, y);
            c.lineTo(u, v);
            c.stroke();
        }
        onPaint: {
            const c = getContext("2d");
            c.fillStyle = "#091323";
            c.fillRect(0, 0, width, height);
            c.font = "12px sans-serif";
            c.lineWidth = 1;
            if (!view.scaleOnly) {
                c.fillStyle = "#224e60";
                for (const r of Land.rings) {
                    c.beginPath();
                    for (let i = 0; i < r.length; i += 2) {
                        const p = view.project({
                            lon: r[i],
                            lat: r[i + 1]
                        });
                        if (i)
                            c.lineTo(p.x, p.y);
                        else
                            c.moveTo(p.x, p.y);
                    }
                    c.closePath();
                    c.fill();
                }
                if (grid.checked) {
                    c.strokeStyle = "#345568";
                    const step = view.zoom >= 5 ? 1 : 10;
                    for (let x = -180; x < 180; x += step * 2) {
                        const px = view.project({
                            lon: x,
                            lat: 0
                        }).x;
                        line(c, px, 0, px, height);
                    }
                    for (let y = -90; y < 90; y += step) {
                        const py = view.project({
                            lon: 0,
                            lat: y
                        }).y;
                        line(c, 0, py, width, py);
                    }
                    c.fillStyle = "#89a5b8";
                    for (let i = 0; i < 18; i++)
                        for (let j = 0; j < 18; j++) {
                            const p = view.project({
                                lon: i * 20 - 179,
                                lat: j * 10 - 81
                            });
                            if (p.x >= 0 && p.x < width && p.y >= 0 && p.y < height)
                                c.fillText(String.fromCharCode(65 + i, 65 + j), p.x, p.y + 9);
                        }
                }
                if (view.origin) {
                    const p = view.project(view.origin);
                    if (view.route) {
                        const path = Spots.route(view.origin, view.locate(view.current.grid));
                        c.strokeStyle = "#ffba48";
                        c.lineWidth = 2;
                        for (let i = 1; i < path.length; i++) {
                            if (Math.abs(path[i - 1].lon - path[i].lon) > 180)
                                continue;
                            const a = view.project(path[i - 1]), b = view.project(path[i]);
                            line(c, a.x, a.y, b.x, b.y);
                        }
                    }
                    c.fillStyle = "#ffffff";
                    c.fillRect(p.x - 5, p.y - 5, 10, 10);
                }
            } else {
                c.strokeStyle = "#31475c";
                c.fillStyle = "#b9cada";
                for (let i = 0; i <= 8; i++) {
                    const x = i * width / 8;
                    line(c, x, 0, x, height - 22);
                    c.fillText(((view.range.low + view.range.span * i / 8) / 1000).toFixed(2), Math.min(width - 72, x + 3), height - 6);
                }
            }
            for (let i = 0; i < view.rows.length; i++) {
                const p = view.point(i);
                if (!p)
                    continue;
                const s = view.rows[i];
                c.fillStyle = i === view.selected ? "#ffba48" : "#76e4cf";
                c.strokeStyle = i === view.selected ? "#ffba48" : "#31545b";
                if (view.scaleOnly)
                    line(c, p.x, p.y, p.x, height - 24);
                c.fillRect(p.x - 4, p.y - 4, 8, 8);
                c.fillText(s.name.slice(0, 18), p.x + 6, p.y - 4);
            }
        }
        MouseArea {
            anchors.fill: parent
            property real px: 0
            property real py: 0
            property bool moved: false
            onPressed: m => {
                px = m.x;
                py = m.y;
                moved = false;
            }
            onPositionChanged: m => {
                if (!pressed || view.scaleOnly)
                    return;
                if (Math.abs(m.x - px) + Math.abs(m.y - py) > 3)
                    moved = true;
                if (moved) {
                    view.center(view.lon - (m.x - px) * 360 / width / view.zoom, view.lat + (m.y - py) * 180 / height / view.zoom);
                    px = m.x;
                    py = m.y;
                }
            }
            onClicked: m => {
                if (moved)
                    return;
                let best = 20;
                for (let i = 0; i < view.rows.length; i++) {
                    const p = view.point(i);
                    if (!p)
                        continue;
                    const d = Math.hypot(p.x - m.x, p.y - m.y);
                    if (d < best) {
                        best = d;
                        view.selected = i;
                    }
                }
            }
            onWheel: w => {
                if (!view.scaleOnly)
                    view.magnify(w.angleDelta.y > 0 ? 1.25 : .8);
            }
        }
    }
    RowLayout {
        ComboBox {
            objectName: "mapSpot"
            Layout.fillWidth: true
            model: view.rows.map(s => s.name + " · " + s.hz + " Hz · " + s.mode + " · " + s.grid)
            currentIndex: view.selected < view.rows.length ? view.selected : -1
            onActivated: view.selected = currentIndex
        }
        Label {
            text: view.route ? view.route.km.toFixed(1) + " km · " + (view.route.azimuth === null ? "—" : view.route.azimuth.toFixed(1) + "°") : "—"
        }
        Button {
            text: view.t("Подготовить частоту", "Prepare frequency")
            enabled: !!view.current
            onClicked: view.ownerPanel.prepare(view.current.hz)
        }
    }
    Label {
        Layout.fillWidth: true
        elide: Text.ElideRight
        textFormat: Text.PlainText
        text: (view.scaleOnly ? "kHz" : "Natural Earth") + " · " + view.rows.length + " · " + (view.current ? new Date(view.current.time).toISOString() + " · " + (view.current.antenna || "—") + " · SNR " + (view.current.snr || "—") + (view.current.grid ? "" : view.t(" · Нет локатора", " · No locator")) : view.t("Нет наблюдений. Можно выбрать демо.", "No observations. Try demo."))
    }
}
