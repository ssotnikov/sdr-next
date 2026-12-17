import QtQuick
import QtTest

TestCase {
    name: "ProfileAnalysis"
    when: windowShown
    property var workspace
    function initTestCase() {
        const c = Qt.createComponent("../../app/Main.qml")
        compare(c.status, Component.Ready, c.errorString())
        workspace = c.createObject(null)
        verify(workspace !== null)
    }
    function cleanupTestCase() {
        workspace.destroy()
    }
    function test_preview_does_not_change_selection() {
        const dialog = findChild(workspace,"appearanceDialog")
        const view = findChild(workspace,"spectrum")
        const old = JSON.stringify(dialog.saved)
        const trace = view.traceColor
        try {
            dialog.open()
            tryCompare(dialog,"visible",true)
            dialog.choose(1,"builtin:classic-teal")
            dialog.showDraft(false)
            compare(view.traceColor,"#7ee4e0")
            compare(JSON.stringify(dialog.saved),old)
        } finally {
            dialog.close()
            tryCompare(dialog,"visible",false)
        }
        tryCompare(view,"traceColor",trace)
        compare(JSON.stringify(dialog.saved),old)
    }
    function test_markers_pause_grid() {
        const settings = findChild(workspace,"spectrumSettings")
        const view = findChild(workspace,"spectrum")
        const tools = findChild(workspace,"analysisTools")
        const options = settings.options
        const original = view.paused
        try {
            settings.edit("active",true)
            tools.opened=true
            tryCompare(tools,"visible",true)
            const values=Array(2048).fill(-100)
            values[1024]=-60
            values[1026]=-80
            const center=tools.plot.centerHz, rate=tools.plot.rateHz
            view.paused=false
            tools.receive(values,1000000,center,rate)
            tools.selected=1
            tools.place(.5,true)
            compare(tools.a.hz,center)
            tools.selected=2
            tools.setMarker(center+2*rate/2048)
            compare(tools.b.db-tools.a.db,-20)
            view.paused=true
            values[1024]=-90
            tools.receive(values,2000000,center,rate)
            compare(tools.a.db,-60)
            view.paused=false
            tools.receive(values,3000000,center+rate,rate)
            compare(tools.a,null)
            compare(tools.markers[0],center)
        } finally {
            tools.opened=false
            settings.options=options
            view.paused=original
        }
    }
}
