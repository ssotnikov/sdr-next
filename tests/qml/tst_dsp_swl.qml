import QtQuick
import QtTest
import QtQuick.Controls
import "../../app" as App

TestCase {
    id: suite
    name: "DspSwl"
    property var documents: ({})
    property bool fail: false
    property int reads: 0
    function init() {
        documents = {};
        fail = false;
        reads = 0;
    }
    function readCollection(kind) {
        ++reads;
        return documents[kind] ? {
            json: documents[kind]
        } : {
            missing: true
        };
    }
    function writeCollection(kind, text) {
        if (fail)
            return "write";
        documents[kind] = text;
        return "";
    }
    function readActivity(url) {
        return {
            json: documents.swl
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
            App.DspSwlPanel {
                id: dialog
                host: hostWindow
                backend: suite
                disabled: false
                channels: [
                    {
                        id: 1,
                        mode: "NFM",
                        hz: 144000000
                    }
                ]
                mainMode: "AM"
                events: [
                    {
                        source: "fft",
                        hz: 14192000,
                        mode: "AM",
                        band: "20 m",
                        peak: -78.5,
                        device: "test",
                        start: 1000000
                    }
                ]
            }
        }
    }
    function test_panel() {
        const w = createTemporaryObject(fixture, this);
        const panel = w.panel;
        panel.open();
        tryCompare(panel, "opened", true);
        const dsp = findChild(panel.contentItem, "dspPane");
        verify(panel.dspReady);
        dsp.modify("add", "EQ");
        compare(dsp.selected, 6);
        dsp.modify("set", 6);
        compare(dsp.entry.value, 6);
        dsp.commit();
        compare(panel.profiles.slots[0].a.length, 7);
        dsp.slot = 1;
        compare(dsp.current.a[2].value, 1);
        dsp.slot = 0;
        compare(dsp.current.a[6].value, 6);
        const tabs = findChild(panel.contentItem, "processingTabs");
        tabs.currentIndex = 1;
        const swl = findChild(panel.contentItem, "swlPane");
        swl.transfer(0);
        compare(swl.draft.hz, "14192000");
        compare(swl.draft.snr, "");
        swl.setField("station", "Demo");
        swl.saveRow(false);
        compare(panel.journal.rows.length, 1);
        fail = true;
        swl.saveRow(true);
        compare(panel.journal.rows.length, 1);
        fail = false;
        panel.inspect("file:///example/import.json");
        verify(!!panel.pending);
        swl.saveRow(true);
        compare(panel.journal.rows.length, 0);
        panel.accept();
        compare(panel.journal.rows.length, 1);
        panel.close();
        w.hide();
    }
    function test_disabled() {
        const w = createTemporaryObject(fixture, this);
        w.panel.disabled = true;
        w.panel.load();
        compare(reads, 0);
        w.hide();
    }
    function test_corrupt() {
        documents.swl = "{}";
        const w = createTemporaryObject(fixture, this);
        w.panel.load();
        verify(!w.panel.swlReady);
        verify(w.panel.dspReady);
        verify(!w.panel.commit("swl", {}));
        compare(documents.swl, "{}");
        w.hide();
    }
}
