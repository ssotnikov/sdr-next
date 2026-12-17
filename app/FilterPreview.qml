pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import "Tuning.js" as T

Item {
    id: preview
    required property var settings
    required property real startHz
    required property real spanHz
    required property real carrierHz
    required property string language
    required property color tint
    required property bool editable
    signal commit(var candidate)
    property var draft: null
    readonly property var limits: T.bounds(draft || settings)
    readonly property real leftX: (carrierHz + limits[0] - startHz) * width / spanHz
    readonly property real rightX: (carrierHz + limits[1] - startHz) * width / spanHz
    readonly property string caption: (language === "ru" ? "Макет " : "Preview ") + settings.shape + " · " + (limits[1] - limits[0]) + (language === "ru" ? " Гц" : " Hz")
    clip: true
    Rectangle {
        x: preview.leftX
        width: preview.rightX - preview.leftX
        height: preview.height
        color: preview.tint
        opacity: preview.settings.alpha / 100
    }
    Label {
        visible: preview.rightX >= 0 && preview.leftX < preview.width
        x: Math.max(0, Math.min(preview.width - width, preview.leftX))
        y: Math.max(0, preview.height - height - 2)
        text: preview.caption
        color: preview.tint
        background: Rectangle {
            color: "#df0d1826"
        }
    }
    Repeater {
        model: 2
        delegate: Rectangle {
            id: edge
            required property int index
            x: (index ? preview.rightX : preview.leftX) - 1
            color: preview.tint
            width: 2
            height: preview.height
            MouseArea {
                id: handle
                enabled: preview.editable
                width: 14
                anchors.horizontalCenter: parent.horizontalCenter
                height: preview.rightX - preview.leftX < 16 ? preview.height / 2 : preview.height
                y: edge.index ? preview.height - height : 0
                hoverEnabled: true
                preventStealing: true
                cursorShape: Qt.SizeHorCursor
                ToolTip.visible: containsMouse || pressed
                ToolTip.text: preview.caption
                onPositionChanged: mouse => {
                    if (!pressed || !preview.width)
                        return;
                    const x = mapToItem(preview, mouse.x, mouse.y).x;
                    const hz = preview.startHz + x / preview.width * preview.spanHz - preview.carrierHz;
                    preview.draft = T.drag(preview.settings, edge.index, hz);
                }
                onReleased: {
                    if (preview.draft)
                        preview.commit(preview.draft);
                    preview.draft = null;
                }
                onCanceled: preview.draft = null
            }
        }
    }
}
