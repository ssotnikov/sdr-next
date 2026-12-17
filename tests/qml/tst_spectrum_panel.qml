import QtQuick
import QtTest
import SDR.Native 1.0
import "../../app" as App

TestCase {
    name: "SpectrumPanel"
    when: windowShown
    Component {
        id: fixture
        Window {
            width: 800
            height: 424
            visible: true
            color: "#080f24"
            property alias plot: chart
            property alias marker: indicator
            SpectrumView {
                id: chart
                anchors.fill: parent
                display: ({active:true, automatic:false, water:1, gamma:1, low:-110, high:-60, split:70})
            }
            App.ChannelMarker {
                id: indicator
                anchors.fill: parent
                startHz: 14096000
                spanHz: 192000
                carrierHz: 14192000
                lowerHz: 0
                upperHz: 2600
                tint: "#ffca78"
            }
        }
    }

    function sample(win, x, y) {
        const size = testHooks.captureWindow(win)
        verify(size.width > 0 && size.height > 0)
        return testHooks.capturedPixel(Math.floor(size.width*x/800), Math.floor(size.height*y/424)).toString()
    }

    function test_sideband_data() {
        return [
            {tag:"20m-USB", start:14096000, vfo:14192000, side:1},
            {tag:"40m-LSB", start:6994000, vfo:7134000, side:-1}
        ]
    }
    function test_sideband(data) {
        const win = createTemporaryObject(fixture, null)
        verify(win !== null)
        const marker = win.marker
        marker.startHz = data.start
        marker.carrierHz = data.vfo
        marker.lowerHz = data.side < 0 ? -2600 : 0
        marker.upperHz = data.side > 0 ? 2600 : 0
        const rect = findChild(marker, "passband")
        const x = (data.vfo-data.start)*800/192000
        tryCompare(marker, "width", 800)
        verify(Math.abs(marker.cursorX-x) < 0.01)
        verify(Math.abs(rect.width-2600*800/192000) < 0.01)
        verify(Math.abs(rect.x+(data.side < 0 ? rect.width : 0)-x) < 0.01)
        const frame = Array(2048).fill(-110)
        const bin = Math.round((data.vfo-data.start+data.side*1300)*2048/192000)
        for (let i=-8; i<=8; ++i) frame[bin+i] = -45-Math.abs(i)*5
        win.plot.present(frame, 1000000, data.start+96000, 192000)
        verify(waitForRendering(win.plot))
        compare(frame[bin], -45)
        marker.upperHz = marker.lowerHz = 0
        compare(rect.width, 0)
    }

    function test_preserve_history() {
        const win = createTemporaryObject(fixture, null)
        const plot = win.plot
        win.marker.visible = false
        const mid = Array(2048).fill(-85)
        const hot = Array(2048).fill(-45)
        for (let i=0; i<40; ++i) plot.present(mid, 1000000+i*50000, 7100000, 192000)
        verify(waitForRendering(plot))
        const original = sample(win, 100, 310)
        verify(original !== "#0a0d10")
        plot.paused = true
        for (let i=0; i<40; ++i) plot.present(hot, 3000000+i*50000, 7100000, 192000)
        compare(sample(win, 100, 310), original)
        const style = plot.display
        plot.display = Object.assign({}, style, {water:5})
        verify(waitForRendering(plot))
        verify(sample(win, 100, 310) !== original)
        plot.display = style
        verify(waitForRendering(plot))
        compare(sample(win, 100, 310), original)
        plot.display = Object.assign({}, style, {reverse:true})
        verify(waitForRendering(plot))
        compare(sample(win, 100, 6), original)
        plot.paused = false
        plot.present(hot, 5000000, 7196000, 192000)
        verify(waitForRendering(plot))
        compare(sample(win, 100, 6), original)
        compare(sample(win, 700, 6), "#0a0d10")
    }

    function test_control_restore() {
        const c = Qt.createComponent("../../app/SpectrumControls.qml")
        compare(c.status, Component.Ready, c.errorString())
        const panel = createTemporaryObject(c, this, {language:"ru",surface:"black",ink:"white",saved:{}})
        verify(panel !== null)
        compare(panel.options.active, false)
        const corrected = panel.restore({version:1, water:9, split:200, gamma:-5, low:-70, high:-80})
        compare(corrected.water, 1)
        compare(corrected.split, 80)
        compare(corrected.gamma, 0.3)
        verify(corrected.low < corrected.high)
        panel.edit("active", true)
        panel.edit("trace", 4)
        compare(panel.restore(panel.serialize()).trace, 4)
    }
}
