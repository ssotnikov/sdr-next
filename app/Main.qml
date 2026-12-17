import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import "FrequencyLibrary.js" as Library
import "Tuning.js" as Tuning
import "ChannelBank.js" as Bank
import "SpectrumMath.js" as MathRF
import "Appearance.js" as A
import SDR.Native 1.0

ApplicationWindow {
    id: window
    visible: true
    flags: Qt.Window | Qt.FramelessWindowHint | Qt.WindowSystemMenuHint | Qt.WindowMinMaxButtonsHint | Qt.WindowCloseButtonHint
    width: Math.max(1000, Number(receiver.settings.windowWidth || 1320))
    height: Math.max(650, Number(receiver.settings.windowHeight || 820))
    minimumWidth: 1000
    minimumHeight: 650
    title: Qt.application.displayName + " • 0.1"
    property bool enduranceActive: Qt.application.arguments.indexOf("--endurance-dir") >= 0
    property string language: receiver.settings.language || "ru"
    property int theme: A.modes.indexOf(A.selection(receiver.settings).mode)
    readonly property int effectiveTheme: appearance.previewMode < 0 ? theme : appearance.previewMode
    property bool dark: effectiveTheme === 0 || (effectiveTheme === 2 && Qt.styleHints.colorScheme === Qt.Dark)
    property bool panelRight: receiver.settings.panelRight || false
    property string accent: !appearance.preview && !receiver.settings.appearance && receiver.settings.accent ? receiver.settings.accent : appearance.ui.dial
    PreferenceStore {
        id: preferences
        original: receiver.settings.personalization
        disabled: window.enduranceActive
        host: window
    }
    ChannelMonitor {
        id: monitor
        host: window
        original: receiver.settings.monitoring
        status: receiver.status
        library: frequencyStore
        disabled: window.enduranceActive
    }
    CollectionStore {
        id: collections
        backend: receiver
        disabled: window.enduranceActive
    }
    ActivityStore {
        statistics: collections
        id: activity
        backend: receiver
        scanner: monitor
        library: frequencyStore
        device: String(window.device.id || "rx")
        disabled: window.enduranceActive
        onNotice: (title,hz,origin) => {
            noticeLabel.text=(origin==="demo"?tr("Демо · ","Demo · "):origin+" · ")+
                (title || tr("Сигнал","Signal"))+(hz?" · "+hz+" Hz":"")
            noticePopup.open()
            noticeTimeout.restart()
        }
    }
    DecoderPanel {
        id: decoderPanel
        host: window
        backend: receiver
        disabled: window.enduranceActive
    }
    SatellitePanel {
        id: satellitePanel
        host: window
        backend: receiver
        disabled: window.enduranceActive
        receiving: receiver.status.running
        homeGrid: mapPanel.catalog.home
        onReminder: description => {
            noticeLabel.text = window.tr("Спутники · ", "Satellites · ") + description
            noticePopup.open()
            noticeTimeout.restart()
        }
    }
    MapAntennaPanel {
        id: mapPanel
        host: window
        backend: receiver
        disabled: window.enduranceActive
        logPanel: dspSwlPanel
    }
    DspSwlPanel {
        defaultAntenna: mapPanel.activeName
        defaultHome: mapPanel.catalog.home
        id: dspSwlPanel
        host: window
        backend: receiver
        disabled: window.enduranceActive
        channels: monitor.bank.channels
        mainMode: mode.currentText
        events: activity.rows
    }
    IqPanel {
        id: iqPanel
        host: window
        backend: receiver
        disabled: window.enduranceActive
    }
    ReplayPanel {
        id: replayPanel
        host: window
        backend: receiver
        disabled: window.enduranceActive
        sampleRate: receiver.status.running ? Number(receiver.status.rate) : sourcePanel.rxValues().rate
    }
    CollectionPanel {
        id: collectionPanel
        host: window
        store: collections
        events: activity.rows
        bands: frequencyStore.data.bands
    }
    ActivityPanel {
        id: activityPanel
        host: window
        store: activity
        translator: tuningPanel
    }
    Popup {
        id: noticePopup
        parent: Overlay.overlay
        x: (window.width-width)/2
        y: 44
        z: 10
        focus: false
        closePolicy: Popup.NoAutoClose
        contentItem: Label { id: noticeLabel; textFormat: Text.PlainText }
        Timer { id: noticeTimeout; interval: 2600; onTriggered: noticePopup.close() }
    }
    ChannelPanel {
        id: channelPanel
        host: window
        controller: monitor
        translator: tuningPanel
        currentHz: plot.targetHz
    }
    TuningSession {
        id: planner
        neighbors: monitor.limits()
        settings: preferences.tuning
        status: receiver.status
        source: window.device
        view: spectrum
        disabled: window.enduranceActive
    }
    TuningPanel {
        id: tuningPanel
        host: window
        store: preferences
        language: window.language
    }
    function applyTuning(t) {
        if(enduranceActive || receiver.status.recording) return "disabled"
        if(!Tuning.validTuning(t)) return "input"
        if(t.mode==="OFFSET" && receiver.status.running &&
           (Math.abs(t.delta)+planner.half>planner.rate/2 || Math.abs(t.delta)>=planner.rate/2)) return "band"
        const error=preferences.configure(t)
        if(error) return error
        planner.error=""
        if(t.mode==="OFFSET") offset.text=(t.delta/1000).toFixed(3)
        if(t.mode==="LOCK" && receiver.status.running) frequency.text=(planner.center/1e6).toFixed(6)
        planner.align(plot.activeOffset)
        return ""
    }
    FrequencyStore { id: frequencyStore; backend: receiver; disabled: window.enduranceActive }
    Appearance { id: appearance; backend: receiver; host: window; paletteSelector: colors }
    property string filePath: receiver.settings.file || ""
    property string recordingFolder: receiver.settings.recordingFolder || ""
    property bool sourceRestored: false
    readonly property var plotPanelRef: plot
    readonly property var chartRef: chart
    property bool workspaceReady: false
    onPanelRightChanged: { if (workspaceReady) workspace.moveItem(panelRight ? 0 : 1, panelRight ? 1 : 0) }
    BrandTheme { id: brand; objectName: "brandTheme"; dark: window.dark; overrideColors: appearance.ui }
    property color base: brand.colors.bg0
    property color surface: brand.colors.bg1
    property color ink: brand.colors.ink
    property color muted: brand.colors.inkMuted
    readonly property color accentInk: appearance.preview || appearance.saved.uiThemeId !== A.defaults[0] || accent.toLowerCase() === "#ffb224" ? brand.colors.dialInk : (dark ? accent : brand.colors.trace)
    TextMetrics { id: frequencyMetrics; font.family: brand.monoMedium; font.pixelSize: brand.text["freq-xl"].size; text: "6000.000000" }

    component BrandButton: Button {
        id: control
        implicitHeight: brand.controlHeight
        font.family: brand.sansMedium
        palette.buttonText: highlighted ? brand.colors.onDial : window.ink
        opacity: enabled ? 1 : brand.tokens.opacity.disabled
        background: Rectangle {
            radius: brand.radius["radius-sm"]
            color: control.highlighted ? (control.down ? Qt.darker(window.accent, 1.12) : control.hovered ? brand.colors.dialHover : window.accent)
                : (control.down ? brand.colors.bg0 : control.hovered ? brand.colors.bg3 : brand.colors.bg2)
            border.color: control.highlighted ? window.accent : brand.colors.lineControl
            Rectangle {
                anchors.fill: parent; anchors.margins: -brand.tokens.focusRing.gap - brand.tokens.focusRing.width
                visible: control.visualFocus; color: "transparent"; radius: parent.radius + 2
                border.width: brand.tokens.focusRing.width; border.color: brand.colors.focus
            }
        }
    }
    component BrandField: TextField {
        id: control
        font.family: brand.mono
        implicitHeight: brand.controlHeight
        leftPadding: brand.spacing["space-2"]; rightPadding: brand.spacing["space-2"]
        opacity: enabled ? 1 : brand.tokens.opacity.disabled
        background: Rectangle {
            radius: brand.radius["radius-sm"]; color: brand.colors.bg2
            border.color: control.hovered ? brand.colors.inkMuted : brand.colors.lineControl
            Rectangle {
                anchors.fill: parent; anchors.margins: -brand.tokens.focusRing.gap - brand.tokens.focusRing.width
                visible: control.activeFocus; color: "transparent"; radius: parent.radius + 2
                border.width: brand.tokens.focusRing.width; border.color: brand.colors.focus
            }
        }
    }
    component BrandCombo: ComboBox {
        id: control
        implicitWidth: Math.max(140, implicitContentWidth + leftPadding + rightPadding)
        implicitHeight: brand.controlHeight
        opacity: enabled ? 1 : brand.tokens.opacity.disabled
        background: Rectangle {
            radius: brand.radius["radius-sm"]
            color: control.down ? brand.colors.bg0 : control.hovered ? brand.colors.bg3 : brand.colors.bg2
            border.color: brand.colors.lineControl
            Rectangle {
                anchors.fill: parent; anchors.margins: -brand.tokens.focusRing.gap - brand.tokens.focusRing.width
                visible: control.visualFocus; color: "transparent"; radius: parent.radius + 2
                border.width: brand.tokens.focusRing.width; border.color: brand.colors.focus
            }
        }
    }
    component BrandCheck: CheckBox {
        implicitHeight: brand.controlHeight
        opacity: enabled ? 1 : brand.tokens.opacity.disabled
    }
    component BrandSlider: Slider {
        implicitHeight: brand.controlHeight
        opacity: enabled ? 1 : brand.tokens.opacity.disabled
    }
    component PanelScroll: ScrollView {
        clip: true
        contentWidth: Math.max(0, availableWidth - ScrollBar.vertical.implicitWidth)
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical.policy: ScrollBar.AsNeeded
    }
    component BrandTab: TabButton {
        id: control
        implicitHeight: brand.controlHeight
        font.family: brand.sansMedium
        background: Rectangle {
            color: control.checked || control.hovered ? brand.colors.bg3 : brand.colors.bg2
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 2; visible: control.checked; color: window.accent }
            border.width: control.visualFocus ? brand.tokens.focusRing.width : 0
            border.color: brand.colors.focus
        }
    }
    component SourcePanel: ColumnLayout {
        id: panel
        spacing: 10
        required property var devices
        required property var settings
        required property var status
        property alias currentIndex: sourceBox.currentIndex
        readonly property var device: currentIndex >= 0 && currentIndex < devices.length ? devices[currentIndex] : ({})
        signal refreshRequested()

        function savedValues() {
            return {sourceId: device.id || settings.sourceId || "synthetic", rate: rate.editText,
                    gain: gain.value, ppm: ppm.text, biasT: bias.checked, directSampling: direct.currentIndex}
        }
        function profile() {
            const values=rxValues()
            return {sourceId:device.id || "",rate:values.rate,gain:values.gain,
                    ppm:values.ppm,directSampling:values.directSampling}
        }
        function loadProfile(index,row) {
            if(status.running || status.recording || index<0 || !devices[index] ||
                    devices[index].id!==row.sourceId) return "device"
            const d=devices[index]
            if ((d.gain && (row.gain<d.minGain || row.gain>d.maxGain)) ||
                (row.ppm && !d.ppm) || (row.directSampling && !d.directSampling)) return "device"
            currentIndex=index
            rate.editText=String(row.rate)
            gain.value=row.gain
            ppm.text=String(row.ppm)
            direct.currentIndex=row.directSampling
            bias.checked=false
            return ""
        }
        function rxValues() {
            return {rate: Number(rate.editText), gain: device.gain ? Number(gain.value) : 0,
                    ppm: device.ppm ? Number(ppm.text) : 0, biasT: (device.biasT || false) && bias.checked,
                    directSampling: device.directSampling ? direct.currentIndex : 0}
        }

        Label { text: tr("Источник IQ", "IQ source"); font.family: brand.sansSemibold }
        BrandCombo { id: sourceBox; objectName: "sourceSelector"; Layout.fillWidth: true; model: panel.devices; textRole: "label"; displayText: currentIndex < 0 ? tr("Сохранённый источник недоступен", "Saved source is unavailable") : currentText; Accessible.name: tr("Источник IQ", "IQ source") }
        BrandButton { text: tr("Обновить устройства", "Refresh devices"); enabled: !panel.status.running; Layout.fillWidth: true; onClicked: panel.refreshRequested() }
        Label { text: tr("Скорость IQ, отсчётов/с", "IQ sample rate, samples/s"); color: muted }
        BrandCombo {
            id: rate
            objectName: "rateSelector"
            font.family: brand.mono
            Layout.fillWidth: true
            editable: true
            model: panel.device.rates && panel.device.rates.length ? panel.device.rates.map(String) : ["2400000","10000000","20000000","192000"]
            Component.onCompleted: editText = String(panel.settings.rate || "2400000")
            Accessible.name: tr("Скорость IQ", "IQ sample rate")
        }
        Label { text: tr("Усиление", "Gain") + "   " + gain.value.toFixed(0) + " dB"; color: muted }
        BrandSlider { id: gain; Layout.fillWidth: true; from: Number(panel.device.minGain || 0); to: panel.device.gain ? Number(panel.device.maxGain) : 76; value: panel.settings.gain === undefined ? 20 : Number(panel.settings.gain); enabled: panel.device.gain || false; Accessible.name: tr("Усиление", "Gain") }
        Label { visible: panel.status.running && (panel.device.gain || false); text: tr("Применено: ", "Applied: ") + Number(panel.status.gain || 0).toFixed(1) + " dB"; color: muted }
        Label { text: tr("Частотная коррекция, ppm", "Frequency correction, ppm"); color: muted }
        BrandField { id: ppm; objectName: "ppmSetting"; text: panel.settings.ppm || "0"; enabled: panel.device.ppm || false; Layout.fillWidth: true; validator: DoubleValidator { locale: "C" } }
        BrandCheck { id: bias; objectName: "biasSetting"; text: "Bias-T"; checked: panel.settings.biasT || false; enabled: panel.device.biasT || false }
        Label { text: "Direct sampling"; enabled: panel.device.directSampling || false; color: muted }
        BrandCombo { id: direct; objectName: "directSetting"; model: [{"ru": "Выключено", "en": "Off"}, {"ru": "I", "en": "I"}, {"ru": "Q", "en": "Q"}]; textRole: window.language; currentIndex: Number(panel.settings.directSampling || 0); enabled: panel.device.directSampling || false; Layout.fillWidth: true }
    }
    readonly property var device: sourcePanel.device
    function tr(ru, en) { return language === "ru" ? ru : en }
    function sourceIndex(saved, devices) {
        for (let i=0; i<devices.length; ++i) if (devices[i].id === saved) return i
        if (!saved.startsWith("soapy:")) return -1
        let match = -1
        for (let i=0; i<devices.length; ++i) {
            const id = String(devices[i].id)
            if (id.startsWith("device:") && id.endsWith(":" + saved.substring(6))) {
                if (match >= 0) return -1
                match = i
            }
        }
        return match
    }
    function restoreSource() {
        if(sourceRestored || receiver.devices.length === 0) return
        const saved = receiver.settings.sourceId || "synthetic"
        sourcePanel.currentIndex = sourceIndex(saved, receiver.devices)
        sourceRestored = true
    }
    function captureProfile(group) {
        if(group==="device") return sourcePanel.profile()
        if(group==="receive") return {
            center:frequency.text.trim() ? Math.round(Number(frequency.text)*1e6) : NaN,
            offset:offset.text.trim() ? Math.round(Number(offset.text)*1000) : NaN,
            mode:mode.currentText, squelch:squelch.value, tuning:preferences.tuning, bank:monitor.bank, antennaId:mapPanel.catalog.active
        }
        return {right:panelRight,width:Math.max(255,Math.min(430,side.width)),tab:tabs.currentIndex,
                display:displayPanel.serialize(),span:spectrum.span,position:spectrum.position,analysis:analysis.opened}
    }
    function restoreProfile(group,row) {
        if(!row || enduranceActive || receiver.status.recording) return "disabled"
        if(group==="device") return sourcePanel.loadProfile(sourceIndex(row.sourceId,receiver.devices),row)
        if(group==="receive") {
            const index=mode.find(row.mode)
            if(index<0) return "demod"
            const rate=sourcePanel.rxValues().rate
            const failure=Tuning.check(row.center,row.offset,rate,Tuning.guard(row.mode,rate),
                        Number(device.minHz||0),Number(device.maxHz||6000000000))
            if(failure) return failure
            if(row.tuning.mode==="OFFSET" && row.offset!==row.tuning.delta) return "offset"
            if(receiver.status.running && (preferences.tuning.mode==="LOCK" || row.tuning.mode==="LOCK") &&
                    Math.abs(row.center-receiver.status.centerHz)>.5) return "lock"
            if(row.bank!==undefined && (!monitor.supported || !Bank.valid(row.bank))) return "input"
            if(monitor.check(row.bank || monitor.bank,row.center,rate)) return "band"
            if(row.bank && (monitor.run || channelPanel.visible)) return "disabled"
            const error=preferences.configure(row.tuning)
            if(error) return error
            if(row.bank) monitor.bank=row.bank
            if(typeof row.antennaId==="string" && !mapPanel.restoreActive(row.antennaId))
                mapPanel.restoreActive("")
            frequency.text=(row.center/1e6).toFixed(6)
            offset.text=(row.offset/1000).toFixed(3)
            mode.currentIndex=index
            squelch.value=row.squelch
            return ""
        }
        if(group!=="workspace") return "input"
        panelRight=row.right
        side.SplitView.preferredWidth=row.width
        tabs.currentIndex=row.tab
        displayPanel.options=displayPanel.restore(row.display)
        spectrum.span=row.span
        spectrum.position=row.position
        analysis.opened=row.analysis
        return ""
    }
    function parameters() {
        return Object.assign(sourcePanel.rxValues(), {
            centerMHz: Number(frequency.text), offsetKHz: Number(offset.text),
            squelch: squelch.value, mode: mode.currentText, file: filePath})
    }
    function prepareActivity(hz) {
        if(!plot.canEdit || !Library.validHz(hz)) return "disabled"
        if(receiver.status.running) {
            plot.prepareHz(hz,0)
            return planner.error
        }
        const delta=preferences.tuning.mode==="OFFSET"?preferences.tuning.delta:0
        const rate=sourcePanel.rxValues().rate
        const error=Tuning.check(hz-delta,delta,rate,Tuning.guard(mode.currentText,rate),planner.minimum,planner.maximum)
        if(error || monitor.check(monitor.bank,hz-delta,rate)) return error || "band"
        frequency.text=((hz-delta)/1e6).toFixed(6)
        offset.text=(delta/1000).toFixed(3)
        return ""
    }
    function prepareChannel(channel) {
        if(!plot.canEdit || !channel || monitor.run) return "disabled"
        const index=mode.find(channel.mode)
        if(index<0) return "demod"
        const sampleRate=sourcePanel.rxValues().rate
        const fixed=receiver.status.running || device.id==="file"
        let center=receiver.status.running ? planner.center : Math.round(Number(frequency.text)*1e6)
        const tuning=preferences.tuning
        try {
            const routes=Bank.commands(monitor.bank,sampleRate,Tuning.guard)
            const range=Bank.bounds(routes,sampleRate)
            if(!fixed && tuning.mode!=="OFFSET")
                center=Math.max(range.low,planner.minimum,Math.min(range.high,planner.maximum,channel.hz))
            const limits=Object.assign({},planner.limits,{center:center,rate:sampleRate,
                others:routes,half:Tuning.guard(channel.mode,sampleRate)})
            const plan=Tuning.plan(tuning,limits,channel.hz)
            if(plan.error) return plan.error
            if(device.id==="file" && plan.center!==center) return "band"
            Bank.route(monitor.bank,plan.center,sampleRate,Tuning.guard)
            frequency.text=(plan.center/1e6).toFixed(6)
            offset.text=(plan.offset/1000).toFixed(3)
            mode.currentIndex=index
            planner.error=""
            return ""
        } catch(e) { return e.message }
    }
    function start() {
        const values=parameters()
        planner.error=""
        if(!enduranceActive && (receiver.status.running || preferences.tuning.mode==="OFFSET")) {
            if(receiver.status.running && preferences.tuning.mode==="LOCK" &&
               Math.abs(values.centerMHz*1e6-planner.center)>.5) planner.error="lock"
            else if(preferences.tuning.mode==="OFFSET" && Math.abs(values.offsetKHz*1000-preferences.tuning.delta)>.5)
                planner.error="offset"
            else if(device.id!=="file" && plot.enhanced)
                planner.error=planner.validateStart(values)
            if(planner.error) return
        }
        if(!enduranceActive && monitor.check(monitor.bank,Math.round(values.centerMHz*1e6),values.rate)) {
            planner.error="band"
            return
        }
        receiver.start(sourcePanel.currentIndex,values)
    }
    function formatPower(db) {
        return Number(db ?? -120).toFixed(1) + " dBFS"
    }
    function save(candidate, personalization, monitoring) {
        const choice = candidate || appearance.persisted()
        return receiver.saveSettings(Object.assign(sourcePanel.savedValues(), {
            personalization: personalization || preferences.stored,
            monitoring: monitoring || monitor.stored,
            windowWidth: width, windowHeight: height, appearance: choice, theme: candidate ? A.modes.indexOf(candidate.mode) : theme, language: language,
            panelRight: panelRight, panelWidth: side.width, accent: accent, centerMHz: frequency.text,
            offsetKHz: offset.text, mode: mode.currentText, squelch: squelch.value, file: filePath,
            recordingFolder: recordingFolder, palette: colors.currentIndex, spectrumPanel: displayPanel.serialize()}))
    }
    color: base
    palette.window: base
    palette.windowText: ink
    palette.base: brand.colors.bg2
    palette.alternateBase: brand.colors.bg3
    palette.mid: brand.colors.lineControl
    palette.dark: brand.colors.lineControl
    palette.light: brand.colors.bg3
    palette.placeholderText: muted
    palette.accent: accent
    palette.brightText: brand.colors.danger
    palette.text: ink
    palette.button: surface
    palette.buttonText: ink
    palette.highlight: accent
    palette.highlightedText: brand.colors.onDial
    font.family: brand.sans
    font.pixelSize: brand.text.body.size
    onClosing: {
        if(!enduranceActive) {
            activity.shutdown()
            collections.flush()
        }
        save()
    }
    Component.onCompleted: {
        restoreSource()
        if (panelRight) workspace.moveItem(0, 1)
        workspaceReady = true
    }

    readonly property bool shortcutsReady: !enduranceActive && !aboutDialog.visible && !displayPanel.visible &&
        !appearance.visible && !tuningPanel.visible && !channelPanel.visible && !activityPanel.visible && !collectionPanel.visible && !replayPanel.visible && !iqPanel.visible && !dspSwlPanel.visible && !mapPanel.visible && !satellitePanel.visible && !decoderPanel.visible && !iqFile.visible && !folder.visible &&
        !diagnosticsFile.visible && !pluginFile.visible
    Shortcut { sequence: preferences.keys.panel; autoRepeat:false; enabled:window.shortcutsReady && !mainMenu.visible; onActivated:tuningPanel.open() }
    Shortcut { objectName: "rxSpaceShortcut"; sequence: preferences.keys.rx; autoRepeat: false; enabled: window.shortcutsReady && !mainMenu.visible; onActivated: receiver.status.running ? receiver.stop() : window.start() }
    Shortcut { sequence: preferences.keys.open; autoRepeat:false; enabled: window.shortcutsReady && !mainMenu.visible; onActivated: iqFile.open() }
    Shortcut { objectName: "rxEscapeShortcut"; sequence: preferences.keys.stop; autoRepeat: false; enabled: window.shortcutsReady && !mainMenu.visible; onActivated: receiver.stop() }

    function openMainMenu() { if (!window.enduranceActive) mainMenu.open() }
    Shortcut { objectName: "mainMenuShortcut"; sequences: [preferences.keys.menu, "Alt+M"]; autoRepeat:false; enabled:window.shortcutsReady; onActivated: mainMenu.visible ? mainMenu.close() : window.openMainMenu() }
    Action {
        id: movePanelAction; objectName: "movePanelAction"
        text: window.panelRight ? tr("Панель слева", "Panel on the left") : tr("Панель справа", "Panel on the right")
        enabled: !window.enduranceActive
        onTriggered: window.panelRight = !window.panelRight
    }
    Action {
        id: reportBugAction
        text: "Report a bug"
        enabled: !window.enduranceActive
        onTriggered: Qt.openUrlExternally("https://github.com/ssotnikov/sdr-next/issues/new")
    }
    component AppMenu: Menu {
        implicitWidth: 248
        popupType: Popup.Item
        font.family: brand.sans
        font.pixelSize: brand.text.body.size
        background: Rectangle {
            color: brand.colors.bg1; radius: brand.radius["radius-md"]
            border.width: 1; border.color: brand.colors.lineControl
        }
    }
    component AppMenuItem: MenuItem {
        id: control
        implicitHeight: brand.controlHeight
        font.family: brand.sans
        palette.text: highlighted ? brand.colors.onDial : window.ink
        palette.windowText: highlighted ? brand.colors.onDial : window.ink
        opacity: enabled ? 1 : brand.tokens.opacity.disabled
        background: Rectangle {
            radius: brand.radius["radius-sm"]
            color: control.highlighted ? window.accent : "transparent"
        }
    }
    AppMenu {
        id: mainMenu; objectName: "mainMenu"
        parent: windowHeader; x: 8; y: titleBar.height
        AppMenu {
            title: tr("Файл", "File")
            AppMenuItem { text: tr("Открыть IQ…", "Open IQ…"); enabled: !window.enduranceActive && !receiver.status.running; onTriggered: iqFile.open() }
            AppMenuItem { text: tr("Добавить manifest…", "Add manifest…"); enabled: !window.enduranceActive && !receiver.status.running; onTriggered: pluginFile.open() }
            AppMenuItem { text: tr("Папка записи…", "Recording folder…"); enabled: !window.enduranceActive && !receiver.status.recording; onTriggered: folder.open() }
            MenuSeparator {}
            AppMenuItem { text: tr("Экспорт диагностики…", "Export diagnostics…"); onTriggered: diagnosticsFile.open() }
            MenuSeparator {}
            AppMenuItem { text: tr("Выход", "Exit"); enabled: !window.enduranceActive; onTriggered: window.close() }
        }
        AppMenu {
            title: tr("Приём", "Receiver")
            AppMenuItem { objectName: "menuRx"; text: receiver.status.running ? tr("Остановить", "Stop RX") : tr("Начать приём", "Start RX"); enabled: !window.enduranceActive; onTriggered: receiver.status.running ? receiver.stop() : window.start() }
            AppMenuItem { text: tr("Обновить устройства", "Refresh devices"); enabled: !window.enduranceActive && !receiver.status.running; onTriggered: receiver.scan() }
        }
        AppMenu {
            title: tr("Вид", "View")
            AppMenuItem { action: movePanelAction }
            AppMenuItem { text:tr("Декодеры…","Decoders…"); enabled:!window.enduranceActive; onTriggered:decoderPanel.open() }
            AppMenuItem { text:tr("Спутники…","Satellites…"); enabled:!window.enduranceActive; onTriggered:satellitePanel.open() }
            AppMenuItem { text:tr("Карта и антенны…","Map and antennas…"); enabled:!window.enduranceActive; onTriggered:mapPanel.open() }
            AppMenuItem { text:tr("Обработка и наблюдения…","Processing and observations…"); enabled:!window.enduranceActive; onTriggered:dspSwlPanel.open() }
            AppMenuItem { text:tr("Лаборатория IQ…","IQ laboratory…"); enabled:!window.enduranceActive; onTriggered:iqPanel.open() }
            AppMenuItem { text:tr("История и анализ…","History and analysis…"); enabled:!window.enduranceActive; onTriggered:replayPanel.open() }
            AppMenuItem { text:tr("Статистика и архив…","Statistics and archive…"); enabled:!window.enduranceActive; onTriggered:collectionPanel.open() }
            AppMenuItem { text:tr("Журнал и правила…","Activity and rules…");enabled:!window.enduranceActive;onTriggered:activityPanel.open() }
            AppMenuItem { text:tr("Каналы / Сканер…","Channels / Scanner…");enabled:!window.enduranceActive;onTriggered:channelPanel.open() }
            AppMenuItem { text:tr("VFO / Профили…","VFO / Profiles…");enabled:!window.enduranceActive;onTriggered:tuningPanel.open() }
            AppMenuItem { text: tr("Оформление…", "Appearance…"); enabled: !window.enduranceActive; onTriggered: appearance.open() }
            AppMenu {
                title: tr("Тема", "Theme")
                AppMenuItem { text: tr("Тёмная", "Dark"); checkable: true; checked: window.theme === 0; onTriggered: window.theme = 0 }
                AppMenuItem { text: tr("Светлая", "Light"); checkable: true; checked: window.theme === 1; onTriggered: window.theme = 1 }
                AppMenuItem { text: tr("Системная", "System"); checkable: true; checked: window.theme === 2; onTriggered: window.theme = 2 }
            }
            AppMenu {
                title: tr("Язык", "Language")
                AppMenuItem { text: "Русский"; checkable: true; checked: window.language === "ru"; onTriggered: window.language = "ru" }
                AppMenuItem { text: "English"; checkable: true; checked: window.language === "en"; onTriggered: window.language = "en" }
            }
        }
        AppMenu {
            title: tr("Справка", "Help")
            AppMenuItem { action: reportBugAction }
            AppMenuItem { text: tr("О SDR Next…", "About SDR Next…"); onTriggered: aboutDialog.open() }
        }
    }
    Dialog {
        id: aboutDialog; objectName: "aboutDialog"
        implicitWidth: 360
        parent: Overlay.overlay
        anchors.centerIn: parent
        title: tr("О SDR Next", "About SDR Next")
        modal: true; standardButtons: Dialog.Ok
        contentItem: Label { text: "SDR Next " + Qt.application.version + "\n" + tr("Мультиплатформенный SDR-приёмник", "Multiplatform SDR Receiver"); color: window.ink; wrapMode: Text.WordWrap }
    }
    WindowResizeHandles {
        objectName: "windowResizeHandles"
        hostWindow: window
        parent: window.header ? window.header.parent : null
        anchors.fill: parent
    }

    header: Column {
        id: windowHeader
        width: window.width
        WindowTitleBar {
            id: titleBar
            objectName: "windowTitleBar"
            width: parent.width
            hostWindow: window; theme: brand
            russian: window.language === "ru"
            menuEnabled: !window.enduranceActive
            menuOpen: mainMenu.visible
            testCaption: window.enduranceActive ? window.title : ""
            onMenuRequested: window.openMainMenu()
        }
        Rectangle {
        width: parent.width
        enabled: !window.enduranceActive
        height: 112
        color: surface
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: brand.spacing["space-3"]
            spacing: brand.spacing["space-2"]
            RowLayout {
                Layout.fillWidth: true
                Rectangle { width: 7; height: 7; radius: 4; color: receiver.status.running ? brand.colors.ok : muted }
                Label { text: receiver.status.running ? tr("Приём", "Receiving") : receiver.status.state; color: muted }
                Item { Layout.fillWidth: true }
                BrandCombo { model: [{"ru": "Тёмная", "en": "Dark"}, {"ru": "Светлая", "en": "Light"}, {"ru": "Системная", "en": "System"}]; textRole: window.language; objectName: "themeSelector"; currentIndex: window.theme; onActivated: window.theme = currentIndex; Accessible.name: tr("Тема", "Theme") }
                BrandCombo { objectName: "languageSelector"; implicitWidth: 72; model: ["RU","EN"]; currentIndex: window.language === "ru" ? 0 : 1; onActivated: window.language = currentIndex === 0 ? "ru" : "en"; Accessible.name: "Language" }
                BrandButton { text: panelRight ? "◀" : "▶"; onClicked: movePanelAction.trigger(); Accessible.name: tr("Переставить панель", "Move control panel") }
            }
            RowLayout {
                Layout.fillWidth: true
                Label { text: tr("Частота", "Frequency"); color: muted }
                BrandField {
                    id: frequency
                    objectName: "frequencyField"
                    text: receiver.settings.centerMHz || "100.000000"
                    Layout.preferredWidth: Math.ceil(frequencyMetrics.advanceWidth) + 24
                    implicitHeight: brand.text["freq-xl"].lineHeight + 8
                    font.pixelSize: brand.text["freq-xl"].size
                    font.family: brand.monoMedium
                    validator: DoubleValidator { bottom: Number(window.device.minHz || 0)/1e6; top: Number(window.device.maxHz || 6000000000)/1e6; locale: "C" }
                    onAccepted: if(receiver.status.running) window.start()
                    Accessible.name: tr("Частота в МГц", "Frequency in MHz")
                }
                Label { text: "MHz"; color: muted }
                Label { text: tr("Смещение", "Offset"); color: muted; Layout.leftMargin: brand.spacing["space-2"] }
                BrandField { id: offset; objectName: "channelOffset"; text: receiver.settings.offsetKHz || "0"; Layout.preferredWidth: 90; validator: DoubleValidator { locale: "C" } onAccepted: if(receiver.status.running) window.start(); Accessible.name: tr("Смещение канала в кГц", "Channel offset in kHz") }
                Label { text: "kHz"; color: muted }
                BrandCombo { id: mode; model: receiver.demods; Layout.preferredWidth: 130; Component.onCompleted: { let n = find(receiver.settings.mode || "WFM"); if(n >= 0) currentIndex = n } Accessible.name: tr("Демодуляция", "Demodulation") }
                Item { Layout.fillWidth: true }
                BrandButton { text: tr("Применить", "Apply"); enabled: receiver.status.running && !receiver.status.recording; onClicked: window.start() }
                BrandButton { objectName: "rxButton"; text: receiver.status.running ? tr("Остановить", "Stop") : tr("Начать приём", "Start RX"); highlighted: !receiver.status.running; onClicked: receiver.status.running ? receiver.stop() : window.start() }
            }
        }
    }
    }

    SplitView {
        id: workspace
        anchors.fill: parent
        orientation: Qt.Horizontal
        handle: Rectangle { implicitWidth: 5; color: SplitHandle.hovered ? accent : base }
        Rectangle {
            id: side
            objectName: "controlPanel"
            enabled: !window.enduranceActive
            color: surface
            SplitView.preferredWidth: Number(receiver.settings.panelWidth || brand.sizes["sidebar-w"])
            SplitView.minimumWidth: 255
            SplitView.maximumWidth: 430
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: brand.spacing["space-3"]
                spacing: brand.spacing["space-3"]
                TabBar {
                    id: tabs
                    objectName: "panelTabs"
                    Layout.fillWidth: true
                    BrandTab { text: tr("Приём", "RX") }
                    BrandTab { text: tr("Аудио", "Audio") }
                    BrandTab { text: tr("Файлы", "Files") }
                }
                StackLayout {
                    currentIndex: tabs.currentIndex
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    ScrollView {
                        clip: true
                        ColumnLayout {
                            width: side.width - 26
                            spacing: 10
                            SourcePanel {
                                id: sourcePanel
                                objectName: "sourcePanel"
                                Layout.fillWidth: true
                                devices: receiver.devices
                                settings: receiver.settings
                                status: receiver.status
                                onRefreshRequested: receiver.scan()
                            }
                            Rectangle { height: 1; color: brand.colors.line; Layout.fillWidth: true; Layout.topMargin: 10 }
                            Label { text: tr("Расширения", "Extensions"); font.family: brand.sansSemibold }
                            Label { text: tr("Включайте только проверенные модули. Они работают внутри приложения.", "Enable trusted modules only. They run inside the application."); wrapMode: Text.WordWrap; Layout.fillWidth: true; color: muted }
                            BrandButton { text: tr("Добавить manifest…", "Add manifest…"); enabled: !receiver.status.running; Layout.fillWidth: true; onClicked: pluginFile.open() }
                            Label { text: receiver.status.plugins ? receiver.status.plugins.join("\n") : ""; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere; color: accentInk }
                            BrandButton { text: tr("Отключить расширения", "Disable extensions"); enabled: !receiver.status.running; Layout.fillWidth: true; onClicked: receiver.unloadPlugins() }
                        }
                    }
                    PanelScroll {
                        id: audioScroll
                        objectName: "audioScroll"
                        ColumnLayout {
                            width: audioScroll.contentWidth
                            spacing: brand.spacing["space-3"]
                            Label { text: tr("Аудиовыход", "Audio output"); font.family: brand.sansSemibold }
                            BrandCombo { id: audioOutput; model: receiver.audioOutputs; currentIndex: receiver.audioOutputIndex; Layout.fillWidth: true; onActivated: receiver.setAudio(currentIndex, volume.value); Accessible.name: tr("Аудиоустройство", "Audio device") }
                            Label { text: tr("Громкость", "Volume"); color: muted }
                            BrandSlider { id: volume; from: 0; to: 1; value: 0.5; Layout.fillWidth: true; onMoved: receiver.setAudioVolume(value); Accessible.name: tr("Громкость", "Volume") }
                            Label { text: tr("Порог шумоподавителя", "Squelch threshold") + "  " + squelch.value.toFixed(0) + " dBFS"; wrapMode: Text.WordWrap; Layout.fillWidth: true; color: muted }
                            BrandSlider { id: squelch; from: -120; to: 0; value: receiver.settings.squelch === undefined ? -100 : Number(receiver.settings.squelch); Layout.fillWidth: true; Accessible.name: "Squelch" }
                            Label { text: tr("Изменение режима, полосы источника и порога применяется кнопкой «Применить».", "Use Apply to change the mode, source rate and threshold."); wrapMode: Text.WordWrap; Layout.fillWidth: true; color: muted }
                            Label { text: plot.enhanced ? tr("Палитры в меню «Спектр…»", "Palettes in Spectrum…") : tr("Палитра waterfall", "Waterfall palette"); font.family: brand.sansSemibold; Layout.topMargin: 14 }
                            BrandCombo { id: colors; objectName: "waterfallSelector"; enabled: !plot.enhanced && A.maps.includes(appearance.saved.colorMapId); model: [{"ru": "Океан", "en": "Ocean"}, {"ru": "Янтарь", "en": "Amber"}, {"ru": "Next", "en": "Next"}]; textRole: window.language; currentIndex: A.maps.includes(appearance.saved.colorMapId) ? A.maps.indexOf(appearance.saved.colorMapId) : 2; Layout.fillWidth: true }
                            Label { text: tr("Акцент", "Accent"); color: muted }
                            RowLayout {
                                objectName: "accentRow"
                                enabled: appearance.saved.uiThemeId === A.defaults[0]
                                Repeater { model: ["#ffb224","#72d5d2","#e8b979","#a7c5f2"]
                                    delegate: BrandButton { required property string modelData; text: "●"; palette.buttonText: modelData; onClicked: window.accent = modelData }
                                }
                            }
                        }
                    }
                    PanelScroll {
                        id: filesScroll
                        objectName: "filesScroll"
                        ColumnLayout {
                            width: filesScroll.contentWidth
                            spacing: brand.spacing["space-3"]
                            Label { text: tr("Воспроизведение IQ", "IQ playback"); font.family: brand.sansSemibold }
                            Label { text: "CF32 little-endian"; color: muted }
                            BrandButton { text: tr("Открыть файл IQ…", "Open IQ file…"); enabled: !receiver.status.running; Layout.fillWidth: true; onClicked: iqFile.open() }
                            Label { text: window.filePath || tr("Файл не выбран", "No file selected"); wrapMode: Text.WrapAnywhere; Layout.fillWidth: true; color: muted }
                            Label { text: tr("Без metadata задайте частоту и скорость IQ перед запуском.", "Without metadata, set the frequency and sample rate before starting."); wrapMode: Text.WordWrap; Layout.fillWidth: true; color: muted }
                            Rectangle { height: 1; color: brand.colors.line; Layout.fillWidth: true; Layout.topMargin: 10 }
                            Label { text: tr("Запись", "Recording"); font.family: brand.sansSemibold }
                            BrandCheck { id: wav; text: "WAV / 48 kHz / mono"; checked: true; enabled: !receiver.status.recording }
                            BrandCheck { id: raw; text: "Raw IQ / CF32 + JSON"; checked: true; enabled: !receiver.status.recording }
                            BrandButton { text: tr("Выбрать папку…", "Choose folder…"); Layout.fillWidth: true; enabled: !receiver.status.recording; onClicked: folder.open() }
                            Label { text: window.recordingFolder || tr("Выберите папку записи", "Choose a recording folder"); Layout.fillWidth: true; wrapMode: Text.WrapAnywhere; color: muted }
                            BrandButton { text: receiver.status.recording ? tr("Завершить запись", "Stop recording") : tr("Начать запись", "Start recording"); highlighted: receiver.status.recording; enabled: receiver.status.running && (receiver.status.recording || (window.recordingFolder.length > 0 && (wav.checked || raw.checked))); Layout.fillWidth: true; onClicked: receiver.status.recording ? receiver.stopRecording() : receiver.record(window.recordingFolder, wav.checked, raw.checked) }
                            BrandButton { objectName: "exportDiagnostics"; text: tr("Экспорт диагностики…", "Export diagnostics…"); Layout.fillWidth: true; onClicked: diagnosticsFile.open() }
                        }
                    }
                }
            }
        }
        Rectangle {
            id: plot
            objectName: "plotPanel"
            SplitView.fillWidth: true
            color: brand.colors.bg0
            readonly property var styleData: displayPanel.options
            readonly property bool enhanced: styleData.active
            onEnhancedChanged: if (!enhanced && spectrum) spectrum.paused = false
            readonly property real rateHz: Number(receiver.status.rate || 2400000)
            readonly property real centerHz: Number(receiver.status.centerHz || 0)
            readonly property real activeOffset: Number(receiver.status.offsetHz || 0)
            readonly property real cutoff: Number(receiver.status.cutoffHz || 0)
            readonly property real pending: Number.isFinite(Number(offset.text)) ? Number(offset.text)*1000 : activeOffset
            readonly property real targetHz: frequency.acceptableInput ? Number(frequency.text)*1e6 + pending : centerHz+pending
            readonly property bool hasPending: Math.abs(targetHz-centerHz-activeOffset)>.5
            function alignConfirmed() {
                if(enhanced && spectrum && planner) planner.align(activeOffset)
            }
            onActiveOffsetChanged:Qt.callLater(alignConfirmed)
            onCenterHzChanged:Qt.callLater(alignConfirmed)
            readonly property real leftHz: centerHz + (spectrum.position - 0.5 - spectrum.span/2)*rateHz
            readonly property real widthHz: spectrum.span * rateHz
            readonly property bool independent: enhanced && styleData.independent
            readonly property real waterLeft: independent ? centerHz+(styleData.waterPosition-.5-styleData.waterSpan/2)*rateHz : leftHz
            readonly property real waterWidth: independent ? styleData.waterSpan*rateHz : widthHz
            function waterWindow(span,pos) {
                const size=Math.max(.0005,Math.min(1,span))
                displayPanel.options=Object.assign({},styleData,{waterSpan:size,waterPosition:Math.max(size/2,Math.min(1-size/2,pos))})
            }
            readonly property bool canEdit: !window.enduranceActive && !receiver.status.recording
            function prepareOffset(hz) {
                if (!canEdit) return
                prepareHz(centerHz+hz,styleData.stepHz)
            }
            function prepareHz(hz,step) {
                if(!canEdit) return
                const next=planner.propose(hz,step)
                if(!next) return
                if(window.device.id==="file" && Math.abs(next.center-centerHz)>.5) {
                    planner.error="band"
                    return
                }
                frequency.text=(next.center/1e6).toFixed(6)
                offset.text=(next.offset/1000).toFixed(3)
                if(Math.abs(next.center-centerHz)<.5) spectrum.position=next.position
            }
            function zoom(hz) {
                spectrum.span = Math.min(1, hz/rateHz)
                spectrum.position = 0.5 + (receiver.status.running ? activeOffset : pending)/rateHz
            }
            SpectrumControls {
                id: displayPanel
                store: frequencyStore
                view: spectrum
                analyzer: analysis
                canPrepare: plot.canEdit
                currentHz: receiver.status.running ? plot.centerHz+plot.activeOffset : Number(frequency.text)*1e6+plot.pending
                onPrepare: hz=>{
                    if(!plot.canEdit) return
                    if(receiver.status.running) plot.prepareHz(hz,0)
                    else {
                        const delta=preferences.tuning.mode==="OFFSET"?preferences.tuning.delta:0
                        frequency.text=((hz-delta)/1e6).toFixed(6)
                        offset.text=(delta/1000).toFixed(3)
                    }
                }
                saved: receiver.settings.spectrumPanel || ({})
                language: window.language
                surface: window.surface
                ink: window.ink
            }
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: brand.spacing["space-4"]
                spacing: brand.spacing["space-2"]
                RowLayout {
                    Layout.fillWidth: true
                    BrandButton {
                        objectName: "spectrumOptionsButton"
                        text: plot.width<760 ? tr("Спектр…","Spectrum…") : tr("Спектр / Частоты", "Spectrum / Frequencies")
                        Accessible.name: tr("Спектр / Частоты","Spectrum / Frequencies")
                        enabled: !window.enduranceActive
                        onClicked: displayPanel.open()
                    }
                    BrandButton {
                        objectName: "vfoOptionsButton"
                        text: plot.width<760 ? "VFO…" : tr("VFO / Профили","VFO / Profiles")
                        Accessible.name: tr("VFO / Профили","VFO / Profiles")
                        enabled:!window.enduranceActive
                        onClicked:tuningPanel.open()
                    }
                    BrandButton {
                        objectName: "toggleAnalysis"
                        visible: plot.enhanced
                        text: tr("Анализ","Analyze")
                        enabled: !window.enduranceActive
                        highlighted: analysis.opened
                        onClicked: analysis.opened = !analysis.opened
                    }
                    BrandButton {
                        objectName: "pauseSpectrum"
                        visible: plot.enhanced
                        text: plot.width<760 ? (spectrum.paused ? "▶" : "Ⅱ") : spectrum.paused ? tr("Продолжить","Resume") : tr("Пауза","Pause")
                        Layout.preferredWidth:plot.width<760 ? 38 : implicitWidth
                        Accessible.name:spectrum.paused ? tr("Продолжить","Resume") : tr("Пауза","Pause")
                        enabled: !window.enduranceActive
                        highlighted: spectrum.paused
                        onClicked: spectrum.paused = !spectrum.paused
                    }
                    Item { Layout.fillWidth: true }
                    Label {
                        objectName: "powerReadout"
                        text: window.formatPower(receiver.status.powerDb)
                        color: appearance.customSpec ? chart.sc.readout : accentInk
                        background: Rectangle { color: appearance.customSpec ? appearance.spec.background : "transparent" }
                        font.family: brand.mono
                        font.pixelSize: brand.text.readout.size
                    }
                    BrandButton { objectName: "resetSpectrum"; text: "1:1"; Layout.preferredWidth:48; palette.buttonText: ink; onClicked: { spectrum.span = 1; spectrum.position = 0.5 } }
                }
                RowLayout {
                    visible: plot.enhanced
                    Layout.fillWidth: true
                    Label {
                        Layout.fillWidth: true
                        font.family: brand.mono
                        color: accentInk
                        elide: Text.ElideRight
                        text: preferences.tuning.mode+" · VFO " + ((plot.centerHz+plot.activeOffset)/1e6).toFixed(6) + " MHz" +
                              (plot.cutoff > 0 ? "   BW " + (plot.cutoff/500).toFixed(1) + " kHz" : "")
                    }
                    BrandButton {
                        objectName: "channelPanelButton"
                        text: monitor.run ? (monitor.live ? "FFT " : tr("Демо ","Demo "))+monitor.frequency+" Hz" :
                              plot.width<760 ? tr("Каналы","Channels") : tr("Каналы / Сканер","Channels / Scanner")
                        enabled: !window.enduranceActive
                        onClicked:channelPanel.open()
                    }
                    Repeater {
                        model: [192,48,12]
                        delegate: BrandButton {
                            required property int modelData
                            Layout.preferredWidth: 50
                            text: String(modelData)
                            enabled: modelData*1000 <= plot.rateHz
                            highlighted: Math.abs(plot.widthHz - modelData*1000) < 1
                            onClicked: plot.zoom(modelData*1000)
                        }
                    }
                    Label { text: "kHz"; color: muted }
                }
                SpectrumAnalysis {
                    id: analysis
                    Layout.fillWidth: true
                    plot: window.plotPanelRef
                    chart: window.chartRef
                    view: spectrum
                    language: window.language
                }
                Item {
                    id: chart
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    readonly property real gap: plot.enhanced ? Math.min(24,height*.2) : 0
                    readonly property real plotHeight: (height-gap)*(plot.enhanced ? plot.styleData.split/100 : .36)
                    readonly property bool inverted: plot.enhanced && plot.styleData.reverse
                    readonly property real plotTop: inverted ? height-plotHeight : 0
                    readonly property var divisions: plot.enhanced ? MathRF.ticks(plot.leftHz, plot.widthHz, width,plot.styleData.tickHz) : []
                    readonly property real waterTop: inverted ? 0 : plotHeight+gap
                    readonly property real waterHeight: height-plotHeight-gap
                    readonly property var waterTicks: plot.independent ? MathRF.ticks(plot.waterLeft,plot.waterWidth,width,plot.styleData.tickHz) : divisions
                    readonly property var sc: appearance.spec
                    readonly property var wc: appearance.water
                    readonly property bool styled: appearance.customSpec || !plot.enhanced
                    Rectangle { width: chart.width; y: chart.plotTop; height: chart.plotHeight; color: chart.styled ? chart.sc.background : "#080f24" }
                    SpectrumView {
                        id: spectrum
                        objectName: "spectrum"
                        anchors.fill: parent
                        colorMap: appearance.mapIndex
                        traceColor: chart.sc.trace
                        waterfallStops: appearance.mapStops
                        display: Object.assign({},plot.styleData,{
                            customMap: appearance.customMap,
                            lockedFloor: analysis.locked,
                            lockedTop: analysis.lockedTop,
                            customTrace: appearance.customSpec,
                            area: "#" + chart.sc.traceFill.slice(7) + chart.sc.traceFill.slice(1,7),
                            emptyColor: chart.wc.background, noData: chart.wc.noData
                        })
                        Keys.onLeftPressed: event => { if (plot.enhanced) plot.prepareHz(plot.targetHz-plot.styleData.stepHz,0) }
                        Keys.onRightPressed: event => { if (plot.enhanced) plot.prepareHz(plot.targetHz+plot.styleData.stepHz,0) }
                    }
                    Repeater {
                        objectName: "rfGrid"
                        model: plot.enhanced ? chart.divisions.length : 2
                        delegate: Rectangle {
                            required property int index
                            x: parent.width * (plot.enhanced ? (chart.divisions[index]?.fraction ?? 0) : (2 * index + 1) / 4)
                            y: chart.plotTop
                            width: 1
                            height: chart.plotHeight
                            visible: !plot.enhanced || plot.styleData.grid
                            color: chart.styled ? chart.sc.grid : "#55263856"
                        }
                    }
                    Repeater {
                        model: plot.enhanced && plot.styleData.grid ? 5 : 0
                        delegate: Rectangle {
                            required property int index
                            y: chart.plotTop + chart.plotHeight * (index+1)/6
                            width: chart.width
                            height: 1
                            color: chart.styled ? chart.sc.grid : "#55263856"
                            Label {
                                visible: chart.plotHeight > 155
                                text: String(-20*(index+1))
                                color: chart.styled ? chart.sc.labels : "#c5d5e5"
                                font.family: brand.mono
                                y: -height
                            }
                        }
                    }
                    Rectangle { visible: !plot.enhanced; x: parent.width/2; width: 1; height: chart.plotHeight; color: chart.sc.cursor; opacity: 0.3 }
                    Rectangle { visible: !plot.enhanced; x: parent.width/2; y: chart.inverted ? 0 : chart.plotHeight+chart.gap; width: 1; height: chart.height-chart.plotHeight-chart.gap; color: chart.wc.cursor; opacity: 0.3 }
                    Rectangle { visible: !plot.enhanced; y: parent.height*0.36; height: 1; width: parent.width; color: brand.colors.line }
                    Repeater {
                        model: (appearance.customWater || plot.independent) && plot.enhanced && plot.styleData.grid ? chart.waterTicks.length : 0
                        delegate: Rectangle {
                            required property int index
                            width: 1
                            x: chart.width * (chart.waterTicks[index]?.fraction ?? 0)
                            y: chart.inverted ? 0 : chart.plotHeight + chart.gap
                            height: chart.height - chart.plotHeight - chart.gap
                            color: chart.wc.grid
                            opacity: 0.45
                        }
                    }
                    Label {
                        visible: appearance.customWater && plot.enhanced && spectrum.paused
                        text: tr("Пауза", "Paused")
                        y: chart.inverted ? 0 : chart.plotHeight + chart.gap
                        color: chart.wc.labels
                        background: Rectangle { color: chart.wc.background }
                    }
                    ChannelMarker {
                        objectName: "activeChannel"
                        width:chart.width; height:chart.plotHeight; y:chart.plotTop
                        visible: plot.enhanced
                        startHz: plot.leftHz
                        spanHz: plot.widthHz
                        carrierHz: plot.centerHz + plot.activeOffset
                        lowerHz: -plot.cutoff
                        upperHz: plot.cutoff
                        tint: preferences.tuning.tint || (appearance.customSpec ? chart.sc.cursor : "#ffca78")
                        fillOpacity:preferences.tuning.alpha/100
                    }
                    ChannelMarker {
                        visible:plot.enhanced
                        width:chart.width; height:chart.waterHeight; y:chart.waterTop
                        startHz:plot.waterLeft; spanHz:plot.waterWidth
                        carrierHz:plot.centerHz+plot.activeOffset
                        lowerHz:-plot.cutoff; upperHz:plot.cutoff
                        tint:preferences.tuning.tint || (appearance.customWater ? chart.wc.cursor : "#ffca78")
                        fillOpacity:preferences.tuning.alpha/100
                    }
                    Repeater {
                        model: plot.enhanced && plot.styleData.labels ? 2 : 0
                        delegate: Item {
                            id: overlayPane
                            required property int index
                            width:chart.width
                            y:index ? chart.waterTop : chart.plotTop
                            height:index ? chart.waterHeight : chart.plotHeight
                            clip:true
                            Repeater {
                                model:Library.project(frequencyStore.data,overlayPane.index ? plot.waterLeft : plot.leftHz,overlayPane.index ? plot.waterWidth : plot.widthHz,overlayPane.width)
                                delegate: Rectangle {
                                    id: pin
                                    required property var modelData
                                    x:modelData.fraction*overlayPane.width
                                    width:1; height:overlayPane.height
                                    color:modelData.kind==="edge" ? "#ffc060" : "#6ce8ed"
                                    Label {
                                        visible:pin.modelData.show && (!overlayPane.index || plot.independent)
                                        text:pin.modelData.label; textFormat:Text.PlainText
                                        width:Math.min(124,implicitWidth)
                                        elide:Text.ElideRight
                                        x:Math.min(2,overlayPane.width-pin.x-width)
                                        y:overlayPane.index ? 2 : overlayPane.height-height-2
                                        color:pin.color
                                        background:Rectangle {color:"#df0d1826"}
                                    }
                                }
                            }
                        }
                    }
                    Rectangle {
                        visible: plot.independent
                        width:chart.width; height:Math.min(chart.waterHeight,20)
                        y:chart.waterTop+chart.waterHeight-height
                        color:chart.wc.background
                        Repeater {
                            model:plot.independent ? chart.waterTicks : []
                            delegate: Label {
                                required property var modelData
                                x:Math.max(0,Math.min(chart.width-width,chart.width*modelData.fraction-width/2))
                                text:modelData.text; color:chart.wc.labels; font.family:brand.mono
                            }
                        }
                    }
                    Rectangle {
                        visible: plot.enhanced && plot.hasPending
                        x: (plot.targetHz - plot.leftHz)*chart.width/plot.widthHz
                        color: "#64eee2"
                        width: 2
                        y:chart.plotTop
                        height: chart.plotHeight
                    }
                    Rectangle {
                        visible:plot.enhanced && plot.hasPending
                        x:(plot.targetHz-plot.waterLeft)*chart.width/plot.waterWidth
                        width:2; height:chart.waterHeight; y:chart.waterTop; color:"#64eee2"
                    }
                    Label { text: "−120 dBFS"; y: chart.plotTop + chart.plotHeight-20; color: chart.styled ? chart.sc.labels : "#deebfc"; font.pixelSize: brand.text.readout.size; font.family: brand.mono }
                    Label { text: "0 dBFS"; y: chart.plotTop; color: chart.styled ? chart.sc.labels : "#deebfc"; font.pixelSize: brand.text.readout.size; font.family: brand.mono }
                    Label {
                        visible: !receiver.status.running && Number(receiver.status.samples || 0) === 0
                        objectName: "emptySpectrumHint"
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: chart.plotTop + (chart.plotHeight-height)/2
                        text: tr("Выберите источник и начните приём", "Select a source and start receiving")
                        color: chart.styled ? chart.sc.labels : "#c5d2e0"
                        font.pixelSize: brand.text.title.size
                    }
                    MouseArea {
                        objectName: "spectrumPointer"
                        anchors.fill: parent
                        cursorShape: Qt.CrossCursor
                        property real lastX: 0
                        property bool dragged: false
                        property bool marking: false
                        property bool onWater:false
                        function waterAt(y) {return plot.independent && y>=chart.waterTop && y<chart.waterTop+chart.waterHeight}
                        function tune(x) { plot.prepareOffset((onWater ? plot.waterLeft : plot.leftHz) + x/width*(onWater ? plot.waterWidth : plot.widthHz) - plot.centerHz) }
                        onPressed: function(mouse) {
                            lastX = mouse.x
                            dragged = false
                            onWater = waterAt(mouse.y)
                            marking = analysis.visible && analysis.selected > 0 && !(mouse.modifiers & Qt.ShiftModifier)
                            if (marking) analysis.place(mouse.x/width,false,onWater)
                            if (plot.enhanced) spectrum.forceActiveFocus()
                        }
                        onPositionChanged: function(mouse) {
                            if (!pressed) return
                            if (marking) { analysis.place(mouse.x/width,false,onWater); return }
                            const dx = mouse.x-lastX
                            if (Math.abs(dx)>1) dragged = true
                            if (plot.enhanced && !(mouse.modifiers & Qt.ShiftModifier)) tune(mouse.x)
                            else if(onWater) plot.waterWindow(plot.styleData.waterSpan,plot.styleData.waterPosition-dx/width*plot.styleData.waterSpan)
                            else spectrum.position -= dx/width*spectrum.span
                            lastX = mouse.x
                        }
                        onReleased: function(mouse) {
                            if (dragged || marking) return
                            if (plot.enhanced) tune(mouse.x)
                            else offset.text = (((mouse.x/width-0.5)*spectrum.span+spectrum.position-0.5)*plot.rateHz/1000).toFixed(2)
                        }
                        onWheel: function(wheel) {
                            if (plot.enhanced && !(wheel.modifiers & Qt.ControlModifier))
                                plot.prepareHz(plot.targetHz + Math.sign(wheel.angleDelta.y)*plot.styleData.stepHz,0)
                            else if(waterAt(wheel.y)) {
                                const old=plot.styleData.waterSpan
                                const span=Math.max(.0005,Math.min(1,old*(wheel.angleDelta.y>0 ? .8 : 1.25)))
                                plot.waterWindow(span,plot.styleData.waterPosition+(wheel.x/width-.5)*(old-span))
                            } else {
                                spectrum.span *= wheel.angleDelta.y>0 ? 0.8 : 1.25
                                if(plot.enhanced) planner.align(plot.targetHz-plot.centerHz)
                            }
                        }
                    }
                    Repeater {
                        model: plot.enhanced ? monitor.bank.channels : []
                        delegate: Item {
                            id: planned
                            required property var modelData
                            required property int index
                            anchors.fill: parent
                            readonly property bool chosen: monitor.bank.active===modelData.id
                            ChannelMarker {
                                id: trace
                                width:chart.width; height:chart.plotHeight; y:chart.plotTop
                                startHz:plot.leftHz; spanHz:plot.widthHz
                                carrierHz:planned.modelData.hz
                                lowerHz:-planned.modelData.width/2; upperHz:planned.modelData.width/2
                                tint:planned.modelData.color
                                fillOpacity:planned.chosen ? .15 : .06
                            }
                            ChannelMarker {
                                width:chart.width; height:chart.waterHeight; y:chart.waterTop
                                startHz:plot.waterLeft; spanHz:plot.waterWidth
                                carrierHz:trace.carrierHz
                                lowerHz:trace.lowerHz; upperHz:trace.upperHz
                                tint:trace.tint; fillOpacity:trace.fillOpacity
                            }
                            Button {
                                id: vfoTag
                                objectName:"plannedVfo"+planned.modelData.id
                                visible:trace.cursorX>=0 && trace.cursorX<chart.width && y+height<=chart.plotTop+chart.plotHeight
                                enabled:!window.enduranceActive && !monitor.run
                                x:Math.max(0,Math.min(chart.width-width,trace.cursorX-width/2))
                                y:chart.plotTop+4+planned.index*23
                                width:52; height:21; padding:1
                                text:"VFO "+planned.modelData.id
                                contentItem:Text { text:vfoTag.text; color:trace.tint; horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter }
                                background:Rectangle { color:"#151c28";radius:4;border.color:trace.tint;border.width:planned.chosen?2:0 }
                                onClicked:channelPanel.pick(planned.modelData.id)
                            }
                        }
                    }
                    Repeater {
                        model: plot.enhanced && preferences.tuning.shape!=="OFF" ? 2 : 0
                        delegate: FilterPreview {
                            required property int index
                            width:chart.width
                            y:index ? chart.waterTop : chart.plotTop
                            height:index ? chart.waterHeight : chart.plotHeight
                            z:3
                            settings:preferences.tuning
                            startHz:index ? plot.waterLeft : plot.leftHz
                            spanHz:index ? plot.waterWidth : plot.widthHz
                            carrierHz:plot.targetHz
                            language:window.language
                            tint:preferences.tuning.tint || "#64eee2"
                            editable:plot.canEdit
                            onCommit: candidate=>{planner.error=preferences.configure(candidate)}
                        }
                    }
                }
                Item {
                    id: freqAxis
                    Layout.fillWidth: true
                    implicitHeight: plot.enhanced ? 0 : brand.text.readout.lineHeight
                    Layout.preferredHeight: plot.enhanced ? 0 : implicitHeight
                    Item {
                        width: parent.width
                        height: plot.enhanced ? chart.gap : parent.height
                        y: plot.enhanced ? chart.y-freqAxis.y+(chart.inverted ? chart.plotTop-chart.gap : chart.plotHeight) : 0
                        Rectangle { visible: plot.enhanced; anchors.fill: parent; color: chart.styled ? chart.sc.background : "#121f30" }
                        Repeater {
                            id: ticks
                            objectName: "rfTicks"
                            model: plot.enhanced ? chart.divisions.length : 5
                            delegate: Label {
                                required property int index
                                text: plot.enhanced ? (chart.divisions[index]?.text ?? "") : ((plot.leftHz+plot.widthHz*index/4)/1e6).toFixed(4)
                                color: chart.styled ? chart.sc.labels : "#c5d2e0"
                                font.family: brand.mono; font.pixelSize: brand.text.readout.size
                                anchors.verticalCenter: parent.verticalCenter
                                x: plot.enhanced ? Math.max(0, Math.min(parent.width-width, parent.width*(chart.divisions[index]?.fraction ?? 0)-width/2)) : parent.width * index / 4 - (index === 0 ? 0 : index === 4 ? width : width / 2)
                            }
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: planner.error ? tuningPanel.explain(planner.error) : !plot.enhanced ? tr("Колесо — масштаб · перетаскивание — обзор · щелчок — смещение канала · MHz", "Wheel: zoom · drag: pan · click: channel offset · MHz")
                          : plot.hasPending
                          ? tr("Выбрано ","Selected ") + (plot.targetHz/1e6).toFixed(6) + tr(" MHz · Нажмите «Применить» для перестройки", " MHz · Press Apply to tune")
                          : tr("Колесо и ← → — шаг · Shift + мышь — обзор · Ctrl + колесо — масштаб", "Wheel and ← → step · Shift + drag to pan · Ctrl + wheel to zoom")
                    color: muted; font.pixelSize: brand.text.caption.size
                }
            }
        }
    }
    footer: ColumnLayout {
        spacing: 0
        Rectangle {
            visible: String(receiver.status.error || "").length > 0
            Layout.fillWidth: true
            implicitHeight: errorLabel.implicitHeight + 18
            color: brand.colors.dangerSoft
            Label { id: errorLabel; anchors.fill: parent; anchors.margins: 9; text: receiver.status.error || ""; wrapMode: Text.WordWrap; color: brand.colors.danger }
        }
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 32
            color: surface
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                Label { font.family: brand.mono; font.pixelSize: brand.text.readout.size; text: (Number(receiver.status.rate || 0)/1e6).toFixed(3) + " MSPS"; color: muted }
                Label { font.family: brand.mono; font.pixelSize: brand.text.readout.size; text: tr("IQ разрывы: ", "IQ gaps: ") + Number(receiver.status.gaps || 0); color: muted; Layout.leftMargin: 14 }
                Label { font.family: brand.mono; font.pixelSize: brand.text.readout.size; text: tr("Очередь: ", "Queue: ") + Number(receiver.status.queueDepth || 0) + "/" + Number(receiver.status.queueCapacity || 0); color: muted; Layout.leftMargin: 14 }
                Label { font.family: brand.mono; font.pixelSize: brand.text.readout.size; text: "Audio underrun: " + Number(receiver.status.audioUnderruns || 0); color: muted; Layout.leftMargin: 14 }
                Label { font.family: brand.mono; font.pixelSize: brand.text.readout.size; text: Number(receiver.status.processingMs || 0).toFixed(2) + " ms/block"; color: muted; Layout.leftMargin: 14 }
                Item { Layout.fillWidth: true }
                Label { font.family: brand.mono; font.pixelSize: brand.text.readout.size; text: receiver.status.recording ? "● " + tr("Запись", "Recording") : tr("Локально · без телеметрии", "Local · no telemetry"); color: receiver.status.recording ? brand.colors.rec : muted }
                Button {
                    id: statusReportBug
                    objectName: "statusReportBug"
                    action: reportBugAction
                    Layout.leftMargin: brand.spacing["space-2"]
                    padding: 0
                    implicitHeight: brand.text.readout.lineHeight
                    font.family: brand.mono
                    font.pixelSize: brand.text.readout.size
                    background: Rectangle {
                        color: "transparent"
                        border.width: statusReportBug.visualFocus ? 1 : 0
                        border.color: brand.colors.focus
                        radius: 2
                    }
                    contentItem: Row {
                        spacing: 6
                        Canvas {
                            id: bugIcon
                            width: 16; height: 16
                            anchors.verticalCenter: parent.verticalCenter
                            property color ink: brand.colors.ok
                            onInkChanged: requestPaint()
                            onPaint: {
                                const c = getContext("2d")
                                c.reset()
                                c.scale(width / 24, height / 24)
                                c.strokeStyle = ink
                                c.lineWidth = 1.6
                                c.lineCap = "round"
                                c.lineJoin = "round"
                                function line(x1, y1, x2, y2) {
                                    c.moveTo(x1, y1); c.lineTo(x2, y2)
                                }
                                c.beginPath()
                                line(9, 4, 7, 2); line(15, 4, 17, 2)
                                c.moveTo(9, 8); c.lineTo(9, 7)
                                c.bezierCurveTo(9, 3, 15, 3, 15, 7); c.lineTo(15, 8)
                                line(8, 9, 5, 7); line(16, 9, 19, 7)
                                line(7, 13, 3, 13); line(17, 13, 21, 13)
                                line(8, 17, 5, 20); line(16, 17, 19, 20)
                                c.moveTo(12, 8)
                                c.bezierCurveTo(5, 8, 5, 20, 12, 20)
                                c.bezierCurveTo(19, 20, 19, 8, 12, 8)
                                line(12, 9, 12, 19); line(9, 13, 15, 13)
                                c.stroke()
                            }
                        }
                        Label {
                            text: statusReportBug.text
                            font: statusReportBug.font
                            color: brand.colors.ok
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                }
            }
        }
    }
    FileDialog { id: iqFile; title: tr("Открыть CF32 little-endian IQ", "Open CF32 little-endian IQ"); nameFilters: ["Raw IQ (*.cf32 *.iq *.raw)", "All files (*)"]; onAccepted: { window.filePath = selectedFile.toString(); sourcePanel.currentIndex = 1; tabs.currentIndex = 2 } }
    FileDialog { id: pluginFile; title: tr("Добавить проверенное расширение", "Add a trusted extension"); nameFilters: ["Plugin manifest (*.json)"]; onAccepted: receiver.loadPlugin(selectedFile.toString()) }
    FileDialog { id: diagnosticsFile; fileMode: FileDialog.SaveFile; defaultSuffix: "jsonl"; title: tr("Экспорт локальной диагностики", "Export local diagnostics"); onAccepted: receiver.exportDiagnostics(selectedFile.toString()) }
    FolderDialog { id: folder; title: tr("Папка для записей", "Recording folder"); onAccepted: window.recordingFolder = selectedFolder.toString() }
    Connections {
        target: receiver
        function onSpectrumReady(frame, frameId, readyUs) {
            const center = receiver.status.centerHz
            const rate = receiver.status.rate
            spectrum.present(frame, readyUs, center, rate)
            if(replayPanel.visible && !window.enduranceActive)
                replayPanel.receive(frame,readyUs,center,rate,String(window.device.id || "rx"))
            if(monitor.live) monitor.observe(frame,readyUs,center,rate)
            if(activity.parallel) activity.fft(frame,readyUs,center,rate)
            if (analysis.visible) analysis.receive(frame, readyUs, center, rate)
        }
        function onDevicesChanged() { window.restoreSource() }
    }
}
