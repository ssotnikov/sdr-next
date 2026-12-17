pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Popup {
    id: panel
    objectName: "spectrumSettings"
    property var store
    property var view
    property var analyzer
    property bool canPrepare: true
    property var oldLock:null
    property var oldTop:null
    property double currentHz: 0
    signal prepare(double hz)
    required property string language
    required property var saved
    required property color surface
    required property color ink
    readonly property var names: ["Green Ice", "Arctic Fire", "Amber", "Deep Blue", "Viridis", "Mono"]
    readonly property var defaults: ({
        active: false, autoBoth:false, shift:0, smoothing:0, fillMode:0, transparency:0, glow:0,
        independent:false, waterSpan:1, waterPosition:0.5, tickHz:0, labels:true, trace: 0, water: 1, fill: true, grid: true, reverse: false,
        automatic: true, split: 70, stroke: 1.5, low: -116, high: -66, gamma: 0.8,
        attack: 30, release: 140, speed: 25, stepHz: 100
    })
    property var options: defaults
    property var before: defaults
    function txt(ru, en) { return language === "ru" ? ru : en }
    function edit(key, value) {
        const next = Object.assign({}, options)
        next[key] = value
        options = next
    }
    function restore(data) {
        const result = Object.assign({}, defaults)
        if (!data || data.version !== 1) return result
        for (const k of Object.keys(defaults)) {
            if (typeof data[k] !== typeof defaults[k]) continue
            if (typeof defaults[k] === "boolean") result[k] = data[k]
            else if (Number.isFinite(data[k])) result[k] = data[k]
        }
        for (const r of ranges)
            result[r.key] = Math.max(r.lo, Math.min(r.hi, result[r.key]))
        for (const k of ["trace", "water"])
            if (!Number.isInteger(result[k]) || result[k] < 0 || result[k] >= names.length)
                result[k] = defaults[k]
        if (![10, 100, 1000].includes(result.stepHz)) result.stepHz = 100
        if (![0,100,500,1000,5000,10000,20000,50000,100000].includes(result.tickHz)) result.tickHz=0
        if (![0,1,2].includes(result.fillMode)) result.fillMode=0
        if (![0,1,2,3].includes(result.smoothing)) result.smoothing=0
        result.waterSpan=Math.max(.0005,Math.min(1,result.waterSpan))
        result.waterPosition=Math.max(result.waterSpan/2,Math.min(1-result.waterSpan/2,result.waterPosition))
        result.high = Math.max(result.low + 1, result.high)
        return result
    }
    function serialize() {
        if (saved && saved.version !== undefined && saved.version !== 1) return saved
        return Object.assign({version: 1}, visible ? before : options)
    }
    Component.onCompleted: options = restore(saved)
    function snapshot() {
        before=options
        oldLock=analyzer ? analyzer.locked : null
        oldTop=analyzer ? analyzer.lockedTop : null
    }
    onAboutToShow: { snapshot(); tabs.currentIndex=0 }
    onClosed: {
        options=before
        if(analyzer) {
            analyzer.lockedTop=oldTop
            analyzer.locked=oldLock
        }
    }
    parent: Overlay.overlay
    x: parent ? parent.width - width - 14 : 0
    y: parent ? (parent.height - height) / 2 : 0
    width: 322
    height: parent ? Math.min(670, parent.height - 44) : 570
    padding: 14
    background: Rectangle { radius: 8; color: panel.surface; border.color: "#607789" }
    readonly property var ranges: [
        {key:"shift", label:"SHIFT", lo:-36, hi:36, step:1, unit:" dB"},
        {key:"transparency", label:txt("Прозрачность","Transparency"), lo:0, hi:100, step:1, unit:" %"},
        {key:"glow", label:txt("Свечение","Glow"), lo:0, hi:10, step:1, unit:" px"},
        {key:"split", label:txt("Высота спектра","Spectrum height"), lo:25, hi:80, step:1, unit:" %"},
        {key:"stroke", label:txt("Контур","Outline"), lo:0.5, hi:3, step:0.5, unit:" px"},
        {key:"attack", label:txt("Нарастание","Attack"), lo:0, hi:200, step:5, unit:" ms"},
        {key:"release", label:txt("Спад","Release"), lo:0, hi:500, step:10, unit:" ms"},
        {key:"low", label:txt("Нижний порог","Floor"), lo:-135, hi:-65, step:1, unit:" dBFS"},
        {key:"high", label:txt("Верхний порог","Ceiling"), lo:-100, hi:-25, step:1, unit:" dBFS"},
        {key:"gamma", label:txt("Гамма","Gamma"), lo:0.3, hi:2, step:0.05, unit:""},
        {key:"speed", label:txt("Предел скорости","Row rate limit"), lo:2, hi:30, step:1, unit:txt(" стр/с"," rows/s")}
    ]
    contentItem: ColumnLayout {
        TabBar {
            id: tabs
            Layout.fillWidth:true
            TabButton {text:panel.txt("Спектр","Spectrum")}
            TabButton {text:panel.txt("Частоты","Frequencies");enabled:!!panel.store}
        }
        Loader {
            Layout.fillWidth:true
            Layout.fillHeight:true
            visible:active
            active:panel.visible && tabs.currentIndex===1 && !!panel.store
            sourceComponent: FrequencyPane {
                store:panel.store
                language:panel.language
                currentHz:panel.currentHz
                canPrepare:panel.canPrepare
                onPrepare: hz=>{panel.prepare(hz);panel.close()}
            }
        }
        CheckBox {
            visible:tabs.currentIndex===0
            objectName: "enableSpectrumStyle"
            text: panel.txt("Расширенный спектр", "Enhanced spectrum")
            checked: panel.options.active
            onClicked: panel.edit("active", checked)
        }
        ScrollView {
            id: scroll
            visible:tabs.currentIndex===0
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth - 14
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ColumnLayout {
                width: scroll.contentWidth
                enabled: panel.options.active
                spacing: 5
                Label {text:panel.txt("Диапазон яркости","Brightness range")}
                ComboBox {
                    Layout.fillWidth:true
                    model:["Manual","Auto","Auto Floor"]
                    currentIndex:!panel.options.automatic ? 0 : panel.options.autoBoth ? 1 : 2
                    onActivated:i=>{ panel.edit("automatic",i!==0); panel.edit("autoBoth",i===1) }
                }
                Button {
                    Layout.fillWidth:true
                    enabled:panel.options.automatic && !!panel.analyzer && (panel.view.noiseReady || panel.analyzer.locked!==null)
                    text:panel.analyzer && panel.analyzer.locked!==null ? panel.txt("Обучить заново","Relearn") : "Learn & Lock"
                    onClicked:panel.analyzer.toggleLock()
                }
                Label {
                    text:panel.view ? "MIN "+panel.view.effectiveLow.toFixed(1)+" · MAX "+panel.view.effectiveHigh.toFixed(1)+" dBFS" : ""
                    color:panel.ink
                }
                Label {text:panel.txt("Сглаживание","Smoothing")}
                ComboBox {
                    Layout.fillWidth:true
                    model:panel.txt(["Атака / спад","Без сглаживания","Экспоненциальное","Адаптивное"],["Attack / release","Off","Exponential","Adaptive"])
                    currentIndex:panel.options.smoothing
                    onActivated:i=>panel.edit("smoothing",i)
                }
                Label {text:panel.txt("Заливка","Fill")}
                ComboBox {
                    Layout.fillWidth:true
                    model:panel.txt(["Градиент","По мощности","Сплошная","Только линия"],["Gradient","By power","Solid","Line only"])
                    currentIndex:panel.options.fill ? panel.options.fillMode : 3
                    onActivated:i=>{panel.edit("fill",i!==3);if(i!==3)panel.edit("fillMode",i)}
                }
                Label {text:panel.txt("Деления шкалы, Гц","Axis spacing, Hz")}
                ComboBox {
                    Layout.fillWidth:true
                    model:["Auto","100","500","1000","5000","10000","20000","50000","100000"]
                    currentIndex:panel.options.tickHz ? model.indexOf(String(panel.options.tickHz)) : 0
                    onActivated:i=>panel.edit("tickHz",i ? Number(currentText) : 0)
                }
                CheckBox {
                    text:panel.txt("Отдельный масштаб водопада","Independent waterfall zoom")
                    checked:panel.options.independent
                    onClicked:{
                        if(checked && panel.view) {
                            panel.edit("waterSpan",panel.view.span)
                            panel.edit("waterPosition",panel.view.position)
                        }
                        panel.edit("independent",checked)
                    }
                }
                Label {
                    Layout.fillWidth:true
                    visible:panel.options.independent
                    wrapMode: Text.Wrap
                    text:panel.txt("Ctrl + колесо над водопадом меняет обзор, Shift + мышь сдвигает окно.","Ctrl + wheel over the waterfall zooms. Shift + drag pans.")
                }
                Repeater {
                    model: ["trace", "water"]
                    delegate: RowLayout {
                        id: choice
                        required property string modelData
                        Layout.fillWidth: true
                        Label {
                            text: choice.modelData === "trace" ? panel.txt("Спектр", "Spectrum") : panel.txt("Водопад", "Waterfall")
                            color: panel.ink
                            Layout.fillWidth: true
                        }
                        ComboBox {
                            objectName: choice.modelData + "Style"
                            model: panel.names
                            currentIndex: panel.options[choice.modelData]
                            onActivated: index => panel.edit(choice.modelData, index)
                            Layout.preferredWidth: 150
                        }
                    }
                }
                RowLayout {
                    Label { text: panel.txt("Шаг, Гц","Step, Hz"); color: panel.ink; Layout.fillWidth: true }
                    ComboBox {
                        model: [10,100,1000]
                        currentIndex: [10,100,1000].indexOf(panel.options.stepHz)
                        onActivated: index => panel.edit("stepHz", Number(currentText))
                    }
                }
                Repeater {
                    model: [{key:"grid", name:panel.txt("Сетка","Grid")},
                            {key:"labels", name:panel.txt("Подписи частот","Frequency labels")},
                            {key:"reverse", name:panel.txt("Водопад сверху","Waterfall on top")}]
                    delegate: CheckBox {
                        required property var modelData
                        text: modelData.name
                        checked: panel.options[modelData.key]
                        onClicked: panel.edit(modelData.key, checked)
                    }
                }
                Repeater {
                    model: panel.ranges
                    delegate: ColumnLayout {
                        id: group
                        required property var modelData
                        readonly property string field: modelData.key
                        readonly property bool relative: panel.options.automatic && (field === "low" || field === "high")
                        Layout.fillWidth: true
                        spacing: 0
                        Label {
                            color: panel.ink
                            text: group.modelData.label + "   " +
                                  Number(panel.options[group.field] + (group.relative ? (group.field==="high" && panel.options.autoBoth ? 66 : 110) : 0)).toLocaleString(Qt.locale(panel.language), 'f', group.modelData.step < 1 ? 2 : 0)
                                  + (group.relative ? " dB" : group.modelData.unit)
                        }
                        Slider {
                            Layout.fillWidth: true
                            objectName: "plot_" + group.field
                            Accessible.name: group.modelData.label
                            from: group.field === "high" ? Math.max(group.modelData.lo, panel.options.low + 1) : group.modelData.lo
                            to: group.field === "low" ? Math.min(group.modelData.hi, panel.options.high - 1) : group.modelData.hi
                            stepSize: group.modelData.step
                            value: panel.options[group.field]
                            onMoved: panel.edit(group.field, value)
                        }
                    }
                }
            }
        }
        RowLayout {
            visible:tabs.currentIndex===0
            Button {
                text: panel.txt("Сброс","Reset")
                onClicked: {
                    panel.options=Object.assign({},panel.defaults,{active:true})
                    if(panel.analyzer) {panel.analyzer.locked=null;panel.analyzer.lockedTop=null}
                }
            }
            Button { text: panel.txt("Отмена","Cancel"); onClicked: panel.close() }
            Button {
                objectName: "applySpectrumStyle"
                text: panel.txt("Принять","Apply")
                highlighted: true
                onClicked: { panel.snapshot(); panel.close() }
            }
        }
    }
}
