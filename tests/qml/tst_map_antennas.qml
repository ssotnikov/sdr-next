import QtQuick
import QtTest
import QtQuick.Controls
import "../../app" as App

TestCase {
    id: suite
    name: "MapAntennas"
    property var journal: ({
            rows: []
        })
    property string stored: ""
    property bool rejectWrite: false
    property int reads: 0
    function load() {
    }
    function readCollection(kind) {
        ++reads;
        return stored ? {
            json: stored
        } : {
            missing: true
        };
    }
    function writeCollection(kind, json) {
        if (rejectWrite)
            return "write";
        stored = json;
        return "";
    }
    function readTouchstone(url) {
        ++reads;
        return {
            text: "# MHz S RI R 50\n7 0 0\n14 0.1 0",
            ports: 1
        };
    }
    function init() {
        stored = "";
        rejectWrite = false;
        reads = 0;
    }
    Component {
        id: fixture
        ApplicationWindow {
            id: win
            property string language: "ru"
            property bool blocked: false
            property alias panel: panelItem
            width: 1000
            height: 700
            visible: true
            App.MapAntennaPanel {
                id: panelItem
                host: win
                backend: suite
                logPanel: suite
                disabled: win.blocked
            }
        }
    }
    function test_profile() {
        const panel = createTemporaryObject(fixture, null).panel;
        panel.open();
        panel.saveHome("ko85");
        compare(panel.catalog.home, "KO85");
        panel.setField("name", "Dipole");
        panel.commit(false);
        verify(panel.selected.length > 0);
        verify(panel.selectActive(panel.selected));
        compare(panel.activeName, "Dipole");
        panel.importFile("fixture.s1p", "sweep", panel.selected);
        compare(panel.draft.sweep.points.length, 2);
        const other = createTemporaryObject(fixture, null).panel;
        compare(other.activeName, "Dipole");
        compare(other.catalog.profiles[0].sweep.points[1][0], 14000000);
        verify(!other.restoreActive("missing"));
        rejectWrite = true;
        panel.commit(true);
        compare(panel.activeName, "Dipole");
        rejectWrite = false;
        panel.commit(true);
        compare(panel.activeName, "");
    }
    function test_disabled() {
        const panel = createTemporaryObject(fixture, null, {
            blocked: true
        }).panel;
        panel.importFile("fixture.s1p", "sweep", "a");
        panel.saveHome("KO85");
        compare(reads, 0);
        compare(stored, "");
    }
}
