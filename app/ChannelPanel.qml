pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "ChannelBank.js" as Bank

Popup {
    id: panel
    objectName: "channelPanel"
    required property var host
    required property var controller
    required property double currentHz
    required property var translator
    readonly property var state: controller.run
    property int editing: 0
    property string tint: ""
    property string message: ""
    parent: Overlay.overlay
    width: Math.min(370, host.width - 24)
    height: Math.min(690, host.height - 30)
    x: host.width - width - 12
    y: (host.height - height) / 2
    focus: true
    closePolicy: Popup.CloseOnEscape
    function txt(ru, en) {
        return host.language === "ru" ? ru : en;
    }
    function reason(code) {
        if (!code)
            return "";
        const messages = {
            offline: txt("Сначала запустите прием", "Start reception first"),
            empty: txt("Нет частот для сканирования", "No scan targets"),
            limit: txt("Лимит 8 каналов или 4096 точек диапазона", "Limit of 8 channels or 4096 range points"),
            outside: txt("Все частоты вне FFT", "All targets outside FFT"),
            grid: txt("Прием остановлен или изменилась сетка FFT", "Reception stopped or FFT grid changed"),
            rate: txt("Недостаточная частота дискретизации", "Sample rate too low"),
            missing: txt("Канал удален", "Channel removed")
        };
        return messages[code] || translator.explain(code);
    }
    function loadChannel(c) {
        editing = c ? c.id : 0;
        hz.text = String(c ? c.hz : Math.round(currentHz));
        demod.currentIndex = c ? Bank.modes.indexOf(c.mode) : 0;
        bandwidth.text = String(c ? c.width : Bank.widths[0]);
        volume.value = c ? c.volume : 70;
        mute.checked = c ? c.mute : false;
        tint = c ? c.color : Bank.colors.find(v => !controller.bank.channels.some(row => row.color === v)) || Bank.colors[0];
        message = "";
    }
    function pick(id) {
        controller.select(id);
        tabs.currentIndex = 0;
        loadChannel(controller.selected);
        if (!visible)
            open();
    }
    function updateChannel(remove) {
        const error = controller.edit(editing, remove ? null : {
            hz: Number(hz.text),
            mode: demod.currentText,
            width: Number(bandwidth.text),
            volume: Math.round(volume.value),
            mute: mute.checked,
            color: tint
        });
        if (error) {
            message = reason(error);
            return;
        }
        loadChannel(controller.selected);
        message = txt("План сохранен", "Plan saved");
    }
    onAboutToShow: {
        loadChannel(controller.selected);
        const c = controller.config;
        sourceBox.currentIndex = c.source === "fft" ? 1 : 0;
        kind.currentIndex = ["channels", "bookmarks", "range"].indexOf(c.kind);
        low.text = String(c.low);
        high.text = String(c.high);
        step.text = String(c.step);
        threshold.text = String(c.threshold);
        dwell.text = String(c.dwell);
        hold.text = String(c.hold);
        priority.text = c.priority;
        exclude.text = c.exclude;
    }
    function begin() {
        const range = kind.currentIndex === 2;
        const c = controller.config;
        controller.error = "";
        message = reason(controller.begin({
            source: sourceBox.currentIndex ? "fft" : "demo",
            kind: ["channels", "bookmarks", "range"][kind.currentIndex],
            low: range ? Number(low.text) : c.low,
            high: range ? Number(high.text) : c.high,
            step: range ? Number(step.text) : c.step,
            threshold: threshold.text.trim() ? Number(threshold.text) : NaN,
            dwell: Number(dwell.text),
            hold: hold.text.trim() ? Number(hold.text) : NaN,
            priority: priority.text,
            exclude: exclude.text
        }));
    }
    function report() {
        const s = state;
        if (!s)
            return txt("Остановлен", "Stopped");
        const phase = s.paused ? txt("Пауза", "Paused") : s.phase === "signal" ? txt("Сигнал", "Signal") : s.phase === "hold" ? txt("Удержание", "Hold") : txt("Поиск", "Search");
        return (controller.live ? "FFT" : txt("Демо", "Demo")) + " · " + phase + " · " + controller.frequency + " Hz\n" + (s.level === null ? "—" : s.level.toFixed(1)) + " dBFS · " + txt("Сигналов ", "Hits ") + s.hits + " · " + txt("Вне FFT ", "Outside FFT ") + s.plan.skipped;
    }
    component Field: TextField {
        Layout.fillWidth: true
        Layout.minimumWidth: 45
        selectByMouse: true
    }
    contentItem: ColumnLayout {
        RowLayout {
            TabBar {
                id: tabs
                Layout.fillWidth: true
                onCurrentIndexChanged: panel.message = ""
                TabButton {
                    text: panel.txt("Каналы", "Channels")
                }
                TabButton {
                    text: panel.txt("Сканер", "Scanner")
                }
            }
            ToolButton {
                text: "×"
                Accessible.name: panel.txt("Закрыть", "Close")
                onClicked: panel.close()
            }
        }
        StackLayout {
            currentIndex: tabs.currentIndex
            Layout.fillHeight: true
            Layout.minimumHeight: 60
            ScrollView {
                id: listView
                contentWidth: availableWidth
                ColumnLayout {
                    width: listView.availableWidth - 12
                    enabled: panel.controller.supported && !panel.controller.disabled && !panel.state
                    Flow {
                        Layout.fillWidth: true
                        spacing: 4
                        Repeater {
                            model: panel.controller.bank.channels
                            delegate: Button {
                                id: chip
                                required property var modelData
                                text: "VFO " + modelData.id
                                highlighted: panel.editing === modelData.id
                                onClicked: panel.pick(modelData.id)
                                Rectangle {
                                    height: 3
                                    width: parent.width
                                    color: chip.modelData.color
                                    anchors.bottom: parent.bottom
                                }
                            }
                        }
                    }
                    RowLayout {
                        Button {
                            text: "+ VFO"
                            enabled: panel.controller.bank.channels.length < 8
                            onClicked: panel.loadChannel(null)
                        }
                        Button {
                            text: panel.txt("Удалить", "Delete")
                            enabled: panel.editing !== 0
                            onClicked: panel.updateChannel(true)
                        }
                    }
                    GridLayout {
                        columns: 2
                        Label {
                            text: panel.txt("Частота, Гц", "Frequency, Hz")
                        }
                        Field {
                            id: hz
                            objectName: "channelHz"
                        }
                        Label {
                            text: panel.txt("Режим", "Mode")
                        }
                        ComboBox {
                            id: demod
                            Layout.fillWidth: true
                            model: Bank.modes
                            onActivated: bandwidth.text = String(Bank.widths[currentIndex])
                        }
                        Label {
                            text: panel.txt("Полоса, Гц", "Width, Hz")
                        }
                        Field {
                            id: bandwidth
                        }
                    }
                    RowLayout {
                        Repeater {
                            model: Bank.colors
                            delegate: Button {
                                id: swatch
                                required property string modelData
                                Layout.preferredWidth: 30
                                implicitHeight: 30
                                Accessible.name: modelData
                                background: Rectangle {
                                    radius: 5
                                    color: swatch.modelData
                                    border.width: panel.tint === swatch.modelData ? 3 : 0
                                    border.color: "#303844"
                                }
                                onClicked: panel.tint = modelData
                            }
                        }
                    }
                    Label {
                        text: panel.txt("Уровень звука ", "Volume ") + Math.round(volume.value) + " %"
                    }
                    Slider {
                        id: volume
                        Layout.fillWidth: true
                        from: 0
                        to: 100
                        stepSize: 1
                    }
                    CheckBox {
                        id: mute
                        text: panel.txt("Без звука", "Mute")
                    }
                    Label {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: panel.txt("План каналов. Параллельное аудио пока недоступно.", "Channel plan. Parallel audio is not available yet.")
                    }
                    RowLayout {
                        Button {
                            objectName: "saveChannel"
                            text: panel.txt("Сохранить", "Save")
                            onClicked: panel.updateChannel(false)
                        }
                        Button {
                            enabled: panel.editing !== 0 && !panel.controller.status.recording
                            text: panel.txt("Подготовить VFO", "Prepare VFO")
                            onClicked: {
                                const error = panel.host.prepareChannel(panel.controller.selected);
                                panel.message = error ? panel.reason(error) : panel.txt("Частота и режим из сохраненного плана подготовлены. Примените их в приемнике.", "Saved frequency and mode ready. Apply in receiver.");
                            }
                        }
                    }
                }
            }
            ColumnLayout {
                ScrollView {
                    id: scanView
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 40
                    contentWidth: availableWidth
                    GridLayout {
                        width: scanView.availableWidth - 12
                        enabled: !panel.state && panel.controller.supported
                        columns: 2
                        Label {
                            text: panel.txt("Источник", "Source")
                        }
                        ComboBox {
                            id: sourceBox
                            Layout.fillWidth: true
                            model: [panel.txt("Симулятор", "Simulator"), panel.txt("FFT приемника", "Receiver FFT")]
                        }
                        Label {
                            text: panel.txt("Задание", "Targets")
                        }
                        ComboBox {
                            id: kind
                            Layout.fillWidth: true
                            model: panel.txt(["Каналы", "Закладки", "Диапазон"], ["Channels", "Bookmarks", "Range"])
                        }
                        Label {
                            visible: low.visible
                            text: panel.txt("От, Гц", "From, Hz")
                        }
                        Field {
                            id: low
                            visible: kind.currentIndex === 2
                        }
                        Label {
                            visible: low.visible
                            text: panel.txt("До, Гц", "To, Hz")
                        }
                        Field {
                            id: high
                            visible: kind.currentIndex === 2
                        }
                        Label {
                            visible: low.visible
                            text: panel.txt("Шаг, Гц", "Step, Hz")
                        }
                        Field {
                            id: step
                            visible: kind.currentIndex === 2
                        }
                        Label {
                            text: panel.txt("Порог, dBFS", "Threshold, dBFS")
                        }
                        Field {
                            id: threshold
                        }
                        Label {
                            text: panel.txt("Ожидание, мс", "Dwell, ms")
                        }
                        Field {
                            id: dwell
                        }
                        Label {
                            text: panel.txt("Удержание, мс", "Hold, ms")
                        }
                        Field {
                            id: hold
                        }
                        Label {
                            text: panel.txt("Приоритет, Гц", "Priority, Hz")
                        }
                        Field {
                            id: priority
                            placeholderText: "14192000, 14202000"
                        }
                        Label {
                            text: panel.txt("Исключить, Гц", "Exclude, Hz")
                        }
                        Field {
                            id: exclude
                            placeholderText: "14182000"
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: panel.report()
                }
                RowLayout {
                    Button {
                        objectName: "scanStart"
                        enabled: panel.controller.supported && !panel.controller.disabled
                        text: !panel.state ? panel.txt("Старт", "Start") : panel.state.paused ? panel.txt("Продолжить", "Resume") : panel.txt("Пауза", "Pause")
                        onClicked: {
                            if (panel.state)
                                panel.controller.pauseScan();
                            else
                                panel.begin();
                        }
                    }
                    Button {
                        enabled: !!panel.state
                        text: panel.txt("Далее", "Next")
                        onClicked: panel.controller.skip()
                    }
                    Button {
                        enabled: !!panel.state
                        text: panel.txt("Стоп", "Stop")
                        onClicked: panel.controller.stop("")
                    }
                }
            }
        }
        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: panel.message || panel.reason(panel.controller.error || panel.controller.placement)
            visible: text.length > 0
        }
    }
}
