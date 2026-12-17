import QtQuick
import QtTest
import QtQuick.Controls
import "../../app" as App

TestCase {
    id: suite
    name: "ReplayLab"
    property int calls: 0
    function audioWindow(url, seconds) {
        ++calls;
        return {
            pcm: Array(2048).fill(0),
            name: "test.wav",
            sample: seconds * 48000
        };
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
            App.ReplayPanel {
                id: dialog
                backend: suite
                host: hostWindow
                sampleRate: 192000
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
        const data = Array(2048).fill(-90);
        panel.receive(data, 1000000, 14192000, 192000, "synthetic");
        panel.receive(data, 2000000, 14192000, 192000, "synthetic");
        compare(panel.span, 1);
        panel.pre();
        verify(panel.paused);
        verify(!panel.area.complete);
        compare(panel.area.seconds, 1);
        panel.seek(1000000);
        panel.add();
        panel.receive(data, 3000000, 14192000, 192000, "synthetic");
        compare(panel.frame.us, 1000000);
        panel.selectArea(1000000, 2000000, 0.2, 0.7);
        compare(panel.area.peak, -90);
        panel.resume();
        compare(panel.frame.us, 3000000);
        const tabs = findChild(panel.contentItem, "replayTabs");
        tabs.currentIndex = 1;
        verify(!panel.incompatible);
        panel.receive(data, 4000000, 14200000, 192000, "synthetic");
        verify(panel.incompatible);
        compare(panel.span, 0);
        tabs.currentIndex = 2;
        panel.audioUrl = "file:///example/test.wav";
        panel.calculate();
        compare(panel.audio.length, 1025);
        compare(calls, 1);
        panel.disabled = true;
        panel.calculate();
        compare(calls, 1);
        panel.close();
        tryCompare(panel, "opened", false);
        w.hide();
    }
}
