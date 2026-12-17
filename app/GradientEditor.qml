pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Appearance.js" as A

ColumnLayout {
    id: root
    objectName: "gradientEditor"
    required property var dialog
    spacing: 6
    property int selected: 0
    property string role: ""
    property real gamma: 1
    readonly property bool mapMode: dialog.layer === 3
    readonly property var points: dialog.points
    readonly property bool fixed: !!dialog.editor?.colors
    readonly property bool movable: !fixed && selected > 0 && selected < points.length - 1
    readonly property var names: Object.keys(dialog.roles)
    readonly property string field: names.includes(role) ? role : names[0] || ""
    readonly property bool alpha: !mapMode && field === "traceFill"
    readonly property string hex: (mapMode ? points[selected]?.color : dialog.roles[field]) || "#000000"
    readonly property var originalPoints: dialog.original?.kind === "color-map" ? A.stops(dialog.original) : []
    readonly property var originalRoles: dialog.original?.variants ? A.colors(dialog.base, dialog.original, dialog.variant) : ({})
    readonly property string originalHex: originalRoles[field] || "#000000"
    readonly property real percent: (points[selected]?.pos || 0) * 100
    function txt(ru, en) {
        return dialog.txt(ru, en);
    }
    function resetSelection() {
        selected = 0;
        role = dialog.layer === 1 ? "traceFill" : "";
        gamma = 1;
    }
    function updateColor(value) {
        if (value.toLowerCase() === hex.toLowerCase())
            return;
        dialog.change(mapMode ? selected : field, value);
    }
    function setByte(index, value) {
        updateColor(A.withChannel(hex, index, value));
    }
    function alter(action, value) {
        selected = dialog.alter(selected, action, value);
    }
    function moveTo(pos) {
        if (!movable)
            return;
        const next = A.dragPosition(points, selected, pos);
        if (next !== null && next !== points[selected].pos)
            alter("move", next);
    }
    component Swatch: Rectangle {
        id: sample
        property var samples: []
        property string solid: "#000000"
        property color backdrop: "#101820"
        color: backdrop
        implicitHeight: 24
        Rectangle {
            anchors.fill: parent
            visible: !sample.samples.length
            color: A.qtHex(sample.solid)
        }
        Canvas {
            id: canvas
            anchors.fill: parent
            visible: sample.samples.length > 0
            onVisibleChanged: if (visible)
                requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                const colors = sample.samples;
                ctx.clearRect(0, 0, width, height);
                for (let i = 0; i < colors.length; ++i) {
                    const left = Math.floor(i * width / colors.length);
                    ctx.fillStyle = colors[i];
                    ctx.fillRect(left, 0, Math.ceil((i + 1) * width / colors.length) - left, height);
                }
            }
        }
        onSamplesChanged: if (canvas)
            canvas.requestPaint()
    }
    RowLayout {
        visible: !root.mapMode
        Label {
            text: root.txt("Роль цвета", "Color role")
        }
        ComboBox {
            objectName: "appearanceRole"
            Layout.fillWidth: true
            model: root.names
            currentIndex: root.names.indexOf(root.field)
            onActivated: i => root.role = root.names[i]
        }
    }
    RowLayout {
        Label {
            Layout.preferredWidth: 100
            text: root.txt("Исходный", "Original")
        }
        Swatch {
            objectName: "originalSample"
            Layout.fillWidth: true
            samples: root.mapMode && root.originalPoints.length ? A.strip(root.originalPoints, 256, root.gamma) : []
            solid: root.originalHex
            backdrop: root.originalRoles.background || "#101820"
        }
    }
    RowLayout {
        Label {
            Layout.preferredWidth: 100
            text: root.txt("Черновик", "Draft")
        }
        Swatch {
            objectName: "draftSample"
            Layout.fillWidth: true
            samples: root.mapMode && root.points.length ? A.strip(root.points, 256, root.gamma) : []
            solid: root.hex
            backdrop: root.dialog.roles.background || "#101820"
        }
    }
    RowLayout {
        visible: root.mapMode
        Label {
            text: root.txt("Проба гаммы", "Preview gamma")
        }
        Slider {
            objectName: "gradientGamma"
            Layout.fillWidth: true
            from: .3
            to: 2
            stepSize: .05
            value: root.gamma
            onMoved: root.gamma = value
            Accessible.name: root.txt("Проба гаммы", "Preview gamma")
        }
        Label {
            text: root.gamma.toFixed(2)
            Layout.preferredWidth: 46
        }
    }
    Item {
        id: rail
        Layout.fillWidth: true
        Layout.leftMargin: 12
        Layout.rightMargin: 12
        implicitHeight: 46
        visible: root.mapMode
        Swatch {
            width: parent.width
            height: 26
            samples: root.points.length ? A.strip(root.points, 256, 1) : []
        }
        Repeater {
            model: root.fixed ? 1 : root.points.length
            delegate: Rectangle {
                required property int index
                readonly property int n: root.fixed ? root.selected : index
                readonly property bool highlighted: n === root.selected
                readonly property var stop: root.points[n]
                x: (stop?.pos || 0) * rail.width - width / 2
                y: 20
                width: 16
                height: 22
                radius: 4
                color: stop?.color || "#000000"
                border.color: highlighted ? "#ffb224" : "white"
                border.width: highlighted ? 3 : 1
                z: highlighted ? 2 : 1
            }
        }
        MouseArea {
            id: pointer
            objectName: "gradientRail"
            anchors.fill: parent
            z: 3
            preventStealing: true
            cursorShape: root.fixed ? Qt.PointingHandCursor : Qt.SizeHorCursor
            property bool moving: false
            onPressed: mouse => {
                const i = A.nearestPoint(root.points, mouse.x / width);
                if (i < 0)
                    return;
                root.selected = i;
                moving = root.movable && Math.abs(mouse.x - root.points[i].pos * width) <= 12;
            }
            onPositionChanged: mouse => {
                if (!pressed)
                    return;
                if (moving)
                    root.moveTo(mouse.x / width);
                else if (root.fixed)
                    root.selected = A.nearestPoint(root.points, mouse.x / width);
            }
            onReleased: moving = false
            onCanceled: moving = false
        }
    }
    RowLayout {
        visible: root.mapMode
        Label {
            text: root.txt("Точка", "Point")
        }
        SpinBox {
            objectName: "gradientIndex"
            from: 1
            to: Math.max(1, root.points.length)
            editable: true
            value: root.selected + 1
            onValueModified: root.selected = value - 1
            Accessible.name: root.txt("Номер точки", "Point number")
        }
        Label {
            text: " / " + root.points.length
        }
        TextField {
            id: positionField
            objectName: "gradientPosition"
            Layout.preferredWidth: 103
            enabled: root.movable
            text: String(Number(root.percent.toFixed(8)))
            Accessible.name: root.txt("Позиция в процентах", "Position in percent")
            onEditingFinished: {
                const value = Number(text.trim().replace(",", "."));
                if (root.movable && text !== String(Number(root.percent.toFixed(8))))
                    root.alter("move", value / 100);
                text = Qt.binding(function () {
                    return String(Number(root.percent.toFixed(8)));
                });
            }
        }
        Label {
            text: "%"
        }
        Item {
            Layout.fillWidth: true
        }
        Button {
            text: root.txt("+ Точка", "+ Point")
            enabled: !root.fixed && root.points.length < 64
            onClicked: root.alter("add", 0)
        }
        Button {
            text: root.txt("Удалить", "Remove")
            enabled: root.movable
            onClicked: root.alter("remove", 0)
        }
        Button {
            text: root.txt("Инверсия", "Reverse")
            onClicked: root.alter("reverse", 0)
        }
    }
    RowLayout {
        Rectangle {
            implicitWidth: 36
            implicitHeight: 30
            color: A.qtHex(root.hex)
            border.color: "#8097a8"
            radius: 4
        }
        TextField {
            id: hexField
            objectName: "gradientHex"
            Accessible.name: "HEX"
            Layout.preferredWidth: 126
            text: root.hex
            selectByMouse: true
            onEditingFinished: {
                root.updateColor(text.trim());
                text = Qt.binding(function () {
                    return root.hex;
                });
            }
        }
        Repeater {
            model: 3
            delegate: RowLayout {
                id: rgb
                required property int index
                Label {
                    text: "RGB"[rgb.index]
                }
                SpinBox {
                    objectName: "gradient" + "RGB"[rgb.index]
                    Layout.fillWidth: true
                    Layout.minimumWidth: 95
                    from: 0
                    to: 255
                    editable: true
                    value: A.channel(root.hex, rgb.index)
                    Accessible.name: "RGB"[rgb.index]
                    onValueModified: root.setByte(rgb.index, value)
                }
            }
        }
    }
    RowLayout {
        visible: root.alpha
        Label {
            text: root.txt("Непрозрачность", "Opacity")
        }
        Slider {
            objectName: "gradientAlpha"
            Layout.fillWidth: true
            from: 0
            to: 255
            stepSize: 1
            value: root.hex.length === 9 ? A.channel(root.hex, 3) : 255
            onMoved: root.setByte(3, Math.round(value))
            Accessible.name: root.txt("Непрозрачность", "Opacity")
        }
        Label {
            text: Math.round((root.hex.length === 9 ? A.channel(root.hex, 3) : 255) * 100 / 255) + "%"
        }
    }
    RowLayout {
        Label {
            Layout.fillWidth: true
            elide: Text.ElideRight
            text: root.mapMode ? (root.fixed ? root.txt("Равномерная сетка · выберите цвет по номеру", "Fixed spacing · select a color by number") : root.txt("Перетащите точку или введите позицию.", "Drag a stop or enter its position.")) : (root.alpha ? "RGBA · #RRGGBBAA" : "RGB · #RRGGBB")
        }
        Button {
            objectName: "gradientRestore"
            text: root.txt("Вернуть исходный", "Restore original")
            onClicked: root.dialog.restoreOriginal()
        }
    }
}
