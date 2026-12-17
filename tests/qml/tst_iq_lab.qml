import QtQuick
import QtTest
import QtQuick.Controls
import "../../app" as App

TestCase {
    id: suite
    name: "IqLab"
    property int calls: 0
    function inspectIq(url) {
        ++calls;
        return {
            kind: "cf32",
            token: "test",
            name: "test.cf32",
            size: 1024,
            json: JSON.stringify({
                version: 1,
                datatype: "cf32_le",
                complete: true,
                discontinuities: [64],
                center_hz: 1000000,
                samples: 128,
                sample_rate: 48000
            })
        };
    }
    function iqWindow(url, token, offset, length) {
        ++calls;
        return new ArrayBuffer(length);
    }
    Component {
        id: fixture
        ApplicationWindow {
            id: hostWindow
            width: 1000
            height: 650
            visible: true
            property string language: "ru"
            property alias panel: dialog
            App.IqPanel {
                id: dialog
                backend: suite
                host: hostWindow
                disabled: false
            }
        }
    }
    function test_panel() {
        const w = createTemporaryObject(fixture, this);
        verify(w !== null);
        const panel = w.panel;
        panel.open();
        tryCompare(panel, "opened", true);
        compare(panel.result.peakHz, 14204000);
        const tabs = findChild(panel.contentItem, "iqTabs");
        tabs.currentIndex = 1;
        panel.demo(1);
        compare(panel.result.count, 4096);
        tabs.currentIndex = 2;
        panel.pickBand(.25, .75);
        compare(panel.part.high - panel.part.low, 96000);
        tabs.currentIndex = 3;
        panel.inspect("file:///example/test.cf32");
        compare(panel.part.count, 64);
        compare(panel.result.width, null);
        findChild(panel.contentItem, "iqFirst").text = "32";
        compare(panel.part.error, "gap");
        findChild(panel.contentItem, "iqFirst").text = "64";
        panel.loadWindow();
        compare(panel.first, 64);
        compare(calls, 3);
        panel.disabled = true;
        panel.inspect("file:///example/other.cf32");
        compare(calls, 3);
        panel.close();
        w.hide();
    }
}
