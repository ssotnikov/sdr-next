import QtQuick
import QtQuick.Window
import QtTest
import QtQuick.Controls as Controls

TestCase {
    name: "ReceiverWindow"
    when: windowShown
    property var appWindow
    function initTestCase() {
        const component = Qt.createComponent("../../app/Main.qml")
        compare(component.status, Component.Ready, component.errorString())
        appWindow = component.createObject(null)
        verify(appWindow !== null)
        tryVerify(function() { return receiver.devices.length >= 2 }, 15000)
    }
    function cleanupTestCase() { receiver.stop(); appWindow.close(); appWindow.destroy() }
    function cleanup() { receiver.stop(); tryVerify(function() { return !receiver.status.running }, 10000) }
    function selectTestAudio() {
        verify(testAudioOutput, "Audio device use requires explicit opt-in")
        let index = -1
        let matches = 0
        for (let i = 0; i < receiver.audioOutputs.length; ++i) {
            if (receiver.audioOutputs[i] === testAudioName) { index = i; ++matches }
        }
        compare(matches, 1, "Named audio output must remain unique and available")
        receiver.setAudio(index, 0.02)
    }
    function test_waterfall_wrap_and_tile_order() {
        const window = Qt.createQmlObject(
            "import QtQuick; import SDR.Native 1.0; Window { width: 80; height: 400; visible: true; "
            + "SpectrumView { objectName: 'testSpectrum'; anchors.fill: parent; colorMap: 1 } }",
            appWindow)
        const item = findChild(window.contentItem, "testSpectrum")
        verify(item !== null)
        const dark = Array(2048).fill(-110)
        const bright = Array(2048).fill(-15)
        for (let i = 0; i <= 256; ++i)
            item.setFrame(i === 1 || i === 224 || i === 225 || i === 256 ? bright : dark)
        verify(waitForRendering(item))
        const image = testHooks.captureWindow(window)
        verify(image.width > 0 && image.height > 0)
        const x = Math.floor(image.width / 2)
        const row = (n) => Math.floor((144 + n + 0.5) * image.height / 400)
        for (const n of [0, 31, 32, 255])
            compare(testHooks.capturedPixel(x, row(n)).toString(), "#ffbf40", "Bright row " + n)
        for (const n of [1, 30, 33, 254])
            compare(testHooks.capturedPixel(x, row(n)).toString(), "#000000", "Dark row " + n)
        window.destroy()
    }
    function test_enhancedPanelDuringSyntheticRx() {
        if (testAudioOutput || testHackrf) skip("Synthetic RX only")
        const panel = findChild(appWindow, "spectrumSettings")
        const plot = findChild(appWindow, "spectrum")
        const channel = findChild(appWindow, "activeChannel")
        const field = findChild(appWindow, "channelOffset")
        const original = [panel.options, field.text, plot.span, plot.position, appWindow.language]
        try {
            receiver.start(0, {centerMHz:100, rate:2400000, offsetKHz:10, mode:"NFM"})
            tryVerify(() => receiver.status.running && receiver.status.offsetHz === 10000)
            const generation = testHooks.rxGeneration()
            panel.open()
            tryCompare(panel, "visible", true)
            panel.edit("active", true)
            panel.edit("split", 65)
            tryVerify(() => plot.display.active && channel.visible)
            compare(channel.lowerHz, -10000)
            compare(channel.upperHz, 10000)
            const current = channel.carrierHz
            plot.paused = true
            const samples = receiver.status.samples
            for (const language of ["en", "ru"]) {
                appWindow.language = language
                for (let n=0; n<6; ++n) {
                    panel.edit("water", n)
                    panel.edit("trace", 5-n)
                    compare(plot.display.water, n)
                }
            }
            tryVerify(() => receiver.status.samples > samples)
            panel.close()
            tryCompare(panel, "visible", false)
            tryCompare(plot, "paused", false)
            compare(panel.options.split, original[0].split)
            panel.edit("active", true)
            const pointer = findChild(appWindow, "spectrumPointer")
            mouseClick(pointer, Math.round(pointer.width*0.6), 30)
            verify(Number(field.text) > 10)
            compare(channel.carrierHz, current)
            compare(receiver.status.offsetHz, 10000)
            compare(testHooks.rxGeneration(), generation)
        } finally {
            panel.close()
            plot.paused = false
            panel.options = original[0]
            field.text = original[1]
            plot.span = original[2]
            plot.position = original[3]
            appWindow.language = original[4]
        }
    }
    function test_appearance_during_rx() {
        if (testAudioOutput || testHackrf) skip("Synthetic RX without audio output only")
        const plot = findChild(appWindow, "spectrum")
        const themes = findChild(appWindow, "themeSelector")
        const languages = findChild(appWindow, "languageSelector")
        const colors = findChild(appWindow, "waterfallSelector")
        const button = findChild(appWindow, "rxButton")
        const direct = findChild(appWindow, "directSetting")
        const oldDirect = direct.currentIndex
        const old = [appWindow.theme, appWindow.language, appWindow.accent, colors.currentIndex,
                     appWindow.width, appWindow.height]
        const accents = ["#ffb224", "#72d5d2", "#e8b979", "#a7c5f2"]
        try {
            appWindow.width = 1000
            appWindow.height = 650
            receiver.start(0, {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "WFM"})
            tryVerify(function() { return receiver.status.running && receiver.status.frames >= 4 })
            const generation = testHooks.rxGeneration()
            for (let i = 0; i < 6; ++i) {
                const theme = Math.floor(i / 2)
                const map = (i + 1) % 3
                const lang = i % 2
                const samples = Number(receiver.status.samples)
                const frames = testHooks.receivedFrames(plot)
                // Use the window property as the menu does, preserving selector bindings.
                appWindow.theme = theme
                appWindow.accent = accents[i % accents.length]
                direct.currentIndex = 2
                colors.currentIndex = map
                const color = plot.waterfallColor(0.4)
                appWindow.language = lang ? "en" : "ru"
                tryVerify(function() {
                    return Number(receiver.status.samples) > samples && testHooks.receivedFrames(plot) > frames + 2
                })
                compare(testHooks.rxGeneration(), generation)
                compare(receiver.status.running, true)
                compare(receiver.status.gaps, 0)
                compare(receiver.status.overflows, 0)
                compare(receiver.status.error, "")
                compare(button.text, lang ? "Stop" : "Остановить")
                compare(languages.currentIndex, lang)
                compare(themes.currentIndex, theme)
                compare(direct.currentIndex, 2)
                compare(themes.currentText, (lang ? ["Dark", "Light", "System"] : ["Тёмная", "Светлая", "Системная"])[theme])
                compare(colors.currentText, (lang ? ["Ocean", "Amber", "Next"] : ["Океан", "Янтарь", "Next"])[map])
                compare(colors.currentIndex, map)
                compare(plot.colorMap, map)
                compare(plot.waterfallColor(0.4), color)
                compare(appWindow.palette.accent, appWindow.accent)
                verify(button.mapToItem(appWindow.contentItem, button.width, 0).x <= appWindow.width)
                verify(testHooks.saveAppearance(appWindow, i))
            }
        } finally {
            appWindow.theme = old[0]
            appWindow.language = old[1]
            appWindow.accent = old[2]
            direct.currentIndex = oldDirect
            colors.currentIndex = old[3]
            appWindow.width = old[4]
            appWindow.height = old[5]
        }
    }
    function test_research_panels_during_rx() {
        const names = ["tuningPanel", "channelPanel", "activityPanel", "collectionPanel",
                       "replayPanel", "iqPanel", "dspSwlPanel", "mapAntennaPanel",
                       "satellitePanel", "decoderPanel"]
        const plot = findChild(appWindow, "spectrum")
        const rxButton = findChild(appWindow, "rxButton")
        const old = [appWindow.width, appWindow.height, appWindow.theme, appWindow.language]
        if (testAudioOutput) selectTestAudio()
        try {
            appWindow.width = appWindow.minimumWidth
            appWindow.height = appWindow.minimumHeight
            receiver.start(0, {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "WFM", squelch: -120})
            tryVerify(() => receiver.status.running && receiver.status.frames >= 5, 10000)
            const generation = testHooks.rxGeneration()
            for (let i = 0; i < names.length; ++i) {
                const panel = findChild(appWindow, names[i])
                verify(panel !== null, names[i])
                panel.open()
                try {
                    tryCompare(panel, "opened", true)
                    for (let variant = 0; variant < 4; ++variant) {
                        appWindow.theme = Math.floor(variant / 2)
                        appWindow.language = variant % 2 ? "en" : "ru"
                        const frames = testHooks.receivedFrames(plot)
                        tryVerify(() => testHooks.receivedFrames(plot) > frames)
                        verify(panel.visible && panel.width > 0 && panel.height > 0, names[i])
                        verify(panel.x >= 0 && panel.x + panel.width <= appWindow.width &&
                               panel.y >= 0 && panel.y + panel.height <= appWindow.height, names[i])
                        compare(testHooks.rxGeneration(), generation)
                        compare(appWindow.dark, variant < 2)
                        compare(rxButton.text, variant % 2 ? "Stop" : "Остановить")
                        if (variant === 0 && names[i] === "mapAntennaPanel") {
                            const map = findChild(panel, "worldMap")
                            verify(map !== null)
                            tryVerify(() => map.available)
                            map.requestPaint()
                            verify(waitForRendering(map))
                        }
                        verify(testHooks.saveAppearance(appWindow, 100 + i * 4 + variant))
                    }
                    const before = testHooks.receivedFrames(plot)
                    const result = testHooks.freezeGuiAndMeasure(250)
                    verify(result.running && result.sameGeneration, names[i])
                    verify(result.iqSamples >= 0.7 * result.rate * result.elapsedMs / 1000, names[i])
                    verify(result.fftFrames > 0, names[i])
                    tryVerify(() => testHooks.receivedFrames(plot) > before)
                    compare(receiver.status.gaps, 0)
                    compare(receiver.status.overflows, 0)
                    compare(receiver.status.error, "")
                    if (testAudioOutput) {
                        compare(receiver.audioOutputs[receiver.audioOutputIndex], testAudioName)
                        verify(receiver.status.audioFramesDelivered > 0)
                        compare(receiver.status.audioUnderruns, 0)
                        compare(receiver.status.audioDrops, 0)
                    }
                } finally {
                    panel.close()
                    tryCompare(panel, "visible", false)
                }
            }
        } finally {
            appWindow.width = old[0]
            appWindow.height = old[1]
            appWindow.theme = old[2]
            appWindow.language = old[3]
        }
    }
    function test_brand_theme() {
        const brand = findChild(appWindow, "brandTheme")
        verify(brand !== null)
        tryVerify(function() { return brand.fontsReady })
        verify(brand.sans.indexOf("IBM Plex Sans") >= 0)
        verify(brand.mono.indexOf("IBM Plex Mono") >= 0)
        compare(appWindow.font.pixelSize, 13)
        const frequency = findChild(appWindow, "frequencyField")
        compare(frequency.font.pixelSize, 32)
        verify(frequency.width >= frequency.contentWidth + frequency.leftPadding + frequency.rightPadding)
        compare(findChild(appWindow, "rxButton").height, 28)
        for (const name of ["themeSelector", "languageSelector"]) {
            const selector = findChild(appWindow, name)
            verify(selector.width >= selector.contentItem.contentWidth + selector.leftPadding + selector.rightPadding,
                name + " displays its selected text")
        }
        const spectrum = findChild(appWindow, "spectrum")
        const previousMap = spectrum.colorMap
        spectrum.colorMap = 2
        compare(spectrum.waterfallColor(0), "#0a0d10")
        compare(spectrum.waterfallColor(1), "#fff4e0")
        compare(spectrum.waterfallColor(0.4), "#0f6b8e")
        appWindow.theme = 0
        compare(appWindow.base, "#0a0d10")
        compare(spectrum.traceColor, "#8fd8ff")
        compare(brand.colors.traceFill, "#338fd8ff")
        appWindow.theme = 1
        compare(appWindow.base, "#f4f6f8")
        compare(appWindow.ink, "#0e141a")
        compare(spectrum.traceColor, "#0b5f8a")
        const hint = findChild(appWindow, "emptySpectrumHint")
        verify(hint.y + hint.height < spectrum.height * 0.36, "Idle hint stays on the theme surface")
        compare(brand.colors.traceFill, "#260b5f8a")
        appWindow.theme = 0
        spectrum.colorMap = previousMap
        const button = findChild(appWindow, "rxButton")
        button.forceActiveFocus(Qt.TabFocusReason)
        tryCompare(button, "visualFocus", true)
        verify(button.background.children[0].visible)
    }
    function test_graphics_startup() {
        compare(testHooks.graphicsFailure(true, false), "retry")
        compare(testHooks.graphicsFailure(false, false), "exit")
        compare(testHooks.graphicsFailure(true, true), "stay")
        compare(testHooks.graphicsFailure(false, true), "stay")
    }
    function test_spectrum_trace_pixels() {
        const window = Qt.createQmlObject(
            "import QtQuick; import SDR.Native 1.0; Window { width: 800; height: 400; visible: true; "
            + "color: 'magenta'; SpectrumView { objectName: 'tracePlot'; x: 60; width: 680; height: 400 } }", appWindow)
        try {
            const plot = findChild(window, "tracePlot")
            for (const color of ["#8fd8ff", "#0b5f8a"]) {
                plot.traceColor = color
                plot.setFrame(Array(2048).fill(-60))
                verify(waitForRendering(plot))
                const image = testHooks.captureWindow(window)
                const x = Math.floor(image.width * 0.3)
                const y = Math.floor(image.height * 0.18)
                for (const fraction of [0.03, 0.97]) {
                    const margin = Math.floor(image.width * fraction)
                    for (let row = Math.ceil(image.height * 0.36); row < image.height; ++row)
                        compare(testHooks.capturedPixel(margin, row).toString(), "#ff00ff",
                                "Waterfall must stay inside the plot")
                }
                verify([-2, -1, 0, 1, 2].some(dy =>
                    testHooks.capturedPixel(x, y + dy).toString() === color),
                    "Visible -60 dBFS trace " + color)
            }
        } finally {
            window.destroy()
        }
    }
    function test_screen_scale() {
        const image = testHooks.captureWindow(appWindow)
        const dpr = appWindow.screen.devicePixelRatio
        console.info("Window platform", Qt.platform.pluginName)
        console.info("Window DPR", dpr, "capture", image.width, image.height)
        verify(Math.abs(image.width - appWindow.width * dpr) <= 1)
        verify(Math.abs(image.height - appWindow.height * dpr) <= 1)
    }
    function test_panel_layout() {
        const panel = findChild(appWindow, "controlPanel")
        const tabs = findChild(panel, "panelTabs")
        verify(!!tabs)
        const old = [appWindow.width, appWindow.height, appWindow.language, tabs.currentIndex]
        try {
            appWindow.width = 1000
            appWindow.height = 650
            for (let language = 0; language < 2; ++language) {
                appWindow.language = language ? "en" : "ru"
                for (let i = 0; i < 3; ++i) {
                    mouseClick(tabs.itemAt(i))
                    tryCompare(tabs, "currentIndex", i)
                    wait(100)
                    compare(findChild(panel, "sourcePanel").visible, i === 0)
                    compare(findChild(panel, "waterfallSelector").visible, i === 1)
                    if (i > 0) {
                        const view = findChild(panel, i === 1 ? "audioScroll" : "filesScroll")
                        const last = findChild(panel, i === 1 ? "accentRow" : "exportDiagnostics")
                        verify(view.visible && last.visible)
                        const top = tabs.mapToItem(appWindow.contentItem, 0, 0).y
                        const footer = appWindow.footer.y
                        const flick = view.contentItem
                        flick.contentY = 0
                        if (i === 2) {
                            compare(last.text, language ? "Export diagnostics…" : "Экспорт диагностики…")
                            verify(flick.contentHeight > view.height)
                        }
                        if (flick.contentHeight > view.height) {
                            mouseWheel(view, 8, 8, 0, -360)
                            tryVerify(function() { return flick.atYEnd && !flick.moving })
                        }
                        const y = last.mapToItem(view, 0, 0).y
                        verify(last.mapToItem(view, last.width, 0).x <= view.contentWidth + 1)
                        verify(y >= -1 && y + last.height <= view.height + 1, "Last control fully visible")
                        compare(tabs.mapToItem(appWindow.contentItem, 0, 0).y, top)
                        compare(appWindow.footer.y, footer)
                    }
                    verify(testHooks.saveAppearance(appWindow, 10 + language * 3 + i))
                }
            }
            appWindow.height = 900
            for (const name of ["filesScroll", "audioScroll"]) {
                const view = findChild(panel, name)
                tabs.currentIndex = name === "filesScroll" ? 2 : 1
                tryVerify(function() { return view.contentHeight <= view.height })
                tryCompare(view.contentItem, "contentY", 0)
            }
        } finally {
            tabs.currentIndex = old[3]
            appWindow.language = old[2]
            appWindow.width = old[0]
            appWindow.height = old[1]
        }
    }
    function test_brand_minimum_window() {
        const oldWidth = appWindow.width
        const oldHeight = appWindow.height
        appWindow.width = 1000
        appWindow.height = 650
        wait(100)
        const rx = findChild(appWindow, "rxButton")
        const frequency = findChild(appWindow, "frequencyField")
        const point = rx.mapToItem(appWindow.contentItem, rx.width, 0)
        verify(point.x <= appWindow.width, "Tuning controls fit the minimum window")
        verify(frequency.width >= frequency.contentWidth + frequency.leftPadding + frequency.rightPadding)
        appWindow.width = oldWidth
        appWindow.height = oldHeight
    }
    function test_window_header() {
        verify(appWindow.flags & Qt.FramelessWindowHint)
        const titleBar = findChild(appWindow, "windowTitleBar")
        const logo = findChild(appWindow, "titleLogo")
        tryCompare(logo, "status", Image.Ready)
        compare(logo.width, 24)
        compare(logo.height, 24)
        compare(logo.mapToItem(titleBar, 0, 0).y, 10)
        const mark = findChild(appWindow, "titleWordmark")
        compare(mark.mapToItem(titleBar, 0, 0).x - logo.mapToItem(titleBar, 24, 0).x, 8)
        const sdr = findChild(appWindow, "wordmarkSdr")
        const next = findChild(appWindow, "wordmarkNext")
        compare(sdr.text, "SDR")
        compare(next.text, "Next")
        compare(sdr.font.pixelSize, 16)
        compare(next.font.pixelSize, 16)
        compare(sdr.font.weight, Font.DemiBold)
        compare(next.font.weight, Font.DemiBold)
        const resize = findChild(appWindow, "windowResizeHandles")
        compare(titleBar.height, 44)
        const drag = findChild(appWindow, "titleDragRegion")
        verify(drag.width > 400)
        compare(drag.height, 44)
        compare(findChild(appWindow, "mainMenuButton").width, 34)
        compare(findChild(appWindow, "maximizeButton").width, 46)
        compare(resize.width, appWindow.width)
        compare(resize.height, appWindow.height)
        appWindow.theme = 0
        compare(sdr.color, "#e6ebf0")
        compare(next.color, "#ffb224")
        appWindow.theme = 1
        verify(logo.visible && logo.status === Image.Ready)
        compare(sdr.color, "#0e141a")
        compare(next.color, "#8a4b00")
        appWindow.theme = 0
        const width = appWindow.width, height = appWindow.height
        titleBar.toggleMaximized()
        tryCompare(appWindow, "visibility", Window.Maximized)
        compare(resize.enabled, false)
        titleBar.toggleMaximized()
        tryCompare(appWindow, "visibility", Window.Windowed)
        compare(resize.enabled, true)
        appWindow.width = width; appWindow.height = height
    }
    function test_menu_keyboard_during_rx() {
        findChild(appWindow, "sourceSelector").currentIndex = 0
        findChild(appWindow, "rateSelector").editText = "2400000"
        appWindow.start()
        tryVerify(function() { return receiver.status.running }, 10000)
        appWindow.requestActivate()
        const menu = findChild(appWindow, "mainMenu")
        mouseClick(findChild(appWindow, "mainMenuButton"))
        tryCompare(menu, "visible", true)
        compare(findChild(appWindow, "rxEscapeShortcut").enabled, false)
        compare(findChild(appWindow, "rxSpaceShortcut").enabled, false)
        keyClick(Qt.Key_Escape)
        tryCompare(menu, "visible", false)
        compare(receiver.status.running, true)
        keyClick(Qt.Key_F10)
        tryCompare(menu, "visible", true)
        keyClick(Qt.Key_Escape)
        tryCompare(menu, "visible", false)
        compare(receiver.status.running, true)
        const oldSide = appWindow.panelRight
        findChild(appWindow, "movePanelAction").trigger()
        compare(appWindow.panelRight, !oldSide)
        findChild(appWindow, "movePanelAction").trigger()
        compare(appWindow.panelRight, oldSide)
    }
    function test_endurance_controls_locked() {
        try {
            appWindow.enduranceActive = true
            compare(findChild(appWindow, "mainMenuButton").enabled, false)
            compare(findChild(appWindow, "mainMenuShortcut").enabled, false)
            compare(findChild(appWindow, "menuRx").enabled, false)
            compare(findChild(appWindow, "rxSpaceShortcut").enabled, false)
            compare(findChild(appWindow, "rxEscapeShortcut").enabled, false)
            compare(findChild(appWindow, "rxButton").enabled, false)
            compare(findChild(appWindow, "controlPanel").enabled, false)
        } finally {
            appWindow.enduranceActive = false
        }
        compare(findChild(appWindow, "rxSpaceShortcut").enabled, true)
        compare(findChild(appWindow, "rxEscapeShortcut").autoRepeat, false)
    }
    function test_receiver_and_workspace() {
        const sources = findChild(appWindow, "sourceSelector")
        const rate = findChild(appWindow, "rateSelector")
        const rx = findChild(appWindow, "rxButton")
        verify(sources && rate && rx)
        sources.currentIndex = 0
        rate.editText = "2400000"
        mouseClick(rx)
        tryVerify(function() { return receiver.status.running }, 10000)
        const mainPlot = findChild(appWindow, "spectrum")
        verify(mainPlot !== null)
        const baseline = testHooks.receivedFrames(mainPlot)
        const initialFrames = Number(receiver.status.frames)
        tryVerify(function() { return receiver.status.frames > initialFrames + 20 }, 10000)
        verify(testHooks.receivedFrames(mainPlot) > baseline, "Main QML plot received FFT data")
        compare(receiver.status.error, "")
        compare(receiver.status.gaps, 0)
        const spectrum = findChild(appWindow, "spectrum")
        spectrum.span = 0.5
        compare(spectrum.span, 0.5)
        spectrum.position = 0.99
        verify(spectrum.position <= 0.75)
        appWindow.theme = 1
        compare(appWindow.dark, false)
        appWindow.theme = 0
        compare(appWindow.dark, true)
        appWindow.language = "en"
        compare(rx.text, "Stop")
        appWindow.language = "ru"
        appWindow.panelRight = true
        wait(100)
        verify(findChild(appWindow, "controlPanel").x > findChild(appWindow, "plotPanel").x)
        appWindow.panelRight = false
        mouseClick(rx)
        tryVerify(function() { return !receiver.status.running }, 10000)
    }
    function test_workspace_persistence() {
        if (testAudioOutput || testHackrf) skip("Workspace check uses isolated settings")
        const panel = findChild(appWindow, "controlPanel")
        const plot = findChild(appWindow, "plotPanel")
        const colors = findChild(appWindow, "waterfallSelector")
        const old = [appWindow.panelRight, panel.width, appWindow.theme, colors.currentIndex,
                     appWindow.language, appWindow.accent]
        try {
            for (const right of [true, false]) {
                appWindow.panelRight = right
                const width = right ? 319 : 286
                panel.Controls.SplitView.preferredWidth = width
                tryCompare(panel, "width", width)
                tryVerify(function() { return right ? panel.x > plot.x : panel.x < plot.x })
                appWindow.theme = right ? 1 : 0
                appWindow.language = right ? "en" : "ru"
                appWindow.accent = right ? "#72d5d2" : "#ffb224"
                colors.currentIndex = right ? 0 : 1
                appWindow.save()
                const component = Qt.createComponent("../../app/Main.qml")
                compare(component.status, Component.Ready, component.errorString())
                const reopened = testHooks.reopenWorkspace(component)
                verify(reopened !== null)
                try {
                    const side = findChild(reopened, "controlPanel")
                    const spectrum = findChild(reopened, "plotPanel")
                    tryCompare(side, "width", width)
                    tryVerify(function() { return right ? side.x > spectrum.x : side.x < spectrum.x })
                    compare(reopened.panelRight, right)
                    compare(reopened.width, appWindow.width)
                    compare(reopened.height, appWindow.height)
                    compare(reopened.theme, appWindow.theme)
                    compare(findChild(reopened, "spectrum").colorMap, colors.currentIndex)
                    compare(reopened.language, appWindow.language)
                    compare(reopened.accent, appWindow.accent)
                    const tabs = side.children[0].children.find(item => item instanceof Controls.TabBar)
                    verify(tabs !== undefined)
                    compare(tabs.count, 3)
                    for (const index of [1, 2, 0]) {
                        mouseClick(tabs.itemAt(index))
                        tryCompare(tabs, "currentIndex", index)
                        compare(findChild(side, "waterfallSelector").visible, index === 1)
                        compare(findChild(side, "sourcePanel").visible, index === 0)
                    }
                } finally {
                    reopened.close()
                    reopened.destroy()
                }
            }
        } finally {
            appWindow.panelRight = old[0]
            panel.Controls.SplitView.preferredWidth = old[1]
            appWindow.theme = old[2]
            colors.currentIndex = old[3]
            appWindow.language = old[4]
            appWindow.accent = old[5]
            tryCompare(panel, "width", old[1])
            appWindow.save()
        }
    }
    function test_relative_power_units() {
        compare(appWindow.formatPower(0), "0.0 dBFS")
        compare(appWindow.formatPower(-6.02), "-6.0 dBFS")
        compare(appWindow.formatPower(undefined), "-120.0 dBFS")
    }
    function test_spectrum_header() {
        const plot = findChild(appWindow, "spectrum")
        const readout = findChild(appWindow, "powerReadout")
        const reset = findChild(appWindow, "resetSpectrum")
        const original = [plot.span, plot.position, appWindow.language]
        try {
            for (const language of ["ru", "en"]) {
                appWindow.language = language
                plot.span = 0.5
                plot.position = 0.75
                tryVerify(function() { return plot.width > 0 && reset.width > 0 })
                verify(readout.text.endsWith(" dBFS"))
                compare(reset.text, "1:1")
                verify(readout.mapToItem(reset, readout.width, 0).x <= 0)
                verify(reset.mapToItem(plot, reset.width, reset.height).x <= plot.width + 1)
                verify(reset.mapToItem(plot, 0, reset.height).y <= 0)
                mouseClick(reset)
                compare(plot.span, 1)
                compare(plot.position, 0.5)
            }
        } finally {
            plot.span = original[0]
            plot.position = original[1]
            appWindow.language = original[2]
        }
    }
    function test_rf_tick_positions() {
        const plot = findChild(appWindow, "spectrum")
        const ticks = findChild(appWindow, "rfTicks")
        const original = [plot.span, plot.position]
        try {
            for (const [span, center] of [[1, 0.5], [0.5, 0.25], [0.5, 0.75]]) {
                plot.span = span
                plot.position = center
                tryVerify(function() { return plot.width > 0 && ticks.itemAt(4).width > 0 })
                const grid = findChild(appWindow, "rfGrid")
                for (let j = 0; j < 2; ++j)
                    verify(Math.abs(grid.itemAt(j).x - plot.width * (2 * j + 1) / 4) <= 1)
                for (let i = 0; i < 5; ++i) {
                    const label = ticks.itemAt(i)
                    const anchor = i === 0 ? 0 : i === 4 ? label.width : label.width / 2
                    const x = label.mapToItem(plot, anchor, 0).x
                    const expected = plot.width * i / 4
                    verify(Math.abs(x - expected) <= 1, "Tick " + i + " at " + x + " expected " + expected)
                    verify(label.width >= label.contentWidth, "Unclipped RF label " + i)
                }
            }
        } finally {
            plot.span = original[0]
            plot.position = original[1]
        }
    }
    function test_waterfall_tone_coordinates() {
        if (testAudioOutput || testHackrf) skip("Synthetic IQ only")
        const window = Qt.createQmlObject(
            "import QtQuick; import SDR.Native 1.0; Window { width: 1024; height: 400; visible: true; "
            + "SpectrumView { objectName: 'tonePlot'; anchors.fill: parent; colorMap: 1 } }", appWindow)
        const plot = findChild(window, "tonePlot")
        let latest = null
        const observe = function(frame) { latest = frame }
        receiver.spectrumReady.connect(observe)
        try {
            for (const sign of [-1, 1]) {
                latest = null
                receiver.start(0, {centerMHz: 100, rate: 1024000, offsetKHz: sign * 256, mode: "AM"})
                tryVerify(function() { return latest && latest[1024 + sign * 512] > -7 }, 5000)
                const tone = latest
                receiver.stop()
                tryVerify(function() { return !receiver.status.running }, 5000)
                plot.span = 1
                plot.setFrame(tone)
                wait(150)
                plot.setFrame(Array(2048).fill(-110))
                for (const span of [1, 0.5]) {
                    plot.span = span
                    plot.position = span === 1 ? 0.5 : 0.5 + sign * 0.25
                    plot.setFrame(tone)
                    verify(waitForRendering(plot))
                    const image = testHooks.captureWindow(window)
                    verify(image.width > 0 && image.height > 0)
                    const x = Math.floor(image.width * (span === 1 ? 0.5 + sign * 0.25 : 0.5))
                    const y = row => Math.floor((144 + row + 0.5) * image.height / 400)
                    const hot = row => [-1, 0, 1].some(dx =>
                        testHooks.capturedPixel(x + dx, y(row)).toString() === "#ffbf40")
                    verify(hot(0), "Newest tone in expected RF column")
                    const gap = span === 1 ? 1 : 2
                    verify(!hot(gap) && hot(gap + 1), "One blank frame despite delivery pause")
                    compare(testHooks.capturedPixel(Math.floor(image.width / 8), y(0)).toString() === "#ffbf40", false)
                }
            }
        } finally {
            receiver.spectrumReady.disconnect(observe)
            window.destroy()
        }
    }
    function test_signed_spectrum_scale() {
        const plot = findChild(appWindow, "spectrum")
        const ticks = findChild(appWindow, "rfTicks")
        const oldSpan = plot.span, oldPosition = plot.position, oldMap = plot.colorMap
        let peak = -1, level = -120
        const observe = function(frame) {
            let bin = 0
            for (let i = 1; i < frame.length; ++i)
                if (frame[i] > frame[bin]) bin = i
            peak = bin
            level = frame[bin]
        }
        receiver.spectrumReady.connect(observe)
        try {
            for (const sign of [-1, 1]) {
                peak = -1
                plot.span = 1
                receiver.start(0, {centerMHz: 100, rate: 1024000, offsetKHz: sign * 256, mode: "AM"})
                tryVerify(function() { return receiver.status.running && peak === 1024 + sign * 512 }, 10000)
                const expected = sign < 0 ? "99.7440" : "100.2560"
                compare(ticks.itemAt(2 + sign).text, expected)
                const before = level
                verify(Math.abs(before + 6.0206) <= 0.5)
                plot.span = 0.5
                plot.position = sign < 0 ? 0.25 : 0.75
                plot.colorMap = oldMap === 0 ? 1 : 0
                compare(ticks.itemAt(2).text, expected)
                peak = -1
                tryVerify(function() { return peak === 1024 + sign * 512 }, 5000)
                verify(Math.abs(level - before) <= 0.5)
                receiver.stop()
                tryVerify(function() { return !receiver.status.running }, 10000)
            }
        } finally {
            receiver.spectrumReady.disconnect(observe)
            plot.span = oldSpan
            plot.position = oldPosition
            plot.colorMap = oldMap
        }
    }
    function test_recording_failure_recovery() {
        if (testAudioOutput) skip("Recording check uses the audio-free default test mode")
        const folder = testHooks.recordingFolder()
        verify(folder.length > 0)
        receiver.start(0, {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "WFM"})
        tryVerify(function() { return receiver.status.running }, 10000)
        receiver.record(folder + "/missing", true, false)
        function visibleError() {
            for (const panel of appWindow.footer.children)
                for (const label of panel.children)
                    if (label.visible && label.width > 0 && label.height > 0 &&
                            String(label.text).includes("Recording incomplete"))
                        return true
            return false
        }
        tryVerify(visibleError, 10000)
        verify(receiver.status.error.includes("folder does not exist"))
        verify(!receiver.status.recording)
        const before = receiver.status.samples
        tryVerify(function() { return receiver.status.running && receiver.status.samples > before })
        receiver.record(folder, true, false)
        tryVerify(function() { return receiver.status.recording && receiver.status.recordingQueuePeak > 0 }, 10000)
        verify(!visibleError())
        receiver.stopRecording()
        tryVerify(function() { return !receiver.status.recording }, 10000)
        compare(receiver.status.error, "")
        verify(testHooks.hasRecordedAudio())
        verify(receiver.status.running)
        compare(receiver.status.overflows, 0)
        compare(receiver.status.gaps, 0)
    }
    function test_slow_gui_preserves_rx_and_fresh_fft_data() {
        return [100, 250, 500, 600, 1000, 2000, 5000].map(ms => ({tag: ms + "ms", ms: ms}))
    }
    function test_slow_gui_preserves_rx_and_fresh_fft(data) {
        if (testAudioOutput) skip("GUI isolation check uses the audio-free default test mode")
        receiver.start(0, {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "AM"})
        tryVerify(function() { return receiver.status.running && receiver.status.frames >= 4 }, 10000)
        const window = Qt.createQmlObject(
            "import QtQuick; import SDR.Native 1.0; Window { width: 1024; height: 400; visible: true; "
            + "SpectrumView { objectName: 'slowPlot'; anchors.fill: parent } }", appWindow)
        const plot = findChild(window.contentItem, "slowPlot")
        verify(plot !== null)
        let received = 0
        let forward = false
        let firstId = 0
        const route = function(frame, id) {
            ++received
            if (forward) {
                if (!firstId) firstId = id
                plot.setFrame(frame)
            }
        }
        receiver.spectrumReady.connect(route)
        try {
            plot.setFrame(Array(2048).fill(-120))
            verify(waitForRendering(plot))
            const captureCenter = function() {
                const size = testHooks.captureWindow(window)
                verify(size.width > 0 && size.height > 0)
                const x = Math.floor(size.width / 2)
                const y = Math.floor(size.height * (0.36 + 0.5 * 0.64 / 256))
                return [-2, -1, 0, 1, 2].map(dx => testHooks.capturedPixel(x + dx, y).toString())
            }
            const blank = captureCenter()
            const delivered = received
            const result = testHooks.freezeGuiAndMeasure(data.ms)
            console.info("Slow GUI: " + JSON.stringify(result))
            compare(received, delivered, "GUI callbacks remain blocked inside the measured interval")
            compare(result.running, true)
            compare(result.sameGeneration, true)
            compare(result.overflows, 0)
            verify(result.queueDepth <= result.queueCapacity)
            verify(result.iqSamples >= 0.7 * result.rate * result.elapsedMs / 1000,
                "RX makes real-time progress before GUI polling resumes")
            verify(result.fftFrames >= Math.max(1, Math.floor(data.ms / 100)), "DSP publishes fresh spectra during the GUI stall")
            verify(Math.abs(result.peakBin - result.fftBins / 2) <= 1,
                "AM carrier remains at the expected FFT center")
            forward = true
            tryVerify(function() { return received > delivered }, 5000)
            verify(waitForRendering(plot))
            verify(firstId >= result.latestFrame, "First resumed publication is current")
            const changed = captureCenter().some((color, i) => color !== blank[i])
            verify(changed, "The resumed waterfall displays the actual fresh carrier")
            compare(receiver.status.audioSinkState, -1)
        } finally {
            receiver.spectrumReady.disconnect(route)
            window.destroy()
        }
    }
    function test_configuration_outcome_api() {
        receiver.start(0, {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "WFM",
            gain: 999, ppm: 999, biasT: true, directSampling: 2})
        tryVerify(function() { return receiver.status.running }, 10000)
        compare(receiver.status.configurationResult, "applied")
        if (!testAudioOutput) compare(receiver.status.audioSinkState, -1)
        verify(receiver.status.configurationMessage.length > 0)
        compare(receiver.status.gain, 0)
        compare(receiver.status.ppm, 0)
        compare(receiver.status.biasT, false)
        compare(receiver.status.directSampling, 0)
        receiver.start(0, {centerMHz: 101, rate: 1200000, offsetKHz: 0, mode: "WFM"})
        tryVerify(function() { return receiver.status.rate === 1200000 }, 10000)
        compare(receiver.status.configurationResult, "restart")
        compare(receiver.status.running, true)
    }
    function test_audio_continues_during_gui_stall() {
        if (!testAudioOutput) skip("Physical audio output requires SDR_TEST_AUDIO_OUTPUT=1")
        selectTestAudio()
        receiver.start(0, {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "WFM", squelch: -120})
        tryVerify(function() { return receiver.status.running && receiver.status.audioFramesDelivered > 10000 }, 10000)
        wait(500)
        for (const delay of [220, 600]) {
            const before = receiver.status.audioFramesDelivered
            const result = testHooks.freezeGuiAndMeasure(delay)
            verify(result.running && result.sameGeneration)
            verify(result.iqSamples >= delay * 2400 * 0.8, "IQ keeps flowing while GUI is blocked")
            wait(100)
            verify(receiver.status.audioFramesDelivered >= before + delay * 24,
                   "Real output keeps consuming during the GUI stall")
            compare(receiver.status.overflows, 0)
            compare(receiver.status.audioDrops, 0)
            compare(receiver.status.audioUnderruns, 0)
        }
    }
    function test_file_audio_eof() {
        const path = testHooks.amIqFixture().toString()
        verify(path.length > 0)
        let index = -1
        for (let i = 0; i < receiver.devices.length; ++i)
            if (receiver.devices[i].id === "file") index = i
        verify(index >= 0)
        if (testAudioOutput) selectTestAudio()
        receiver.start(index, {file: path, centerMHz: 100, rate: 1000000,
                               mode: "AM", offsetKHz: 0, squelch: -120})
        tryVerify(function() { return receiver.status.running && receiver.status.samples >= 500000 }, 10000)
        if (testAudioOutput) {
            tryVerify(function() { return receiver.status.audioFramesDelivered >= 48000 }, 5000)
            compare(receiver.audioOutputs[receiver.audioOutputIndex], testAudioName)
            compare(receiver.status.audioUnderruns, 0)
            compare(receiver.status.audioDrops, 0)
        }
        tryVerify(function() { return !receiver.status.running && receiver.status.audioSinkState === -1 }, 10000)
        compare(receiver.status.error, "")
        compare(receiver.status.samples, 3000000)
        compare(receiver.status.overflows, 0)
        compare(receiver.status.audioQueuedFrames, 0)
    }
    function test_synthetic_audio_continuity() {
        if (!testAudioOutput) skip("Physical audio output requires SDR_TEST_AUDIO_OUTPUT=1")
        selectTestAudio()
        receiver.start(0, {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "WFM", squelch: -120})
        tryVerify(function() { return receiver.status.audioFramesDelivered > 0 }, 10000)
        wait(3500)
        console.info("Synthetic audio: " + JSON.stringify(receiver.status))
        compare(receiver.status.error, "")
        compare(receiver.status.overflows, 0)
        compare(receiver.status.audioDrops, 0)
        compare(receiver.status.audioUnderruns, 0)
    }
    function test_audio_reconfigure_and_output_recovery() {
        if (!testAudioOutput) skip("Physical audio output requires SDR_TEST_AUDIO_OUTPUT=1")
        selectTestAudio()
        const config = {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "WFM", squelch: -120}
        receiver.start(0, config)
        tryVerify(function() { return receiver.status.audioSinkElapsedUs > 1000000 }, 10000)
        config.rate = 1200000
        receiver.start(0, config)
        tryVerify(function() { return receiver.status.running && receiver.status.rate === 1200000 }, 10000)
        verify(receiver.status.audioSinkElapsedUs < 1000000, "Reconfigure must discard the old audio sink")
        tryVerify(function() { return receiver.status.audioFramesDelivered > 0 }, 10000)
        receiver.setAudio(receiver.audioOutputs.length, 0.02)
        tryCompare(receiver, "audioOutputIndex", -1)
        tryVerify(function() { return receiver.status.error.indexOf("unavailable") >= 0 }, 10000)
        compare(receiver.status.running, true)
        compare(receiver.status.audioSinkState, -1)
        const delivered = receiver.status.audioFramesDelivered
        selectTestAudio()
        tryVerify(function() { return receiver.status.error === "" && receiver.status.audioSinkState === 0 }, 10000)
        tryVerify(function() { return receiver.status.audioFramesDelivered > delivered }, 10000)
        compare(receiver.audioOutputs[receiver.audioOutputIndex], testAudioName)
        receiver.stop()
        tryVerify(function() { return !receiver.status.running && receiver.status.audioSinkState === -1 }, 10000)
        compare(receiver.status.audioQueuedFrames, 0)
    }
    function test_hackrf_rx() {
        if (!testHackrf) skip("Physical HackRF test requires SDR_TEST_HACKRF=1")
        let index = -1
        for (let i=0; i<receiver.devices.length; ++i)
            if (String(receiver.devices[i].id).indexOf("device:org.sdr.device.hackrf:") === 0) index = i
        verify(index >= 0, "HackRF must be connected")
        const initial = Number(receiver.status.frames)
        receiver.start(index, {centerMHz: 100, rate: 2400000, offsetKHz: 0, mode: "WFM", gain: 16, ppm: 0, biasT: false, directSampling: 0, squelch: -120})
        tryVerify(function() { return receiver.status.running }, 10000)
        tryVerify(function() { return receiver.status.frames > initial + 40 }, 10000)
        compare(receiver.status.error, "")
        compare(receiver.status.gaps, 0)
        console.info("HackRF short GUI RX: " + JSON.stringify(receiver.status))
        compare(receiver.status.audioUnderruns, 0)
        receiver.stop()
        tryVerify(function() { return !receiver.status.running }, 10000)
    }
    function test_saved_source_identity() {
        const devices = [{id:"synthetic"},{id:"device:vendor.one:key"}]
        compare(appWindow.sourceIndex("soapy:key", devices), 1)
        compare(appWindow.sourceIndex("device:vendor.one:key", devices), 1)
        compare(appWindow.sourceIndex("soapy:missing", devices), -1)
        compare(appWindow.sourceIndex("device:missing:key", devices), -1)
        devices.push({id:"device:vendor.two:key"})
        compare(appWindow.sourceIndex("soapy:key", devices), -1)
    }
    function test_unsupported_settings_not_sent() {
        findChild(appWindow,"sourceSelector").currentIndex=0
        const ppm=findChild(appWindow,"ppmSetting")
        const bias=findChild(appWindow,"biasSetting")
        const direct=findChild(appWindow,"directSetting")
        const previous=[ppm.text,bias.checked,direct.currentIndex]
        ppm.text="25"; bias.checked=true; direct.currentIndex=2
        const parameters=appWindow.parameters()
        compare(parameters.ppm,0)
        compare(parameters.biasT,false)
        compare(parameters.directSampling,0)
        const saved = findChild(appWindow, "sourcePanel").savedValues()
        compare(saved.ppm, "25")
        compare(saved.biasT, true)
        compare(saved.directSampling, 2)
        ppm.text=previous[0]; bias.checked=previous[1]; direct.currentIndex=previous[2]
    }
}
