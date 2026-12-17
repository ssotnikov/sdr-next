import QtQuick

Item {
    id: indicator
    required property real startHz
    required property real spanHz
    required property real carrierHz
    required property real lowerHz
    required property real upperHz
    required property color tint
    property real fillOpacity: 0.18
    readonly property real cursorX: (carrierHz - startHz) * width / Math.max(1, spanHz)
    clip: true
    Rectangle {
        objectName: "passband"
        x: indicator.cursorX + indicator.lowerHz * indicator.width / Math.max(1, indicator.spanHz)
        width: Math.max(0, indicator.upperHz - indicator.lowerHz) * indicator.width / Math.max(1, indicator.spanHz)
        height: parent.height
        color: indicator.tint
        opacity: indicator.fillOpacity
    }
    Rectangle {
        x: Math.round(indicator.cursorX) - 1
        height: parent.height
        width: 2
        color: indicator.tint
    }
}
