pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Antennas.js" as Ant

ColumnLayout {
    id: view
    required property var ownerPanel
    readonly property var profiles: ownerPanel.catalog.profiles
    readonly property var first: profiles[one.currentIndex] || null
    readonly property var second: profiles[two.currentIndex - 1] || null
    readonly property var a: first?.sweep || null
    readonly property var b: second?.sweep || null
    readonly property var curves: [a, b].map(s => s ? s.points.map(p => Ant.measure(p, s.z0)) : [])
    readonly property var all: curves[0].concat(curves[1])
    readonly property real low: all.length ? Math.min(...all.map(p => p.hz)) : 0
    readonly property real high: all.length ? Math.max(...all.map(p => p.hz)) : 1
    property real fraction: .5
    readonly property real hz: low + (high - low) * fraction
    readonly property int kind: selector.currentIndex
    function t(ru, en) {
        return ownerPanel.txt(ru, en);
    }
    function number(n) {
        return n === null ? "—" : Number.isFinite(n) ? n.toFixed(2) : n < 0 ? "−∞" : "∞";
    }
    function describe(label, s) {
        const p = Ant.nearest(s, hz);
        if (!p)
            return label + " · —";
        return label + " · " + p.hz + " Hz · Z₀ " + s.z0 + " Ω · " + t("КСВ ", "SWR ") + number(p.swr) + " · S11 " + number(p.db) + " dB · R " + number(p.r) + " Ω · X " + number(p.x) + " Ω";
    }
    function select(id, secondId) {
        one.currentIndex = profiles.length ? Math.max(0, profiles.findIndex(p => p.id === id)) : -1;
        two.currentIndex = profiles.findIndex(p => p.id === secondId) + 1;
    }
    onCurvesChanged: plot.requestPaint()
    onKindChanged: plot.requestPaint()
    onHzChanged: plot.requestPaint()
    RowLayout {
        ComboBox {
            id: one
            Layout.fillWidth: true
            model: view.profiles.map(p => "A · " + p.name)
        }
        ComboBox {
            id: two
            Layout.fillWidth: true
            model: ["B · —"].concat(view.profiles.map(p => "B · " + p.name))
        }
        ComboBox {
            id: selector
            model: view.t(["КСВ", "S11", "R / X", "Смит"], ["SWR", "S11", "R / X", "Smith"])
        }
        Button {
            text: view.t("Импорт S1P / S2P", "Import S1P / S2P")
            enabled: !!view.first
            onClicked: view.ownerPanel.openSweep(view.first.id)
        }
    }
    Canvas {
        id: plot
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 130
        onPaint: {
            const c = getContext("2d");
            c.fillStyle = "#091323";
            c.fillRect(0, 0, width, height);
            c.font = "12px sans-serif";
            const cx = width / 2, cy = height / 2, radius = Math.max(1, Math.min(cx, cy) - 12);
            function circle(x, y, r) {
                c.beginPath();
                c.arc(x, y, r, 0, Math.PI * 2);
                c.stroke();
            }
            const smith = view.kind === 3;
            const lf = 54, span = width - 72;
            const range = Math.max(50, ...view.all.map(p => Math.max(Math.abs(p.r || 0), Math.abs(p.x || 0))));
            const min = view.kind === 0 ? 1 : view.kind === 1 ? -60 : -range;
            const max = view.kind === 0 ? 10 : view.kind === 1 ? 0 : range;
            function y(v) {
                return 12 + (height - 44) * (1 - Math.max(0, Math.min(1, (v - min) / (max - min))));
            }
            function x(hz) {
                return lf + span * (view.high === view.low ? .5 : (hz - view.low) / (view.high - view.low));
            }
            c.strokeStyle = "#345568";
            c.lineWidth = 1;
            if (smith) {
                c.save();
                circle(cx, cy, radius);
                c.clip();
                c.fillStyle = "#345568";
                c.fillRect(cx - radius, cy, 2 * radius, 1);
                for (const z of [.2, .5, 1, 2, 5]) {
                    circle(cx + radius * z / (1 + z), cy, radius / (1 + z));
                    circle(cx + radius, cy - radius / z, radius / z);
                    circle(cx + radius, cy + radius / z, radius / z);
                }
            } else {
                for (let i = 0; i <= 5; i++) {
                    const v = min + (max - min) * i / 5;
                    c.fillStyle = "#243950";
                    c.fillRect(lf, y(v), span, 1);
                    c.fillRect(lf + span * i / 5, 12, 1, height - 44);
                    c.fillStyle = "#c7dce8";
                    c.fillText(Number(v).toFixed(1), 3, y(v) + 4);
                    c.fillText(((view.low + (view.high - view.low) * i / 5) / 1e6).toFixed(4), lf - 40 + span * i / 5, height - 10);
                }
                c.fillStyle = "#eef7ff";
                c.fillRect(x(view.hz), 12, 1, height - 44);
            }
            for (let i = 0; i < 2; i++) {
                const series = view.curves[i];
                const color = i ? "#ffbb44" : "#69e7ce";
                for (let part = 0; part < (view.kind === 2 ? 2 : 1); part++) {
                    c.strokeStyle = color;
                    c.fillStyle = color;
                    c.lineWidth = part ? 1 : 2.5;
                    c.beginPath();
                    let start = true;
                    for (const p of series) {
                        const v = [p.swr, p.db, part ? p.x : p.r, p.re][view.kind];
                        if (v === null) {
                            start = true;
                            continue;
                        }
                        const px = smith ? cx + p.re * radius : x(p.hz);
                        const py = smith ? cy - p.im * radius : y(v);
                        if (start) {
                            c.moveTo(px, py);
                            start = false;
                        } else
                            c.lineTo(px, py);
                        if (series.length === 1)
                            c.fillRect(px - 3, py - 3, 6, 6);
                    }
                    c.stroke();
                }
                const m = Ant.nearest(i ? view.b : view.a, view.hz);
                if (smith && m)
                    c.fillRect(cx + m.re * radius - 4, cy - m.im * radius - 4, 8, 8);
            }
            if (smith)
                c.restore();
        }
        MouseArea {
            anchors.fill: parent
            enabled: view.kind !== 3
            function setAt(x) {
                view.fraction = Math.max(0, Math.min(1, (x - 54) / (width - 72)));
            }
            onPressed: e => setAt(e.x)
            onPositionChanged: e => {
                if (pressed)
                    setAt(e.x);
            }
        }
        Label {
            anchors.centerIn: parent
            visible: view.all.length === 0
            color: "#edf4fc"
            text: view.t("Выберите антенну и импортируйте измерения", "Select an antenna and import a sweep")
        }
    }
    RowLayout {
        Label {
            text: (view.hz / 1e6).toFixed(6) + " MHz"
        }
        Slider {
            Layout.fillWidth: true
            value: view.fraction
            onMoved: view.fraction = value
        }
        Label {
            text: view.kind === 2 ? view.t("R толще · X тоньше · Ω", "R thick · X thin · Ω") : view.kind === 3 ? "Γ = S11" : view.kind === 1 ? "dB" : "SWR"
        }
    }
    Label {
        Layout.fillWidth: true
        text: view.describe("A", view.a)
        wrapMode: Text.Wrap
    }
    Label {
        Layout.fillWidth: true
        text: view.describe("B", view.b)
        wrapMode: Text.Wrap
    }
}
